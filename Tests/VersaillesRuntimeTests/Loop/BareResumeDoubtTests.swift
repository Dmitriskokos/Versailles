import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport
@testable import VersaillesRuntime

/// "Continua" and "toca" where the name of the button, the sound or what was paused before say one thing and the player another.
@Suite("Going on, said alone, where the clues disagree", .timeLimit(.minutes(5)))
struct BareResumeDoubtTests {
    static let words = ["continua", "toca", "continue"]

    private static func leftAlone(_ did: VideoSession.Outcome) -> Bool {
        did.done.isEmpty && did.plays && did.errors.isEmpty
            && did.lines.contains { $0.contains("actions=[answer] chars=\(SpokenMessages.alreadyPlaying().count)") }
    }

    @Test("a video that plays behind a button called Play for good is not stopped", arguments: VideoBrowser.all, [false, true])
    func oneNameForPlaying(browser: VideoBrowser, saysItIsDown: Bool) async {
        for text in Self.words {
            let did = await VideoSession.say(text, .init(browser: browser, second: 60, plays: true, alwaysSaysPlay: true, saysItIsDown: saysItIsDown))
            #expect(Self.leftAlone(did), "\(text) \(did)")
        }
    }

    @Test("with no time to read, one that sounds is left as it is", arguments: VideoBrowser.all)
    func noTime(browser: VideoBrowser) async {
        let did = await VideoSession.say("continua", .init(browser: browser, second: 60, plays: true, alwaysSaysPlay: true, tellsTime: false))
        #expect(Self.leftAlone(did), "\(did)")
    }

    @Test("the button that says it is down says so with no sound either", arguments: VideoBrowser.all)
    func downAndSilent(browser: VideoBrowser) async {
        let did = await VideoSession.say("continua", .init(browser: browser, second: 60, plays: true, alwaysSaysPlay: true, saysItIsDown: true, muted: true))
        #expect(Self.leftAlone(did), "\(did)")
    }

    @Test("a stopped one goes on while something else sounds", arguments: VideoBrowser.all, [nil, true] as [Bool?])
    func stoppedWithSoundElsewhere(browser: VideoBrowser, oneName: Bool?) async {
        for text in Self.words {
            let did = await VideoSession.say(text, .init(browser: browser, second: 60, plays: false, alwaysSaysPlay: oneName), soundElsewhere: true)
            #expect(did.done == ["video-play"] && did.plays && did.errors.isEmpty, "\(text) \(did)")
        }
    }

    @Test("after a pause by voice it goes on, its sound still open or not", arguments: VideoBrowser.all, [Duration.zero, .seconds(5)])
    func afterAPause(browser: VideoBrowser, soundStays: Duration) async {
        for text in Self.words {
            let did = await VideoSession.say(text, .init(browser: browser, second: 60, plays: true, soundStays: soundStays), after: ["pausa o vídeo"])
            #expect(did.done == ["video-play", "video-play"] && did.plays && did.errors.isEmpty, "\(text) \(did)")
        }
    }

    /// No wait and no reading stands between the words and the press where nothing says the video may play.
    @Test(arguments: VideoBrowser.all, [false, true])
    func aStoppedOneIsNotWaitedFor(browser: VideoBrowser, soundElsewhere: Bool) async {
        let stand = VideoStand(.init(browser: browser, second: 60, plays: false), time: PassingTime())
        let page = await stand.snapshot
        let reads = Count()
        let plays = await VideoThatMayGoOn.isPlaying(
            on: page, audioPlaying: soundElsewhere, system: .mac, clock: PassingTime().source,
            read: { await reads.add(); return page })
        // With sound the time is read until it has stood long enough; without it, not once.
        let read = await reads.value
        #expect(!plays && (read == 0) == !soundElsewhere)
    }

    private actor Count {
        private(set) var value = 0
        func add() { value += 1 }
    }

    // MARK: - What was paused

    private actor Speakers: MediaPlaybackProbing {
        var playing: Bool
        init(_ playing: Bool) { self.playing = playing }
        func set(_ playing: Bool) { self.playing = playing }
        func toggle() { playing.toggle() }
        func isAudioPlaying() -> Bool? { playing }
        func isAnySoundPlaying() -> Bool? { playing }
    }

    private static let blank = AccessibilitySnapshot(
        app: AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 101), windowTitle: "Página",
        elements: [ScreenElement(id: ElementID(rawValue: "window"), role: .window, rawRole: "AXWindow", frame: Rect(x: 0, y: 0, width: 900, height: 600), depth: 0)],
        capturedAt: Date(timeIntervalSince1970: 0))

    /// The whole loop on a page with no video, and how many times the key went.
    private struct Desk {
        let speakers: Speakers
        let applications: FakeApplicationController
        let harness: LoopTestHarness

        init(sound: Bool, running: [AppRef] = []) {
            let engine = TurnRouterEngine(), speakers = Speakers(sound)
            self.speakers = speakers
            applications = FakeApplicationController(runningApplications: running)
            harness = LoopTestHarness(
                observer: FakeObserver(snapshot: BareResumeDoubtTests.blank),
                router: FakeTurnRouter(routeHandler: { try await engine.route(transcript: $0, context: $1) }),
                executor: FakeStepExecutor(customHandler: { step in
                    if step.action == ScreenIntentResolver.mediaKey { await speakers.toggle() }
                    return ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: true)
                }),
                mediaPlayback: speakers, applications: applications)
        }

        func say(_ text: String) async -> Int {
            await harness.coordinator.runTurn(transcript: LoopTestFixtures.asked(text))
            return await harness.executor.executedSteps.filter { $0.action == ScreenIntentResolver.mediaKey }.count
        }
    }

    @Test(arguments: ["continua", "toca"])
    func aPauseIsGoneOnWithOnce(text: String) async {
        let desk = Desk(sound: true)
        #expect(await desk.say("pausa a música") == 1)
        #expect(await desk.say(text) == 2)
        // The music ended: the old pause is no reason for another press.
        await desk.speakers.set(false)
        #expect(await desk.say(text) == 2)
        await desk.harness.coordinator.stop()
    }

    @Test(arguments: ["continua", "toca"])
    func aKeyThatPlayedIsNoPause(text: String) async {
        let desk = Desk(sound: false)
        let keys = await desk.say("toca a música")
        await desk.speakers.set(false)
        #expect(keys == 1)
        #expect(await desk.say(text) == keys)
        await desk.harness.coordinator.stop()
    }

    @Test(arguments: ["continua", "toca"])
    func aPlayerClosedTookItsPauseWithIt(text: String) async throws {
        let spotify = AppRef(bundleID: "com.spotify.client", name: "Spotify", pid: 7)
        let desk = Desk(sound: true, running: [spotify])
        #expect(await desk.say("pausa a música") == 1)
        try await desk.applications.quit(spotify, launchedSince: .distantPast)
        #expect(await desk.say(text) == 1)
        await desk.harness.coordinator.stop()
    }

    private func route(_ text: String, sound: Bool, player: OpenPlayer) async throws -> (keys: Int, said: String?, asksThePlayer: Bool) {
        var context = RouterSessionContext(sessionOpen: true, audioPlaying: sound)
        (context.pausePending, context.openPlayer) = (true, player)
        let decision = try await TurnRouterEngine().route(
            transcript: LoopTestFixtures.transcript(text), snapshot: Self.blank, screenImage: nil, context: context, speculated: nil)
        switch decision {
        case let .steps(steps, _, _): return (steps.count, nil, steps.contains(where: \.resumesAPlayer))
        case let .planned(stream, _):
            for try await step in stream {
                if case let .control(.answer(answer)) = step { return (0, answer.text, false) }
            }
            return (0, nil, false)
        default: return (0, nil, false)
        }
    }

    /// A pause still pending does not come before what the player says of itself.
    @Test(arguments: ["continua", "toca"])
    func thePlayerComesBeforeThePause(text: String) async throws {
        let playing = try await route(text, sound: false, player: .playing)
        #expect(playing.keys == 0 && playing.said == SpokenMessages.alreadyPlaying(), "\(playing)")
        let stopped = try await route(text, sound: false, player: .stopped)
        #expect(stopped.keys == 1 && stopped.asksThePlayer, "\(stopped)")
    }
}
