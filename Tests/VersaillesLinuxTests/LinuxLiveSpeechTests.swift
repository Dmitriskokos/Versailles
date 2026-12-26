import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// Writes what a test says was understood, in the listening that is open.
private final class Writer: OnDeviceSpeechRecognizing, @unchecked Sendable {
    let id = ProviderID(rawValue: "teste"), kind = ProviderKind.speechToText, displayName = "Teste"
    let capabilities: Set<Capability> = [.speechToText]
    private let lock = NSLock()
    private var words: AsyncThrowingStream<Transcript, Error>.Continuation?
    private var whole: String?, count = 0
    /// How many it began to write.
    var sentences: Int { lock.withLock { count } }

    func supportedLocales() async -> [String] { ["pt-BR"] }
    func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession {
        let (transcripts, words) = AsyncThrowingStream<Transcript, Error>.makeStream()
        lock.withLock { (self.words, count) = (words, count + 1) }
        return Session(transcripts: transcripts) { [self] in
            if let whole = lock.withLock({ whole }) { write(whole, isFinal: true) }
            words.finish()
        }
    }

    /// `pause`: the person stopped a moment after them.
    func hears(_ text: String, pause: Bool = true) { write(text, isFinal: false, pause: pause) }
    /// The whole sentence, once it ends.
    func ends(with text: String) { lock.withLock { whole = text } }

    private func write(_ text: String, isFinal: Bool, pause: Bool = false) {
        _ = lock.withLock { words }?.yield(Transcript(id: UUID(), text: text, isFinal: isFinal, locale: "pt-BR", startedAt: Date(), updatedAt: Date(),
                                                      providerID: id.rawValue, endsSegment: pause))
    }

    private struct Session: SpeechToTextSession {
        let transcripts: AsyncThrowingStream<Transcript, Error>
        let ends: @Sendable () -> Void
        func append(_ chunk: AudioChunk) async throws {}
        func finishInput() async throws { ends() }
        func cancel() async { ends() }
    }
}

/// Asks before anything is done.
private struct AsksFirst: StepGate {
    /// How long the question waits.
    let limit: TimeInterval
    func evaluate(step: ActionStep, context: StepGateContext) async -> StepGateDecision {
        .confirm(request: ConfirmationRequest(id: UUID(), summary: "Abrir o programa?", risk: .medium, step: step, expiresAt: Date().addingTimeInterval(limit)),
                 evaluation: SafetyEvaluation(verdict: .confirm, risk: .medium, reasons: [], summary: "Abrir o programa?", requiresPhysicalConfirmation: false,
                                              voiceConfirmationAllowed: true, sessionRememberAllowed: false, voiceApproval: .alone))
    }
}

/// What was drawn, and questions nobody clicks on.
private final class UnansweredOverlay: Overlay {
    let base = FakeOverlay()
    func show(state: AgentState, detail: String?) async { await base.show(state: state, detail: detail) }
    func highlight(_ rect: Rect, style: HighlightStyle) async {}
    func showPointerIntent(at point: Point) async {}
    func requestConfirmation(_ request: ConfirmationRequest) async -> Bool {
        try? await Task.sleep(for: .seconds(60))
        return false
    }
    func hide() async { await base.hide() }
}

/// The app's own session, with the shortcut held, over a microphone, a recognizer and hands that are not there.
@Suite("A sentence that starts before its end", .timeLimit(.minutes(1))) struct LinuxLiveSpeechTests {
    private final class App {
        let bench: Bench, assembly: WindowsSessionAssembly
        let microphone = SpokenMicrophone(), writer = Writer(), hands = CountingHands(), host = LinuxUIHost(), pill = UnansweredOverlay()
        var overlay: FakeOverlay { pill.base }
        private var now = WindowsAudioInput.hostTimeNanos() - 20_000_000_000

        /// `asks`: before it does anything, and for how long. `plays`: something plays on the computer, nil when nobody can tell.
        init(asks: TimeInterval? = nil, plays: Bool? = false) async throws {
            bench = try Bench()
            assembly = WindowsSessionAssembly(uiHost: host, overlay: pill, secrets: bench.secrets, transport: MockHTTPTransport(),
                                              configurationStore: bench.store, microphone: WindowsAudioInput(device: microphone.device), soundPlaying: { plays })
            assembly.voiceModels = bench.voice
            assembly.test = .init(observer: EditorInFront(), executor: hands, gate: asks.map { AsksFirst(limit: $0) }, recognizer: writer)
            await assembly.setSilentMode(true)
            await assembly.start()
            assembly.catalog.replaceApps([InstalledApp(displayName: "Calculadora", bundleID: "org.example.Calculator", path: "/usr/bin/true"),
                                          InstalledApp(displayName: "Relógio", bundleID: "org.example.Clock", path: "/usr/bin/true")])
        }

        /// The person goes on talking until something happens.
        func talks(until what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ isDone: () async -> Bool) async throws {
            try await eventually(what, sourceLocation: sourceLocation) {
                if await isDone() { return true }
                microphone.hear([12_000], from: now)
                now += 10_000_000
                return false
            }
        }
        /// A test hears faster than the clock, from a moment that was already. What is said from here on is said now.
        func isNow() { now = max(now, WindowsAudioInput.hostTimeNanos()) }
        /// At the pace of a person: a loud sound that goes on for long enough is the noise of the room.
        func talks(for milliseconds: Int) async throws { try await hears(12_000, for: milliseconds) }
        func pauses(for milliseconds: Int) async throws { try await hears(0, for: milliseconds) }
        private func hears(_ level: Int16, for milliseconds: Int) async throws {
            for _ in 0..<milliseconds / 10 {
                microphone.hear([level], from: now)
                now += 10_000_000
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        /// Held for longer than a tap.
        func press() async throws {
            let pressed = now
            assembly.heard(.shortcut(.pressed, at: pressed))
            try await talks(until: "it hears the person") {
                await assembly.currentSession()?.state == .listening && assembly.voiceOfTheSession?.isHearing == true && now > pressed + 400_000_000
            }
        }
        /// Pressed once, and not held: a pause ends the sentence, and the microphone goes on for what comes next.
        func call() async throws {
            assembly.heard(.hotkeyPressed)
            try await talks(until: "it hears the person") { assembly.voiceOfTheSession?.isHearing == true }
        }
        /// The person stops talking, and the room is quiet until something happens.
        func pauses(until what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ isDone: () async -> Bool) async throws {
            try await eventually(what, sourceLocation: sourceLocation) {
                if await isDone() { return true }
                microphone.hear([0], from: now)
                now += 10_000_000
                return false
            }
        }
        func release() { assembly.heard(.shortcut(.released, at: now)) }
        func opens(_ count: Int) async throws { try await talks(until: "\(count) opened") { await opened.count >= count } }
        func shows(_ words: String) async throws { try await talks(until: "\(words) is shown") { shown.contains { $0.hasPrefix(words) } } }
        func rests() async throws {
            try await eventually("nothing goes on") { await assembly.isResting() && assembly.voiceOfTheSession?.isMidRequest != true }
        }
        var opened: [String] {
            get async { await hands.actions.compactMap { if case let .openApplication(name) = $0 { name } else { nil } } }
        }
        var shown: [String] { overlay.recordedStates().compactMap(\.detail) }
        func end() async {
            await assembly.stop()
            host.stop()
            bench.end()
        }
    }

    @Test func theFirstPartRunsWhileThePersonTalks() async throws {
        let app = try await App()
        try await app.press()
        app.writer.hears("abre a calculadora e")
        try await app.opens(1)
        #expect(await app.opened == ["Calculadora"])
        #expect(app.microphone.isOpen && app.microphone.opens == 1, "the person is still talking")
        app.writer.ends(with: "Abre a calculadora e abre o relógio.")
        app.release()
        try await app.opens(2)
        try await app.rests()
        #expect(await app.opened == ["Calculadora", "Relógio"], "the end brings only the rest")
        await app.end()
    }

    /// Which of the two stands is for the AI model to tell, and this app has none: neither the first nor both.
    @Test("with a correction in it, the first thing is not done", arguments: ["Abre a calculadora, não, abre o relógio.", "Abre a calculadora, não, o relógio."])
    func whatIsTakenBackIsNotDone(said: String) async throws {
        let app = try await App()
        try await app.press()
        app.writer.hears("abre a calculadora", pause: false)
        app.writer.hears("abre a calculadora não", pause: false)
        app.writer.ends(with: said)
        try await app.shows("abre a calculadora não")
        app.release()
        try await eventually("the whole sentence was judged") { app.overlay.recordedStates().last.map { $0.state != .listening } == true }
        try await app.rests()
        #expect(await app.opened.isEmpty)
        await app.end()
    }

    @Test func whatRanIsNotRunAgain() async throws {
        let app = try await App()
        try await app.press()
        app.writer.hears("abre a calculadora e")
        try await app.opens(1)
        app.writer.ends(with: "Abre a calculadora.")
        app.release()
        try await app.rests()
        #expect(await app.opened == ["Calculadora"])
        await app.end()
    }

    @Test("an end that says something else runs nothing more, and says so") func anotherEndIsTold() async throws {
        let app = try await App()
        try await app.press()
        app.writer.hears("abre a calculadora e")
        try await app.opens(1)
        app.writer.ends(with: "Abre o livro de receitas e abre o relógio.")
        app.release()
        try await eventually("it says so") { app.overlay.recordedStates().last?.state == .error }
        try await app.rests()
        #expect(await app.opened == ["Calculadora"])
        await app.end()
    }

    /// With no AI model to tell which of the two stands, what already ran is all that runs.
    @Test func aCorrectionOfTheRestRunsNothingMore() async throws {
        let app = try await App()
        try await app.press()
        app.writer.hears("abre a calculadora e")
        try await app.opens(1)
        app.writer.ends(with: "Abre a calculadora e abre o relógio, não, abre o navegador.")
        app.release()
        try await eventually("the whole sentence was judged") { app.overlay.recordedStates().last.map { $0.state != .listening } == true }
        try await app.rests()
        #expect(await app.opened == ["Calculadora"])
        await app.end()
    }

    /// A film may have said it, and with no hand on the shortcut only the whole sentence tells.
    @Test("with something playing, or nobody to tell, a request nobody holds the shortcut for waits for its end", arguments: [true, nil])
    func overSoundItWaitsForTheEnd(plays: Bool?) async throws {
        let app = try await App(plays: plays)
        try await app.call()
        app.writer.hears("abre a calculadora e", pause: false)
        try await app.shows("abre a calculadora")
        try await app.talks(for: 1_500)
        #expect(await app.opened.isEmpty)
        app.writer.ends(with: "Abre a calculadora.")
        try await app.pauses(until: "the end brings it") { await !app.opened.isEmpty }
        try await app.rests()
        #expect(await app.opened == ["Calculadora"])
        await app.end()
    }

    @Test("a question is answered by what is said to it, and by nothing said before it", arguments: [("Confirmar.", 1), ("Para.", 0)])
    func onlyAnAnswerApproves(answer: String, opened: Int) async throws {
        let app = try await App(asks: 60)
        try await app.call()
        app.writer.hears("abre a calculadora e")
        try await app.talks(until: "it asks") { app.overlay.recordedStates().last?.state == .awaitingConfirmation }
        app.writer.hears("abre a calculadora e confirma", pause: false)
        app.writer.ends(with: "Abre a calculadora. Confirmar.")
        let sentences = app.writer.sentences
        try await app.pauses(until: "the sentence ends") { app.writer.sentences > sentences }
        try await app.pauses(until: "nobody talks") { app.assembly.voiceOfTheSession?.isHearing == false }
        #expect(await app.assembly.currentSession()?.pendingQuestion != nil)
        #expect(app.overlay.recordedStates().last?.state == .awaitingConfirmation, "the words are not written over the question")
        #expect(await app.opened.isEmpty)
        // It takes a moment to read: a voice that begins with the question on the screen began before it.
        try await app.pauses(for: 500)
        app.writer.ends(with: answer)
        app.isNow()
        try await app.talks(until: "the person answers") { app.assembly.voiceOfTheSession?.isHearing == true }
        try await app.pauses(until: "it is answered") { await app.assembly.currentSession()?.pendingQuestion == nil }
        try await app.rests()
        #expect(await app.opened.count == opened)
        await app.end()
    }

    @Test func aYesThatComesTooLateIsNobodys() async throws {
        let app = try await App(asks: 1.5)
        try await app.call()
        app.writer.hears("abre a calculadora e")
        try await app.talks(until: "it asks") { app.overlay.recordedStates().last?.state == .awaitingConfirmation }
        app.writer.ends(with: "Abre a calculadora.")
        let sentences = app.writer.sentences
        try await app.pauses(until: "the sentence ends") { app.writer.sentences > sentences }
        app.writer.ends(with: "Confirmar.")
        app.isNow()
        // It begins with the question there, and ends without it.
        try await app.talks(until: "nobody waits for it") { await app.assembly.currentSession()?.pendingQuestion == nil }
        try await app.pauses(until: "nobody talks") { app.assembly.voiceOfTheSession?.isHearing != true }
        try await app.rests()
        #expect(await app.opened.isEmpty)
        await app.end()
    }

    @Test("the lock of the screen ends the rest of a sentence that ran in part, also with the hands still busy with the first")
    func theLockEndsTheRest() async throws {
        let app = try await App()
        try await app.press()
        app.hands.gate.shut()
        app.writer.hears("abre a calculadora e")
        try await app.opens(1)
        app.writer.ends(with: "Abre a calculadora e abre o relógio.")
        app.writer.hears("abre a calculadora e abre o relógio e")
        try await app.shows("abre a calculadora e abre o relógio")
        let leaving = Task { [assembly = app.assembly] in await assembly.personLeft() }
        try await eventually("the microphone closes") { !app.microphone.isOpen }
        // Back at once, with the first part still being done.
        await app.assembly.personReturned()
        app.hands.gate.open()
        await leaving.value
        app.release()
        try await app.rests()
        // Time for what was on its way.
        try await Task.sleep(for: .milliseconds(400))
        #expect(await app.opened == ["Calculadora"])
        #expect(!app.microphone.isOpen)
        await app.end()
    }

    @Test func thePersonSeesTheWordsAndNoSecret() async throws {
        let app = try await App()
        try await app.press()
        app.writer.hears("me explica em poucas palavras", pause: false)
        try await app.shows("me explica em poucas palavras")
        app.writer.hears("minha senha é Segredo99", pause: false)
        try await app.shows("minha senha")
        #expect(!app.shown.contains { $0.contains("Segredo99") }, "\(app.shown)")
        app.assembly.heard(.shortcut(.cancelled, at: WindowsAudioInput.hostTimeNanos()))
        try await app.rests()
        #expect(await app.hands.actions.isEmpty)
        await app.end()
    }
}
