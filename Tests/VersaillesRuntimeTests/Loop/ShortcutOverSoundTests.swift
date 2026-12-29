import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport
@testable import VersaillesRuntime

/// The microphone of the shortcut hears this computer too. Words measured to have come out of it give no order. Only that clear proof
/// bars them: in doubt, or with nothing measured, whoever holds the key said them.
@Suite("With the shortcut held, words this computer played give no order", .timeLimit(.minutes(1)))
struct ShortcutOverSoundTests {
    /// What the measure says, once it is let say it.
    private actor Measure {
        private var voice: MeasuredVoice?, isShut: Bool, waiting: [CheckedContinuation<Void, Never>] = []
        private(set) var asked: [String] = []
        init(_ voice: MeasuredVoice?, isShut: Bool = false) { (self.voice, self.isShut) = (voice, isShut) }
        func of(_ words: String) async -> MeasuredVoice? {
            asked.append(words)
            if isShut { await withCheckedContinuation { waiting.append($0) } }
            return voice
        }
        func open() {
            isShut = false
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    private static let step = LoopTestFixtures.step(.press(try! KeyCombo(key: "t", modifiers: [.command])), origin: .fastPath)

    private struct Bench {
        let coordinator: SessionCoordinator
        let router = FakeTurnRouter(routeHandler: { _, _ in .local(steps: [ShortcutOverSoundTests.step], spokenReply: nil) })
        let executor = FakeStepExecutor(), overlay = LoopFakeOverlay(confirmationBehavior: .hang)

        init(_ measure: Measure, gate: FakeStepGate = FakeStepGate()) {
            coordinator = SessionCoordinator(dependencies: SessionCoordinator.Dependencies(
                router: router, gate: gate, executor: executor, observer: FakeObserver(), voice: FakeVoiceIO(), overlay: overlay,
                journal: ActionJournal(), eventBus: EventBus(), measureVoice: { words, _, _ in await measure.of(words) },
                peekVoice: { words, _, _ in await measure.of(words) }))
        }

        var ran: Bool { get async { await !executor.executedSteps.isEmpty } }
        var saysItWasTheComputer: Bool {
            get async { await overlay.states.contains { $0.1 == SpokenMessages.thatWasTheComputer() } }
        }
    }

    private static func said(_ text: String = "abre uma aba", _ origin: RequestOrigin = .shortcut, isFinal: Bool = true,
                             hasTimes: Bool = true) -> Transcript {
        var transcript = LoopTestFixtures.transcript(text, isFinal: isFinal)
        transcript.origin = origin
        if hasTimes { transcript.wordTimes = [1_000_000_000, 2_000_000_000] }
        return transcript
    }

    @Test("a stop cancels a shortcut still waiting for its voice measurement",
          arguments: ["cancela", "interrompe", "para tudo", "stop", "cancel"])
    func stoppedWhileMeasuring(stop: String) async {
        let measure = Measure(.room, isShut: true)
        let bench = Bench(measure)
        let words = Self.said(stop == "stop" || stop == "cancel" ? "open a tab" : "abre uma aba")
        let turn = Task { await bench.coordinator.runTurn(transcript: words) }
        #expect(await waitUntil { await !measure.asked.isEmpty })
        await bench.coordinator.handleTranscript(Self.said(stop, .typed))
        await measure.open()
        await turn.value
        #expect(await bench.router.routedTranscripts.isEmpty)
        #expect(await !bench.ran)
        await bench.coordinator.stop()
    }

    @Test("a stop said by the voice, with an old time, still cancels the shortcut whose sound is being read")
    func aVoiceStopForAnOldTimeStillCancelsMeasuring() async {
        let measure = Measure(.room, isShut: true)
        let bench = Bench(measure)
        await bench.coordinator.beginListening()
        let turn = Task { await bench.coordinator.runTurn(transcript: Self.said()) }
        #expect(await waitUntil { await !measure.asked.isEmpty })
        await bench.coordinator.interrupt(source: .voice, saidAt: .distantPast)
        await measure.open()
        await turn.value
        #expect(await bench.router.routedTranscripts.isEmpty)
        #expect(await !bench.ran)
        await bench.coordinator.stop()
    }

    @Test("words measured as this computer's reach no router and run nothing, and the pill says why")
    func theComputers() async {
        let bench = Bench(Measure(.loudspeaker))
        await bench.coordinator.runTurn(transcript: Self.said())
        #expect(await !bench.ran)
        #expect(await bench.router.routedTranscripts.isEmpty)
        #expect(await bench.saysItWasTheComputer)
        await bench.coordinator.stop()
    }

    @Test("the person's, words in doubt and words nobody could measure run as before",
          arguments: [MeasuredVoice.room, .silence, .mixed, .partly, nil])
    func anythingElse(voice: MeasuredVoice?) async {
        let bench = Bench(Measure(voice))
        await bench.coordinator.runTurn(transcript: Self.said())
        #expect(await bench.ran)
        #expect(await !bench.saysItWasTheComputer)
        await bench.coordinator.stop()
    }

    @Test("nothing is measured of what is typed, of a stop, or of words with no times")
    func nothingToMeasure() async {
        for transcript in [Self.said("abre uma aba", .typed), Self.said("para"), Self.said(hasTimes: false)] {
            let measure = Measure(.loudspeaker)
            let bench = Bench(measure)
            await bench.coordinator.runTurn(transcript: transcript)
            #expect(await measure.asked.isEmpty, "\(transcript.text), \(transcript.origin)")
            await bench.coordinator.stop()
        }
    }

    @Test("a request waits for the whole verdict before anything of it runs, and the sound is read once")
    func theWholeVerdict() async {
        let measure = Measure(.loudspeaker, isShut: true)
        let bench = Bench(measure)
        let words = Self.said()
        let early = Task { await bench.coordinator.isFromThisComputer(words) }
        let turn = Task { await bench.coordinator.runTurn(transcript: words) }
        #expect(await waitUntil { await !measure.asked.isEmpty })
        try? await Task.sleep(for: .milliseconds(250))
        #expect(await bench.router.routedTranscripts.isEmpty)
        await measure.open()
        await turn.value
        #expect(await early.value)
        #expect(await !bench.ran)
        #expect(await measure.asked.count == 1)
        await bench.coordinator.stop()
    }

    /// A fast command goes on after `ComputerVerdict.fastLimit`. If it turns out to ask something, the question waits for the rest.
    @Test("no question of a command that went on early is asked before the whole verdict", arguments: [true, false])
    func noQuestionBefore(isTheComputers: Bool) async {
        let confirm = FakeStepGate { step, _ in
            .confirm(request: ConfirmationRequest(id: UUID(), summary: "Apagar?", risk: .high, step: step,
                                                  expiresAt: Date().addingTimeInterval(600)),
                     evaluation: SafetyEvaluation(verdict: .confirm, risk: .high, reasons: [.possibleDataLoss], summary: "Apagar?",
                                                  requiresPhysicalConfirmation: false, voiceConfirmationAllowed: true,
                                                  sessionRememberAllowed: false))
        }
        let bench = Bench(Measure(nil), gate: confirm)
        let measure = Measure(isTheComputers ? .loudspeaker : .room, isShut: true)
        let verdict = ComputerVerdict { await measure.of("apaga") == .loudspeaker }
        // As the runner of a held sentence hands over a part of it: no times of its own.
        let clause = Self.said("apaga", hasTimes: false)
        await bench.coordinator.holdQuestions(of: clause.id, for: verdict)
        let turn = Task { await bench.coordinator.runTurn(transcript: clause) }
        #expect(await waitUntil { await !measure.asked.isEmpty })
        try? await Task.sleep(for: .milliseconds(250))
        #expect(await bench.overlay.confirmationRequests.isEmpty)
        await measure.open()
        if isTheComputers {
            await turn.value
            #expect(await bench.overlay.confirmationRequests.isEmpty)
            #expect(await !bench.ran)
        } else {
            #expect(await waitUntil { await !bench.overlay.confirmationRequests.isEmpty })
        }
        await bench.coordinator.stop()
        await turn.value
    }

    @Test("a fast command waits for a verdict no longer than its limit, and a turn waits for all of it")
    func theLimit() async {
        let measure = Measure(.loudspeaker, isShut: true)
        let verdict = ComputerVerdict { await measure.of("abre") == .loudspeaker }
        let began = ContinuousClock.now
        #expect(await !verdict.saysSo(within: ComputerVerdict.fastLimit))
        #expect(ContinuousClock.now - began >= ComputerVerdict.fastLimit)
        await measure.open()
        #expect(await verdict.saysSo())
        #expect(await verdict.saysSo(within: ComputerVerdict.fastLimit))
    }
}
