import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport
@testable import VersaillesRuntime

/// Called by its name over a browser just opened, the app has one reading of the page: it has everything, and nothing shows. The next one has
/// the video.
@Suite("A page that was not read yet", .timeLimit(.minutes(5)))
struct UnreadPageTests {
    typealias Node = PostScreens.Node

    /// How a system tells that the page has nothing placed.
    enum Way: CaseIterable, Sendable { case noPage, noPlaces, askedTheBrowser, leftOut }

    private static let video = Rect(x: 280, y: 170, width: 880, height: 500)

    private static func page(plays: Bool = false, generation: Int = 1) -> AccessibilitySnapshot {
        PostScreens.screen("Gato astronauta aprende a miar em órbita", [
            PostScreens.group("video", video, label: "Vídeo", [
                PostScreens.button("control", plays ? "Pausar" : "Reproduzir", at: 290, 620), PostScreens.button("full", "Tela cheia", at: 1_100, 620),
            ]),
            PostScreens.text("title", "Gato astronauta aprende a miar em órbita", at: 280, 700),
        ], generation: generation)
    }

    private static func unread(_ way: Way = .noPlaces, plays: Bool = false) -> AccessibilitySnapshot {
        var screen = page(plays: plays)
        let start = screen.elements.firstIndex { $0.rawRole == "AXWebArea" }!
        switch way {
        case .noPage: screen.elements.removeSubrange(start...)
        case .noPlaces: for index in screen.elements.indices where index > start { screen.elements[index].frame = nil }
        case .askedTheBrowser: screen.pageShowsNothing = true
        case .leftOut:
            screen.elements.removeSubrange((start + 1)...)
            screen.offscreenLeftOut = true
        }
        return screen
    }

    private struct Sound: MediaPlaybackProbing {
        let playing: Bool?
        func isAudioPlaying() async -> Bool? { playing }
        func isAnySoundPlaying() async -> Bool? { playing }
    }

    /// `after`: how many readings after the first one still show nothing; nil: all of them.
    private func say(
        _ said: String, over first: AccessibilitySnapshot, then next: AccessibilitySnapshot, after: Int? = 0, sound: Bool? = false, asTree: Bool = false,
        answers: [[PlannedStep]] = [], unreadOnceItActed: Bool = false, picture: Bool = false, opens: AccessibilitySnapshot? = nil
    ) async -> (pressed: [String], readings: Int, told: [String], shown: [Bool?]) {
        let engine = TurnRouterEngine(fastPath: FastPathEngine(appResolver: InstalledAppsCatalog(initialApps: [
            InstalledApp(displayName: "Notas", bundleID: "test.notes", path: "/Applications/Notas.app"),
        ])))
        let rounds = Rounds(answers)
        let image = picture ? ImagePayload(data: Data([1]), mimeType: "image/jpeg", pixelWidth: 800, pixelHeight: 600) : nil
        let isOpen = Flag()
        let observer = FakeObserver(snapshot: first, reobserveHandler: { action, index in
            if let opens {
                if action != .wait(milliseconds: 0) { isOpen.raise() }
                if isOpen.isUp { return ObservationUpdate(snapshot: opens, image: image, generation: UInt64(index + 2)) }
            }
            // Only another reading shows the page, never the wait after a step.
            if unreadOnceItActed { return ObservationUpdate(snapshot: after != nil && action == .wait(milliseconds: 0) ? next : Self.unread(), image: image, generation: UInt64(index + 2)) }
            return ObservationUpdate(snapshot: after.map { index >= $0 } == true ? next : first, image: image, generation: UInt64(index + 2))
        })
        if picture { await observer.setObservation(ObservationUpdate(snapshot: first, image: image, generation: 1)) }
        var front = first
        front.elements = []
        await observer.answerGlance(ObservationUpdate(snapshot: front, generation: 1))
        if asTree { await observer.answerTree(ObservationUpdate(snapshot: first, generation: 1)) }
        let harness = LoopTestHarness(
            observer: observer,
            router: FakeTurnRouter(routeHandler: { transcript, context in
                guard !answers.isEmpty else { return try await engine.route(transcript: transcript, context: context) }
                return .planner(stream: makePlannedStream(await rounds.next(on: context.snapshot) ?? []))
            }, continueHandler: { _, context in await rounds.next(on: context.snapshot).map(makePlannedStream) },
                                   need: { engine.screenNeed($0, context: $1) }, settled: { engine.settles($0, on: $1, context: $2) },
                                   decidesAlone: { engine.needsNoModel($0, on: $1, context: $2) }),
            mediaPlayback: Sound(playing: sound))
        let over = Flag()
        let turn = Task {
            await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript(said))
            over.raise()
        }
        // Only the time a limit asks for goes by.
        while !over.isUp {
            harness.time.advanceToNextWake(within: UnreadPage.ceiling)
            try? await Task.sleep(for: .milliseconds(1))
        }
        await turn.value
        let pressed = await harness.executor.executedSteps.map { step -> String in
            switch step.action {
            case let .performElementAction(id, _): id.rawValue.contains("/") ? PostScreens.name(id) : id.rawValue
            case ScreenIntentResolver.mediaKey: "key"
            default: "\(step.action)"
            }
        }
        let readings = await observer.reobserveActions.filter { $0 == .wait(milliseconds: 0) }.count
        let told = await harness.overlay.states.compactMap(\.1)
        await harness.coordinator.stop()
        return (pressed, readings, told, await rounds.unread)
    }

    /// What a model answers, round after round, and whether the page it was given was not read.
    private actor Rounds {
        private var answers: [[PlannedStep]]
        private(set) var unread: [Bool?] = []
        init(_ answers: [[PlannedStep]]) { self.answers = answers }
        func next(on screen: AccessibilitySnapshot?) -> [PlannedStep]? {
            unread.append(screen?.isPageUnread)
            return answers.isEmpty ? nil : answers.removeFirst()
        }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var up = false
        var isUp: Bool { lock.withLock { up } }
        func raise() { lock.withLock { up = true } }
    }

    // MARK: - The request is decided on the page, and not on its first reading

    @Test(arguments: ["toca o vídeo", "play the video"], Way.allCases)
    func theVideoIsPlayedByItsOwnButton(said: String, way: Way) async {
        for asTree in [false, true] {
            let did = await say(said, over: Self.unread(way), then: Self.page(generation: 2), asTree: asTree)
            #expect(did.pressed == ["control"], "\(said) \(way) \(did)")
        }
    }

    @Test(arguments: ["pausa o vídeo", "pause the video"], Way.allCases)
    func theVideoThatPlaysIsNotTakenForStopped(said: String, way: Way) async {
        let did = await say(said, over: Self.unread(way, plays: true), then: Self.page(plays: true, generation: 2))
        #expect(did.pressed == ["control"], "\(said) \(way) \(did)")
    }

    /// It is read until something shows, and no further.
    @Test func itStopsAtTheFirstReadingThatShowsSomething() async {
        let did = await say("toca o vídeo", over: Self.unread(), then: Self.page(generation: 2), after: 3)
        #expect(did.pressed == ["control"] && did.readings == 4, "\(did)")
    }

    /// "Pausa" alone, with nothing heard: only the page tells whether something plays.
    @Test func pausesWhatThePageShowsPlaying() async {
        let did = await say("pausa", over: Self.unread(plays: true), then: Self.page(plays: true, generation: 2), sound: nil)
        #expect(did.pressed == ["control"], "\(did)")
        let never = await say("pausa", over: Self.unread(plays: true), then: Self.page(), after: nil, sound: nil)
        #expect(never.pressed.isEmpty && never.told.contains(SpokenMessages.pageNotRead()), "\(never)")
    }

    /// A model that opened the page is asked again on what the page shows, or not at all.
    @Test func noModelIsAskedOnAPageThatWasNotRead() async throws {
        let answers: [[PlannedStep]] = [[.action(LoopTestFixtures.step(.press(try KeyCombo(key: "r", modifiers: [.command]))))], [.control(.done)]]
        let did = await say("toca o vídeo da Ana", over: Self.page(), then: Self.page(generation: 2), answers: answers, unreadOnceItActed: true)
        #expect(did.pressed.count == 1 && did.shown.count >= 2 && did.shown.allSatisfy { $0 == false }, "\(did)")
        let never = await say("toca o vídeo da Ana", over: Self.page(), then: Self.page(), after: nil, answers: answers, unreadOnceItActed: true)
        #expect(never.pressed.count == 1 && never.shown == [false] && never.told.contains(SpokenMessages.pageNotRead(acted: true)), "\(never)")
    }

    // MARK: - A page that never shows anything

    @Test(arguments: ["toca o vídeo", "play the video", "pausa o vídeo", "pause the video", "abre o vídeo do gato astronauta", "open the astronaut cat video"], Way.allCases)
    func nothingIsDoneAndThePersonIsTold(said: String, way: Way) async {
        let did = await say(said, over: Self.unread(way), then: Self.page(), after: nil)
        #expect(did.pressed.isEmpty, "\(said) \(way) \(did)")
        #expect(did.told.contains(SpokenMessages.pageNotRead()), "\(said) \(way) \(did)")
        #expect(did.readings >= 10, "it insisted: \(did)")
        #expect(did.readings <= Int(UnreadPage.ceiling / UnreadPage.rest) + 2, "once, and no further than the ceiling: \(did)")
    }

    /// Some browsers never give their page. A model still sees it in the picture, and the page is waited for once in the whole request.
    @Test func aModelSeesInThePictureThePageThatNeverComes() async throws {
        let reload = PlannedStep.action(LoopTestFixtures.step(.press(try KeyCombo(key: "r", modifiers: [.command]))))
        let never = Self.unread(.noPage)
        let click = await say("clica no botão azul", over: never, then: never, answers: [[reload], [.control(.done)]], picture: true)
        #expect(click.shown == [true, true] && click.pressed.count == 1, "\(click)")
        #expect(click.readings <= Int(UnreadPage.ceiling / UnreadPage.rest) + 4, "\(click)")
        #expect(click.told.contains(SpokenMessages.pageNotRead(acted: true)), "its done is not taken for one: \(click)")

        let play = await say("toca o vídeo", over: never, then: never, answers: [[reload]] + Array(repeating: [.control(.done)], count: 4), picture: true)
        #expect(play.shown.count >= 2 && play.pressed.count == 1 && !play.pressed.contains("key"), "\(play)")
        #expect(play.told.contains(PlaybackRequest.notPlayingMessage(opened: true)), "nothing plays, and it says so: \(play)")
    }

    // MARK: - The play key goes to whatever plays media, not to the page

    private static let key = PlannedStep.action(LoopTestFixtures.step(ScreenIntentResolver.mediaKey))
    private static let place = PlannedStep.action(LoopTestFixtures.step(.click(target: .point(Point(x: 700, y: 400)), button: .left, count: 1)))

    /// With nothing playing, the key opens the music application. The model is told once, and then the person is.
    @Test(arguments: ["toca o vídeo", "play the video", "pausa o vídeo"])
    func aModelDoesNotPressThePlayKeyOverAPageThatNeverCame(said: String) async {
        let never = Self.unread(.noPage)
        let did = await say(said, over: never, then: never, answers: [[Self.key], [Self.key], [Self.key]], picture: true)
        #expect(did.pressed.isEmpty && did.shown == [true, true], "\(did)")
        #expect(did.told.contains(SpokenMessages.pageNotRead()), "\(did)")
    }

    /// Told that the key was not pressed, it presses what it sees.
    @Test func itStillActsOnThePlayerOfThePicture() async {
        let never = Self.unread(.noPage)
        let did = await say("toca o vídeo", over: never, then: never, answers: [[Self.key], [Self.place]] + Array(repeating: [.control(.done)], count: 4), picture: true)
        #expect(did.pressed.count == 1 && did.pressed.first?.contains("click") == true, "\(did)")
    }

    /// The music that is asked for by its name, and a pause of what is heard, are what the key is for.
    @Test(arguments: [("toca a música", false), ("pausa a música", true), ("pausa o vídeo", true)])
    func theKeyIsStillPressedForWhatIsHeard(said: String, sound: Bool) async {
        let never = Self.unread(.noPage)
        let did = await say(said, over: never, then: never, sound: sound, answers: [[Self.key]] + Array(repeating: [.control(.done)], count: 4), picture: true)
        #expect(did.pressed == ["key"], "\(said) \(did)")
    }

    @Test(arguments: [
        ("toca o vídeo", false, true), ("toca o vídeo", true, true), ("play the video", nil, true), ("dá play", false, true), ("pausa o vídeo", false, true),
        ("pause the video", nil, true), ("pause the video", true, false), ("toca a música", false, false), ("pausa a música", nil, false), ("toca Queen", false, false),
    ] as [(String, Bool?, Bool)])
    func whenTheKeyIsRefused(said: String, sound: Bool?, isRefused: Bool) {
        #expect(UnreadPage.refusesThePlayKey(for: LoopTestFixtures.transcript(said), audioPlaying: sound) == isRefused)
    }

    // MARK: - A video of a list, by its name

    /// Measured on the real thing: asked over the first reading, the model pointed at places of the picture. Four of five were refused as covered, and
    /// one fell on a part of the card with no link, so there was a second click. Read first, the video is pressed once, and no model is asked.
    @Test(arguments: Way.allCases)
    func theVideoOfAListIsPressedOnceAndNoPlaceOfThePictureIs(way: Way) async {
        var list = VideoGrid.page()
        list.app = PostScreens.app
        let did = await say("abre o vídeo do gato astronauta", over: Self.unread(way), then: list, picture: true, opens: Self.page(plays: true, generation: 3))
        #expect(did.pressed.count == 1 && did.shown.isEmpty, "\(way) \(did)")
        #expect(["p0", "t0"].contains { did.pressed.first?.contains($0) == true }, "\(way) \(did)")
    }

    @Test(arguments: ["toca o vídeo", "clica no botão azul"])
    func withNoPictureNoModelIsAsked(said: String) async {
        let never = Self.unread(.noPage)
        let did = await say(said, over: never, then: never, answers: [[.control(.done)]])
        #expect(did.shown.isEmpty && did.pressed.isEmpty && did.told.contains(SpokenMessages.pageNotRead()), "\(did)")
    }

    // MARK: - What costs nothing: no reading more, and the wait is only ever between two of them

    @Test(arguments: ["toca o vídeo", "play the video"])
    func aPageAlreadyReadIsNotReadAgain(said: String) async {
        let did = await say(said, over: Self.page(), then: Self.page(generation: 2))
        #expect(did.pressed == ["control"] && did.readings == 0, "\(did)")
    }

    /// The words settle these, whatever the page shows.
    @Test(arguments: ["aumenta o volume", "rola pra baixo", "abre uma nova aba", "abre o Notas"])
    func whatThePageDoesNotDecideDoesNotWaitForIt(said: String) async {
        let did = await say(said, over: Self.unread(), then: Self.page(), after: nil)
        #expect(!did.pressed.isEmpty && did.readings == 0 && !did.told.contains(SpokenMessages.pageNotRead()), "\(said) \(did)")
    }

    @Test(arguments: [
        "toca o vídeo", "pause the video", "toca o vídeo da Ana", "abre o vídeo do gato astronauta", "open the astronaut cat video", "abre o segundo vídeo",
        "clica em enviar", "clica no link do edital", "curte o post da Ana", "tela cheia",
    ])
    func whatThePageDecides(said: String) { #expect(UnreadPage.decides(LoopTestFixtures.transcript(said))) }

    /// An application the catalog does not know, and what is searched for from anywhere, are not only on the page.
    @Test(arguments: [
        "abre o Notas", "abre o Djavan", "toca Queen", "toca Bohemian Rhapsody do Queen", "rola pra baixo", "próxima aba", "procura gatos no Google",
        "que horas são", "resume essa página", "digita oi", "aumenta o volume", "fecha a janela",
    ])
    func whatThePageDoesNotDecide(said: String) { #expect(!UnreadPage.decides(LoopTestFixtures.transcript(said))) }

    /// The start page of a browser has no page in it, and no address in its bar.
    @Test func theStartPageIsNotWaitedFor() async {
        var start = Self.unread(.noPage)
        for index in start.elements.indices where start.elements[index].role == .textField { start.elements[index].value = "" }
        let did = await say("toca a música", over: start, then: start)
        #expect(did.pressed == ["key"] && did.readings == 0, "\(did)")
    }

    /// A blank page has no video, and the key goes to the music that was on, as it always did.
    @Test func aBlankPageIsReadAtOnce() async {
        var blank = Self.unread(.leftOut)
        blank.offscreenLeftOut = nil
        let did = await say("toca a música", over: blank, then: blank)
        #expect(did.pressed == ["key"] && did.readings == 0, "\(did)")
    }
}
