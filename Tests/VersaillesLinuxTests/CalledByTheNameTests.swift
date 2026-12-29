import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// The microphone of the name, in a room where the test speaks.
private final class Room: AudioInput {
    private let state = OSAllocatedUnfairLock(initialState: (opens: 0, sound: AsyncThrowingStream<AudioChunk, Error>.Continuation?.none))
    var opens: Int { state.withLock { $0.opens } }
    var isOpen: Bool { state.withLock { $0.sound != nil } }
    var level: AsyncStream<Float> { AsyncStream { $0.finish() } }

    func start(_ config: AudioInputConfiguration) async throws -> AsyncThrowingStream<AudioChunk, Error> {
        let (stream, sound) = AsyncThrowingStream<AudioChunk, Error>.makeStream()
        state.withLock { $0 = ($0.opens + 1, sound) }
        return stream
    }
    func stop() async {
        state.withLock {
            defer { $0.sound = nil }
            return $0.sound
        }?.finish()
    }
    func hear(_ sample: Int16, until moment: UInt64) {
        let sound = [Int16](repeating: sample, count: 320).withUnsafeBufferPointer { Data(buffer: $0) }
        state.withLock { $0.sound }?.yield(AudioChunk(format: AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16), data: sound, hostTimeNanos: moment))
    }
}

/// Understands of every sentence what the test says was in it.
private final class Ear: OnDeviceSpeechRecognizing {
    let id = ProviderID(rawValue: "test"), kind = ProviderKind.speechToText, displayName = "test", capabilities: Set<Capability> = [.speechToText]
    private let words = OSAllocatedUnfairLock(initialState: "")
    func willHear(_ text: String) { words.withLock { $0 = text } }
    func supportedLocales() async -> [String] { ["pt-BR"] }
    func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession { Session(ear: self) }

    private final class Session: SpeechToTextSession {
        private let ear: Ear, pair = AsyncThrowingStream<Transcript, Error>.makeStream()
        var transcripts: AsyncThrowingStream<Transcript, Error> { pair.stream }
        init(ear: Ear) { self.ear = ear }
        func append(_ chunk: AudioChunk) async throws {}
        func finishInput() async throws {
            let text = ear.words.withLock { $0 }
            pair.continuation.yield(Transcript(id: UUID(), text: text, isFinal: true, locale: "pt-BR", startedAt: Date(), updatedAt: Date(), providerID: "test"))
            pair.continuation.finish()
        }
        func cancel() async { pair.continuation.finish() }
    }
}

/// A model that says one thing of whatever it is asked.
private actor Planned: TurnRouter {
    private let step: PlannedStep
    private(set) var heard: [Transcript] = []
    init(_ step: PlannedStep) { self.step = step }
    func route(transcript: Transcript, context: RoutingContext) async throws -> TurnRoute {
        heard.append(transcript)
        let (stream, steps) = AsyncThrowingStream.makeStream(of: PlannedStep.self)
        steps.yield(step)
        steps.finish()
        return .planner(stream: stream)
    }
}

/// The app's own session, over microphones, a recognizer and hands that are not there. Time goes by when the test says so.
@Suite("Called by the name, up to what is done", .timeLimit(.minutes(1))) @MainActor struct CalledByTheNameTests {
    @MainActor private final class App {
        let bench: Bench, assembly: WindowsSessionAssembly, transport = MockHTTPTransport()
        let room = Room(), ear = Ear(), request = SpokenMicrophone(), hands = CountingHands(), host = LinuxUIHost(), overlay = FakeOverlay()
        let clock = SteppedClock()
        private var now = WindowsAudioInput.hostTimeNanos() - 100_000_000_000

        init(name: Bool = true, window: Bool = false, router: (any TurnRouter)? = nil) async throws {
            bench = try Bench()
            assembly = WindowsSessionAssembly(uiHost: host, overlay: overlay, secrets: bench.secrets, transport: transport,
                                              configurationStore: bench.store, microphone: WindowsAudioInput(device: request.device), soundPlaying: { false })
            assembly.voiceModels = bench.voice
            assembly.test = .init(observer: EditorInFront(), executor: hands, recognizer: ear, nameMicrophone: room, clock: clock)
            if let router { assembly.test.router = { _ in router } }
            await assembly.setSilentMode(true)
            await assembly.start()
            await assembly.hasOnly([InstalledApp(displayName: "Calculadora", bundleID: "org.example.Calculator", path: "/usr/bin/true"),
                                          InstalledApp(displayName: "Relógio", bundleID: "org.example.Clock", path: "/usr/bin/true")])
            await assembly.personReturned()
            assembly.applyWake(WakeSettings(isEnabled: name, phrases: ["Versailles"], followUpEnabled: window, followUpSeconds: 60, preferredLanguages: ["pt-BR"]))
            // Off too: the app first listens as the settings saved in this computer say, and closes what they opened.
            if name { await goesOn { self.room.isOpen } } else { await assembly.voiceSession.wake?.controller?.settled() }
        }

        var wake: WindowsWakeState { get throws { try #require(assembly.voiceSession.wake) } }
        var controller: WakeController { get throws { try #require(wake.controller) } }
        var opened: [String] {
            get async { await hands.actions.compactMap { if case let .openApplication(name) = $0 { name } else { nil } } }
        }

        /// Time goes by in a quiet room, for both microphones, until something happens.
        func goesOn(until isDone: () async -> Bool) async {
            while await !isDone(), !Task.isCancelled { await hears(10) }
        }
        private func hears(_ sample: Int16) async {
            now += 20_000_000
            room.hear(sample, until: now)
            request.hear([sample, sample], from: now - 20_000_000)
            clock.advance(by: .milliseconds(20))
            try? await Task.sleep(for: .milliseconds(1))
        }
        func says(_ words: String) async {
            ear.willHear(words)
            for _ in 0..<20 { await hears(10) }
            for _ in 0..<40 { await hears(12_000) }
        }
        func rests() async { await goesOn { await self.assembly.isResting() && (try? self.controller.requestRunning) == false } }
        func end() async {
            await assembly.stop()
            host.stop()
            bench.end()
        }
    }

    private func call(_ request: String?) -> WakeActivation { WakeActivation(source: .wakePhrase, phrase: "Versailles", request: request) }

    @Test func theRequestSaidWithTheNameIsDoneAndThenItListensAgain() async throws {
        let app = try await App()
        await app.says("Versailles, abre a calculadora")
        await app.goesOn { await !app.opened.isEmpty }
        await app.goesOn { app.room.opens == 2 && app.room.isOpen }
        #expect(await app.opened == ["Calculadora"])
        #expect(app.request.opens == 0, "the sentence was heard already")
        #expect(app.transport.recordedRequests().isEmpty)
        await app.says("o time do Versailles joga hoje")
        for _ in 0..<9 { await app.says("o time do Versailles joga hoje") }
        #expect(await app.opened == ["Calculadora"], "talk with somebody else is no call")
        await app.end()
        #expect(!app.room.isOpen)
    }

    @Test("the mark after the name changes nothing", arguments: ["Versailles abre a calculadora", "Versalhes, abre a calculadora.", "Versailles. Abre a calculadora."])
    func theMarkAfterTheName(said: String) async throws {
        let app = try await App()
        await app.says(said)
        await app.goesOn { await !app.opened.isEmpty }
        #expect(await app.opened == ["Calculadora"] && app.request.opens == 0)
        await app.end()
    }

    @Test func afterOnlyTheNameTheMicrophoneOfTheRequestHearsTheRest() async throws {
        let app = try await App()
        await app.says("Versailles")
        await app.goesOn { app.request.isOpen && !app.room.isOpen }
        await app.says("abre a calculadora")
        await app.goesOn { await !app.opened.isEmpty }
        await app.goesOn { app.room.isOpen && !app.request.isOpen }
        #expect(await app.opened == ["Calculadora"] && app.request.opens == 1)
        await app.end()
    }

    @Test func aTapAndAHoldWhileListeningForTheName() async throws {
        let app = try await App(), at = WindowsAudioInput.hostTimeNanos() - 3_000_000_000
        app.request.gate.shut()
        defer { app.request.gate.open() }
        app.assembly.heard(.shortcut(.pressed, at: at))
        await app.goesOn { app.request.gate.isReached }
        app.assembly.heard(.shortcut(.released, at: at + 100_000_000))
        app.assembly.heard(.shortcut(.pressed, at: at + 500_000_000))
        app.request.gate.open()
        await app.goesOn { app.assembly.voiceSession.presses == 2 && !app.assembly.voiceSession.isOpening && app.request.isOpen }
        app.ear.willHear("abre a calculadora")
        app.request.hear([Int16](repeating: 12_000, count: 100), from: at + 500_000_000)
        app.assembly.heard(.shortcut(.released, at: at + 1_500_000_000))
        await app.goesOn { await !app.opened.isEmpty }
        #expect(await app.opened == ["Calculadora"])
        await app.end()
    }

    /// Settings: it says what it hears, and nothing said or pressed meanwhile is a request.
    @Test func theTestOfTheNameHearsItAndDoesNothing() async throws {
        let app = try await App()
        app.assembly.setWakeTesting(true)
        #expect(app.assembly.wakeTestSnapshot().isTesting && app.assembly.wakeTestSnapshot().canTest)
        await app.says("Versailles, abre a calculadora")
        await app.goesOn { app.assembly.wakeTestSnapshot().test.name == .recognized }
        app.assembly.heard(.shortcut(.pressed, at: WindowsAudioInput.hostTimeNanos()))
        await app.goesOn { app.assembly.wakeTestSnapshot().test.saysNoShortcut }
        app.assembly.heard(.shortcut(.released, at: WindowsAudioInput.hostTimeNanos()))
        #expect(app.request.opens == 0)
        #expect(await app.opened.isEmpty)
        app.assembly.setWakeTesting(false)
        #expect(!app.assembly.testsTheName)
        // The listening for the name is as it was.
        await app.says("Versailles, abre a calculadora")
        await app.goesOn { await !app.opened.isEmpty }
        #expect(await app.opened == ["Calculadora"])
        await app.end()
    }

    @Test func theLockEndsTheTestOfTheName() async throws {
        let app = try await App()
        app.assembly.setWakeTesting(true)
        await app.assembly.personLeft()
        #expect(!app.room.isOpen && !app.assembly.wakeTestSnapshot().isTesting && !app.assembly.testsTheName)
        app.assembly.setWakeTesting(true)
        #expect(!app.assembly.testsTheName, "nobody is there to see it")
        await app.end()
    }

    @Test func theKeyGoesBeforeTheName() async throws {
        let app = try await App(), keys = LinuxUIHost()
        app.assembly.voiceSession.hold.keys(.pressed, at: 0, for: keys)
        #expect(try app.controller.open(call(nil)))
        await app.rests()
        #expect(app.request.opens == 0)
        keys.stop()
        await app.end()
    }

    @Test func nothingIsHeardBehindTheLockNorDoneAfterIt() async throws {
        let app = try await App(), controller = try app.controller
        var before = call("abre a calculadora")
        before.voiceSince = app.clock.now
        await app.assembly.personLeft()
        #expect(!app.room.isOpen)
        #expect(!controller.open(before) && !controller.open(call("abre a calculadora")))
        await app.assembly.personReturned()
        #expect(!controller.open(before), "it was said before the screen locked")
        let back = app.clock.now
        await app.goesOn { app.room.isOpen && app.clock.now > back }
        #expect(app.room.opens == 2)

        // On its way to be done as the screen locks, with the person back at once.
        var now = call("abre a calculadora")
        now.voiceSince = app.clock.now
        #expect(controller.open(now))
        _ = app.assembly.voiceSession.leave()
        app.assembly.voiceSession.comeBack()
        await app.rests()
        #expect(await app.hands.actions.isEmpty)
        await app.end()
    }

    @Test func withTheNameOffTheSentenceAfterARequestNeedsNoKey() async throws {
        let app = try await App(name: false, window: true), wake = try app.wake
        #expect(!app.room.isOpen)
        await app.assembly.requests.begins(opensMicrophone: true)
        await app.assembly.requests.cameBack(goesOn: true)
        await app.goesOn { wake.windowIsOpen && app.room.isOpen }
        await app.says("abre o relógio")
        await app.goesOn { await !app.opened.isEmpty }
        #expect(await app.opened == ["Relógio"])
        await app.goesOn { wake.windowIsOpen && app.room.isOpen }
        #expect(try app.controller.open(WakeActivation(source: .followUp, phrase: nil, request: "pare de ouvir")))
        await app.goesOn { !wake.windowIsOpen && !app.room.isOpen }
        await app.rests()
        #expect(await app.opened == ["Relógio"])
        await app.end()
    }

    /// Also when the name is turned off with the window open: nothing is left keeping sound.
    @Test func theOpenWindowAsksForAllTheSoundAndGivesItBack() async throws {
        let app = try await App(name: false, window: true), wake = try app.wake
        let kept = OSAllocatedUnfairLock(initialState: [Bool]())
        app.assembly.test.windowSound = { isKept in kept.withLock { $0.append(isKept) } }
        await app.assembly.requests.begins(opensMicrophone: true)
        await app.assembly.requests.cameBack(goesOn: true)
        await app.goesOn { wake.windowIsOpen && app.room.isOpen }
        #expect(kept.withLock { $0.last } == true)
        #expect(try app.controller.open(WakeActivation(source: .followUp, phrase: nil, request: "pare de ouvir")))
        await app.goesOn { !wake.windowIsOpen && !app.room.isOpen }
        #expect(kept.withLock { $0.last } == false)
        await app.end()
    }

    /// Words said after an exchange that may go on with it or not: with nobody but a model to tell, they are told to nobody.
    @Test(arguments: ["mais para a esquerda", "tá ficando tarde, muda o alarme pras sete"]) func wordsInDoubtStayOnThisComputer(said: String) async throws {
        let router = Planned(.control(.answer(PlannerAnswer(text: "Foi a Argentina."))))
        let app = try await App(window: true, router: router), wake = try app.wake, recent = app.assembly.recentRequest
        await app.assembly.submitText("quem ganhou a copa de 2022?")
        await app.goesOn { wake.windowIsOpen && app.room.isOpen }
        let isTaken = try app.controller.isForTheAssistant(said, false)
        try #require(!isTaken && recent.conversation.mayGoOn(said, locale: "pt-BR"), "these are in doubt")
        for _ in 0..<9 { await app.says(said) }
        await app.rests()
        #expect(await router.heard.map(\.text) == ["quem ganhou a copa de 2022?"])
        await app.end()
    }

    /// The button that stops it, on the pill that shows the call as it is said.
    @Test func aCallThePersonClosedIsNotDone() async throws {
        let app = try await App(), controller = try app.controller
        controller.callHeard("abre a calculadora")
        await app.assembly.interrupt()
        #expect(!controller.open(call("abre a calculadora")))
        #expect(await app.hands.actions.isEmpty)
        await app.end()
    }

    /// Only once its microphone closed is there nothing of it to keep.
    @Test func turningTheNameOffForgetsWhatItHeard() async throws {
        let app = try await App()
        let forgotten = OSAllocatedUnfairLock(initialState: [[Bool]]())
        app.assembly.test.soundForgotten = { [room = app.room] spared in forgotten.withLock { $0.append([spared, room.isOpen]) } }
        app.assembly.applyWake(WakeSettings(isEnabled: false, phrases: ["Versailles"]))
        for _ in 0..<500 where forgotten.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(forgotten.withLock { $0 } == [[true, false]], "who still listens is spared, and the name no longer does")
        await app.end()
    }

    /// The screen going off is no lock: the name stops being heard and what was kept of it goes, until the screen is lit.
    @Test func aDarkScreenClosesTheMicrophoneOfTheName() async throws {
        let app = try await App(), locks = app.assembly.voiceSession.locks
        let forgotten = OSAllocatedUnfairLock(initialState: [Bool]())
        app.assembly.test.soundForgotten = { [room = app.room] _ in forgotten.withLock { $0.append(room.isOpen) } }
        app.assembly.heard(.screenDarkened)
        await app.goesOn { !app.room.isOpen && forgotten.withLock { $0.contains(false) } }
        #expect(app.assembly.voiceSession.locks == locks)
        app.assembly.heard(.personReturned)
        await app.goesOn { app.room.isOpen }
        #expect(app.room.opens == 2)
        await app.end()
    }

    @Test func whatTheSystemSaysClosesTheMicrophoneOfTheNameToo() async throws {
        let app = try await App()
        app.assembly.presenceChanged(false)
        await app.goesOn { !app.room.isOpen }
        app.assembly.presenceChanged(true)
        await app.goesOn { app.room.isOpen }
        #expect(app.room.opens == 2)
        await app.end()
    }

    @Test func turnedOffItHearsNothing() async throws {
        let app = try await App()
        app.assembly.applyWake(WakeSettings(isEnabled: false, phrases: ["Versailles"]))
        await app.goesOn { !app.room.isOpen }
        #expect(app.room.opens == 1)
        await app.end()
    }
}
