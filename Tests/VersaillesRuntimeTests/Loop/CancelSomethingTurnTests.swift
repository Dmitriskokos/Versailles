import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// "Cancela a reunião das três" is a request when nothing runs, and a stop when something does or a question waits.
@Suite("Cancelling something, in the session", .timeLimit(.minutes(5)))
struct CancelSomethingTurnTests {
    private struct Bench {
        let coordinator: SessionCoordinator
        let router: FakeTurnRouter
        let executor: FakeStepExecutor
        let overlay = LoopFakeOverlay(confirmationBehavior: .hang)
        let eventBus: EventBus

        /// `isSlow`: its step is still being done when the next words come.
        init(isSlow: Bool = false) {
            let step = LoopTestFixtures.step(.wait(milliseconds: 20))
            let bus = EventBus()
            eventBus = bus
            router = FakeTurnRouter { _, _ in isSlow ? .local(steps: [step]) : .planner(stream: makePlannedStream([.control(.done)])) }
            executor = isSlow ? FakeStepExecutor(stepDelay: .seconds(600), time: ManualTimeSource()) : FakeStepExecutor()
            coordinator = SessionCoordinator(dependencies: SessionCoordinator.Dependencies(
                router: router, gate: SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore()), executor: executor,
                observer: FakeObserver(), voice: FakeVoiceIO(), overlay: overlay, journal: ActionJournal(), eventBus: bus,
                stopListener: FakeStopListener()))
        }

        func said(_ text: String, _ origin: RequestOrigin = .shortcut) -> Transcript {
            var transcript = LoopTestFixtures.transcript(text)
            transcript.origin = origin
            transcript.soundWhileSaid = false
            return transcript
        }
        var asked: [String] { get async { await router.routedTranscripts.map(\.text) } }
    }

    @Test(arguments: ["cancela a reunião das três", "cancela a pizza", "cancel my two o'clock with Dana"])
    func isARequestWithNothingRunning(text: String) async {
        for origin in [RequestOrigin.shortcut, .wakePhrase, .openMicrophone] {
            let bench = Bench()
            await bench.coordinator.runTurn(transcript: bench.said(text, origin))
            #expect(await bench.asked == [text], "\(origin)")
        }
    }

    /// With the shortcut held, the pause after "cancela" stops at once, and the session shows as stopped when the rest comes.
    @Test func isARequestAfterAPauseThatStoppedNothing() async {
        let bench = Bench()
        await bench.coordinator.beginListening()
        await bench.coordinator.interrupt(source: .voice, keepsMicrophone: true)
        #expect(await bench.coordinator.state == .interrupted)
        await bench.coordinator.runTurn(transcript: bench.said("cancela a reunião das três"))
        #expect(await bench.asked == ["cancela a reunião das três"])
    }

    @Test(arguments: ["cancela", "cancela isso", "cancela por favor", "cancel that", "cancela o pedido"])
    func asksForNothingByItself(text: String) async {
        let bench = Bench()
        await bench.coordinator.runTurn(transcript: bench.said(text))
        #expect(await bench.asked.isEmpty)
        #expect(await bench.coordinator.state == .idle)
    }

    @Test(arguments: ["cancela", "cancela isso", "cancel that", "cancela a reunião das três", "cancel my two o'clock with Dana"])
    func stopsWhatRuns(text: String) async {
        let bench = Bench(isSlow: true)
        await bench.coordinator.handleTranscript(bench.said("devagar"))
        #expect(await waitUntil { await !bench.executor.executedSteps.isEmpty })
        await bench.coordinator.handleTranscript(bench.said(text))
        #expect(await bench.coordinator.state == .interrupted)
        #expect(await bench.asked == ["devagar"], "nothing new is asked")
        await bench.coordinator.stop()
    }

    /// A stop said before the turn began still stops the request that runs.
    @Test func aStopSaidBeforeTheTurnBeganStillStopsIt() async {
        let bench = Bench(isSlow: true)
        await bench.coordinator.handleTranscript(bench.said("devagar"))
        #expect(await waitUntil { await !bench.executor.executedSteps.isEmpty })
        await bench.coordinator.interrupt(source: .ui, saidAt: Date().addingTimeInterval(-60))
        #expect(await bench.coordinator.state == .interrupted)
        await bench.coordinator.stop()
    }

    /// A stop said before the listening now here is not for it: the stop waited, and a new request began meanwhile.
    @Test func anOldStopDoesNotStopANewListening() async {
        let bench = Bench()
        await bench.coordinator.beginListening()
        #expect(await bench.coordinator.state == .listening)
        let oldStop = Date().addingTimeInterval(-60)
        await bench.coordinator.interrupt(source: .ui, saidAt: oldStop)
        #expect(await bench.coordinator.state == .listening)
        await bench.coordinator.stop()
    }

    /// A safety stop said before the listening now here still stops it: only a hand stop is for what it already stopped.
    @Test func anOldSafetyStopStillStopsANewListening() async {
        let bench = Bench()
        await bench.coordinator.beginListening()
        #expect(await bench.coordinator.state == .listening)
        await bench.coordinator.interrupt(for: nil, saidAt: Date().addingTimeInterval(-60))
        #expect(await bench.coordinator.state == .interrupted)
        await bench.coordinator.stop()
    }

    /// The stop of what was already stopped says it once.
    @Test func stoppingTheSameTurnTwiceShowsItOnce() async {
        let bench = Bench(isSlow: true), events = await EventCollector(bus: bench.eventBus)
        await bench.coordinator.handleTranscript(bench.said("devagar"))
        #expect(await waitUntil { await !bench.executor.executedSteps.isEmpty })
        await bench.coordinator.interrupt(source: .ui)
        await bench.coordinator.interrupt(source: .ui)
        await bench.eventBus.publish(.assistantSpeech("fim"))
        #expect(await events.waitFor { $0.contains(.assistantSpeech("fim")) })
        #expect(await events.interrupts() == [.ui])
        await events.stop()
        await bench.coordinator.stop()
    }
}
