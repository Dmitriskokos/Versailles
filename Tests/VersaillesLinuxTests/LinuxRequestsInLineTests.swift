import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// Hears what the test says, already in words.
private actor Spoken: WindowsRequestVoice {
    nonisolated let events: AsyncStream<VoiceEvent>
    private let heard: AsyncStream<VoiceEvent>.Continuation
    nonisolated let errors = AsyncStream<VersaillesError> { _ in }

    init() { (events, heard) = AsyncStream.makeStream(of: VoiceEvent.self) }
    func startListening(locale: String, format: AudioFormat) async throws {}
    func stopListening() async {}
    func speak(_ text: String, voice: String?, locale: String) async throws {}
    func stopSpeaking() async {}
    func setManualEndpointing(_ manual: Bool) async {}
    func finishUtterance() async {}
    /// `partial`: with a pause after it, and the end still to come.
    nonisolated func say(_ text: String, partial: Bool = false, at host: UInt64? = nil, measured: MeasuredVoice? = nil) {
        let now = Date()
        var said = Transcript(id: UUID(), text: text, isFinal: !partial, locale: "pt-BR", startedAt: now, updatedAt: now,
                              providerID: "teste", endsSegment: partial)
        if let host { said.wordTimes = [host, host] }
        said.measured = measured
        heard.yield(.transcript(said))
        if !partial { heard.yield(.endpointReached) }
    }
}

/// Each request is one step. Held requests wait on a signal until let go or cancelled.
private actor Requests: TurnRouter {
    private(set) var asked: [String] = []
    private(set) var done: [String] = []
    private(set) var stopped: [String] = []
    private var held: Set<String> = []
    private var gates: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var stoppedWaiters: [CheckedContinuation<Void, Never>] = []

    func hold(_ request: String) { held.insert(request) }

    func letGo(_ request: String) {
        held.remove(request)
        let waiting = gates.removeValue(forKey: request) ?? []
        for continuation in waiting { continuation.resume() }
    }

    func waitUntilAsked(count: Int) async {
        await waitWhile { asked.count < count }
    }

    func waitUntilDone(_ request: String) async {
        await waitWhile { !done.contains(request) }
    }

    func waitUntilStopped() async {
        guard stopped.isEmpty else { return }
        await withCheckedContinuation { stoppedWaiters.append($0) }
    }

    func route(transcript: Transcript, context: RoutingContext) async throws -> TurnRoute {
        let text = transcript.text
        asked.append(text)

        if held.contains(text) {
            do {
                try await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        guard held.contains(text) else {
                            continuation.resume()
                            return
                        }
                        gates[text, default: []].append(continuation)
                    }
                    try Task.checkCancellation()
                } onCancel: {
                    Task { await self.letGo(text) }
                }
            } catch {
                stopped.append(text)
                let waiters = stoppedWaiters
                stoppedWaiters = []
                for waiter in waiters { waiter.resume() }
                throw error
            }
        }
        try Task.checkCancellation()
        done.append(text)
        let action: Action = text == LinuxRequestsInLineTests.asking ? .openApplication(name: "Notas") : .wait(milliseconds: 1)
        return .local(steps: [ActionStep(id: UUID(), action: action, origin: .fastPath)])
    }
}

/// Opening a program asks. Nothing else does.
private struct AsksToOpen: StepGate {
    func evaluate(step: ActionStep, context: StepGateContext) async -> StepGateDecision {
        guard case .openApplication = step.action else { return .allow }
        return .confirm(
            request: ConfirmationRequest(id: UUID(), summary: "Abrir?", risk: .medium, step: step, expiresAt: Date().addingTimeInterval(3600)),
            evaluation: SafetyEvaluation(verdict: .confirm, risk: .medium, reasons: [], summary: "Abrir?", requiresPhysicalConfirmation: false,
                                         voiceConfirmationAllowed: true, sessionRememberAllowed: false))
    }
}

private actor Steps: StepExecutor {
    private(set) var opened = 0
    func executeStep(_ step: ActionStep, approvedTarget: ScreenElement?) async -> ActionExecutionResult {
        if case .openApplication = step.action { opened += 1 }
        return ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: true)
    }
    func resetInterruptState() async {}
    nonisolated func stopMonitoring() {}
}

private struct Desktop: Observer {
    func currentObservation() async throws -> ObservationUpdate {
        ObservationUpdate(snapshot: AccessibilitySnapshot(app: AppRef(name: "Files", pid: 10), elements: [], capturedAt: Date()))
    }
    func reobserve(after action: Action) async throws -> ObservationUpdate { try await currentObservation() }
}

/// Signals when a confirmation or pill state is shown. Buttons are pressed by nobody.
private actor Silent: Overlay {
    private var askedWaiters: [CheckedContinuation<Void, Never>] = []
    private var shownWaiters: [CheckedContinuation<Void, Never>] = []
    private var holdNextShow: CheckedContinuation<Void, Never>?
    private var shouldHoldShow = false
    private var heldDetail: String?
    private(set) var isAsking = false

    func holdShow(of detail: String? = nil) {
        shouldHoldShow = true
        heldDetail = detail
    }

    func letShowGo() {
        shouldHoldShow = false
        heldDetail = nil
        holdNextShow?.resume()
        holdNextShow = nil
    }

    func waitUntilShown() async {
        guard holdNextShow == nil else { return }
        await withCheckedContinuation { shownWaiters.append($0) }
    }

    func waitUntilAsking() async {
        guard !isAsking else { return }
        await withCheckedContinuation { askedWaiters.append($0) }
    }

    func show(state: AgentState, detail: String?) async {
        guard shouldHoldShow, heldDetail == nil || detail == heldDetail else { return }
        shouldHoldShow = false
        heldDetail = nil
        await withCheckedContinuation { continuation in
            holdNextShow = continuation
            let waiting = shownWaiters
            shownWaiters = []
            for waiter in waiting { waiter.resume() }
        }
    }

    func highlight(_ rect: Rect, style: HighlightStyle) async {}
    func showPointerIntent(at point: Point) async {}
    func requestConfirmation(_ request: ConfirmationRequest) async -> Bool {
        isAsking = true
        let waiting = askedWaiters
        askedWaiters = []
        for waiter in waiting { waiter.resume() }
        for await _ in AsyncStream<Void>(Void.self, { _ in }) {}
        return false
    }
    func hide() async {}
}

/// Parks the final in its `await` while the test stops or closes the speech.
private final class Pause: @unchecked Sendable {
    private let entered: (stream: AsyncStream<Void>, continuation: AsyncStream<Void>.Continuation)
    private let release: (stream: AsyncStream<Void>, continuation: AsyncStream<Void>.Continuation)
    private let lock = NSLock()
    private var armed: Bool

    init(armed: Bool = true) {
        self.armed = armed
        entered = AsyncStream.makeStream(of: Void.self)
        release = AsyncStream.makeStream(of: Void.self)
    }

    func arm() { lock.withLock { armed = true } }

    func pause() async {
        let shouldWait = lock.withLock { () -> Bool in
            guard armed else { return false }
            armed = false
            return true
        }
        guard shouldWait else { return }
        entered.continuation.yield(())
        var iterator = release.stream.makeAsyncIterator()
        _ = await iterator.next()
    }

    func waitUntilEntered() async {
        var iterator = entered.stream.makeAsyncIterator()
        _ = await iterator.next()
    }

    func letGo() { release.continuation.yield(()) }
}

/// Stops the session actor at a call the test chooses, so an await of `WindowsLiveSpeech` stays waiting.
private final class Hold: @unchecked Sendable {
    private let lock = NSLock()
    private var armed = false
    private let entered: (stream: AsyncStream<Void>, continuation: AsyncStream<Void>.Continuation)
    private let release = DispatchSemaphore(value: 0)

    init() { entered = AsyncStream.makeStream(of: Void.self) }

    func arm() { lock.withLock { armed = true } }

    func pass() {
        let wait = lock.withLock { () -> Bool in
            guard armed else { return false }
            armed = false
            return true
        }
        guard wait else { return }
        entered.continuation.yield(())
        release.wait()
    }

    func waitUntilEntered() async {
        var iterator = entered.stream.makeAsyncIterator()
        _ = await iterator.next()
    }

    func letGo() { release.signal() }
}

/// Requests of an open conversation on Linux, each one said whole while the ones before it still run.
@Suite("Requests of a conversation, in line (Linux)", .timeLimit(.minutes(5)))
struct LinuxRequestsInLineTests {
    static let asking = "abre o editor"
    private static let first = "abre a pintura", second = "abre a calculadora", third = "abre as fotos", last = "abre o relógio"

    private final class TestTime: @unchecked Sendable {
        private let lock = NSLock()
        private let origin = ContinuousClock.now
        private var elapsed = Duration.zero
        var now: ContinuousClock.Instant { lock.withLock { origin.advanced(by: elapsed) } }
        var host: UInt64 { lock.withLock { 1_000_000_000_000 + UInt64(elapsed / .nanoseconds(1)) } }
        func pass(_ duration: Duration) { lock.withLock { elapsed += duration } }
        var source: TextModelWaitClock {
            TextModelWaitClock(now: { self.now }, sleep: { deadline in
                while self.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            }, leaps: true)
        }
    }

    private struct LineBench {
        let requests = Requests(), steps = Steps(), microphone = Spoken(), overlay = Silent(), time = TestTime()
        let voice: CalledVoiceIO, session: SessionCoordinator, live: WindowsLiveSpeech
        private let hearing: Task<Void, Never>

        init(keepsTheMicrophone: Bool = true, onHostTime: (@Sendable () -> Void)? = nil, hears: Bool = true,
             peekVoice: (@Sendable (_ words: String, _ times: [UInt64], _ began: UInt64?) async -> MeasuredVoice?)? = nil,
             confirmPresent: (@Sendable () async -> Bool)? = nil) async {
            let voice = CalledVoiceIO(microphone)
            let (activity, _) = AsyncStream.makeStream(of: UserInputEvent.self)
            let session = SessionCoordinator(
                dependencies: .init(router: requests, gate: AsksToOpen(), executor: steps, observer: Desktop(), voice: voice, overlay: overlay,
                                    journal: ActionJournal(), eventBus: EventBus(), userActivity: activity,
                                    peekVoice: peekVoice, hostTime: { [time] in onHostTime?(); return time.host },
                                    confirmPresent: confirmPresent,
                                    keepsMicrophoneOnVoiceStop: { keepsTheMicrophone }),
                configuration: .init(confirmationTimeout: .seconds(3600), silentMode: true), system: .linux,
                timeSource: time.source)
            live = await WindowsLiveSpeech(over: voice, session: session, pill: overlay, grammar: { (FastPathEngine(), nil, nil) },
                                           isRequest: { _, _ in true }, frontmostApplication: { nil }, tell: { _ in })
            voice.live = live
            voice.answers(.init(pending: { await session.pendingQuestion }, isAnswer: { await session.isAnswer($0) }))
            hearing = hears ? Task { [events = voice.events] in
                for await event in events {
                    guard case let .transcript(words) = event, words.isFinal else {
                        await session.handleVoiceEvent(event)
                        continue
                    }
                    if voice.wasTaken(words) {
                        // It runs in the queue.
                    } else if let question = voice.question(of: words) {
                        await session.handleAnswer(words, to: question)
                    } else {
                        await session.handleVoiceEvent(event)
                    }
                    await voice.live?.handedOver(words.id)
                }
            } : Task {}
            (self.voice, self.session) = (voice, session)
            await session.start(monitorVoice: false)
            await listens()
        }

        func listens() async {
            await voice.press(conversation: true) {
                await session.beginListening()
            }
        }

        func inLine(_ count: Int) async {
            await pollWhile { await waiting < count }
        }

        @MainActor private var waiting: Int { live.live.queue.count + (live.live.queueTask == nil || live.live.isTurnRunning ? 0 : 1) }

        func isQuiet() async { await pollWhile { await live.live.queueTask != nil } }

        func ends(with request: String) async -> [String] {
            await requests.waitUntilDone(request)
            await isQuiet()
            return await requests.done
        }

        func end() async {
            hearing.cancel()
            await session.stop()
        }
    }

    private func busy(with first: String = first, _ others: [String] = [second, third]) async -> LineBench {
        let bench = await LineBench()
        await bench.requests.hold(first)
        bench.microphone.say(first)
        await bench.requests.waitUntilAsked(count: 1)
        for (count, words) in others.enumerated() {
            bench.microphone.say(words)
            await bench.inLine(count + 1)
        }
        return bench
    }

    private func makeAssembly(_ bench: Bench, overlay: any Overlay, router: any TurnRouter) async throws -> (WindowsSessionAssembly, WindowsLiveSpeech) {
        let assembly = WindowsSessionAssembly(overlay: overlay, secrets: bench.secrets, transport: MockHTTPTransport(),
                                              configurationStore: bench.store, microphone: WindowsAudioInput(device: SpokenMicrophone().device))
        assembly.presence = LinuxPresence(probe: { .init(locked: false, onScreen: true) }, observe: { _ in {} })
        assembly.test = .init(observer: Desktop(), executor: Steps(), router: { _ in router })
        await assembly.setSilentMode(true)
        await assembly.start()
        await assembly.ensureSession()
        let live = try #require(assembly.voiceOfTheSession?.live)
        return (assembly, live)
    }

    // 1. The second request waits for the first.
    @Test func theNextRequestWaits() async {
        let bench = await busy([Self.second])
        #expect(await bench.requests.asked == [Self.first])
        await bench.requests.letGo(Self.first)
        #expect(await bench.ends(with: Self.second) == [Self.first, Self.second])
        await bench.end()
    }

    // 2. Stopping stops everything, and what is said after is a new request.
    @Test(arguments: ["para", "pare", "cancela isso", "stop"], [false, true])
    func aStopIsForAllThatWaits(stop: String, afterAPause: Bool) async {
        let bench = await busy()
        if afterAPause { bench.microphone.say(stop, partial: true) }
        bench.microphone.say(stop)
        await pollWhile { await !bench.session.wasStopped }
        await bench.isQuiet()
        bench.microphone.say(Self.last)
        #expect(await bench.ends(with: Self.last) == [Self.last])
        await bench.end()
    }

    @Test(arguments: ["para", "cancela isso", "the hand"])
    func whatIsSaidRightAfterAStopIsANewRequest(stop: String) async {
        let bench = await busy()
        if stop == "the hand" {
            await bench.session.interrupt(source: .ui, keepsMicrophone: true)
        } else {
            bench.microphone.say(stop)
        }
        bench.microphone.say(Self.last)
        #expect(await bench.ends(with: Self.last) == [Self.last])
        await bench.end()
    }

    /// The stop goes whole to the session, and the next request is already in the line when the session stops:
    /// the same clock tick never makes it part of what the stop took.
    @Test(arguments: [true, false])
    func aRequestInLineWhenTheStopReachesTheSessionStillRuns(keepsTheMicrophone: Bool) async {
        let bench = await LineBench(keepsTheMicrophone: keepsTheMicrophone, hears: false)
        await bench.requests.hold(Self.first)
        let now = Date()
        await bench.session.handleTranscript(Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                                        providerID: "teste", origin: .typed))
        await bench.requests.waitUntilAsked(count: 1)
        let moment = Date()
        let stop = Transcript(id: UUID(), text: "pare já entendi", isFinal: true, locale: "pt-BR", startedAt: moment, updatedAt: moment,
                              providerID: "teste", origin: .shortcut)
        let last = Transcript(id: UUID(), text: Self.last, isFinal: true, locale: "pt-BR", startedAt: moment, updatedAt: moment,
                              providerID: "teste", conversation: .silence)
        #expect(await bench.live.takes(stop, soundPlaying: false, saidTo: nil) == false)
        #expect(await bench.live.takes(last, soundPlaying: false, saidTo: nil) == true)
        await bench.session.handleVoiceEvent(.transcript(stop))
        await bench.live.handedOver(stop.id)
        await pollWhile { await !bench.requests.done.contains(Self.last) }
        #expect(await bench.requests.done.contains(Self.last))
        await bench.end()
    }

    /// A final said before the stop stays stopped even when the stop was seen before it got here.
    @Test func aFinalSaidBeforeASeenStopIsTaken() async {
        let pause = Pause()
        let bench = await LineBench(keepsTheMicrophone: false, hears: false)
        await MainActor.run { bench.live.endsUtterance = { await pause.pause() } }
        await bench.requests.hold(Self.first)
        let now = Date()
        await bench.session.handleTranscript(Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                                        providerID: "teste", origin: .typed))
        await bench.requests.waitUntilAsked(count: 1)
        let moment = Date()
        let stop = Transcript(id: UUID(), text: "pare já entendi", isFinal: true, locale: "pt-BR", startedAt: moment, updatedAt: moment,
                              providerID: "teste", origin: .shortcut)
        let before = Transcript(id: UUID(), text: Self.last, isFinal: true, locale: "pt-BR",
                                startedAt: moment.addingTimeInterval(-1), updatedAt: moment.addingTimeInterval(-1),
                                providerID: "teste", conversation: .silence)
        #expect(await bench.live.takes(stop, soundPlaying: false, saidTo: nil) == false)
        let taking = Task { @MainActor in await bench.live.takes(before, soundPlaying: false, saidTo: nil) }
        await pause.waitUntilEntered()
        await bench.session.interrupt(source: .voice, keepsMicrophone: false, saidAt: moment)
        pause.letGo()
        #expect(await taking.value == true, "what was said before the stop never runs")
        await bench.end()
    }

    /// The request left the queue and waits for its verdict: a closed microphone does not throw it away.
    @Test func aRequestWaitingForItsVerdictSurvivesTheMicrophoneClosing() async {
        let pause = Pause()
        let bench = await LineBench(keepsTheMicrophone: false, hears: false,
                                    peekVoice: { _, _, _ in await pause.pause(); return nil })
        await bench.live.opened(runsEarly: true, held: false)
        let now = Date()
        var partial = Transcript(id: UUID(), text: Self.last, isFinal: false, locale: "pt-BR", startedAt: now, updatedAt: now,
                                 providerID: "teste", origin: .shortcut)
        partial.wordTimes = [100, 200]
        await MainActor.run { bench.live.live.hear(partial) }
        let final = Transcript(id: UUID(), text: Self.last, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "teste")
        await MainActor.run {
            bench.live.live.enqueue([LiveSpeechRequest(kind: .finalTurn(final), detail: Self.last, clause: .other)])
        }
        await pause.waitUntilEntered()
        await bench.live.closed()
        pause.letGo()
        await bench.requests.waitUntilDone(Self.last)
        #expect(await bench.requests.done == [Self.last])
        await bench.end()
    }

    /// The request is out of the queue and in the session, which has not left listening: a closed microphone does not throw it away.
    @Test func aRequestStartingInTheSessionSurvivesTheMicrophoneClosing() async {
        let pause = Pause(armed: false)
        let bench = await LineBench(keepsTheMicrophone: false, hears: false,
                                    confirmPresent: { await pause.pause(); return true })
        pause.arm()
        let now = Date()
        let final = Transcript(id: UUID(), text: Self.last, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "teste")
        await MainActor.run {
            bench.live.live.enqueue([LiveSpeechRequest(kind: .finalTurn(final), detail: Self.last, clause: .other)])
        }
        await pause.waitUntilEntered()
        #expect(await MainActor.run { bench.live.live.running?.text == Self.last && bench.live.live.starting == nil && bench.live.live.queue.isEmpty })
        await bench.live.closed()
        pause.letGo()
        await bench.requests.waitUntilDone(Self.last)
        #expect(await bench.requests.done == [Self.last])
        await bench.end()
    }

    /// A final said after a stop this line saw is not stopped by it when the speech is given up while it waits.
    @Test func aFinalSaidAfterASeenStopIsNotTaken() async {
        let pause = Pause()
        let bench = await LineBench(keepsTheMicrophone: false, hears: false)
        await MainActor.run { bench.live.endsUtterance = { await pause.pause() } }
        await bench.requests.hold(Self.first)
        let now = Date()
        await bench.session.handleTranscript(Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                                        providerID: "teste", origin: .typed))
        await bench.requests.waitUntilAsked(count: 1)
        let moment = Date()
        let stop = Transcript(id: UUID(), text: "pare já entendi", isFinal: true, locale: "pt-BR", startedAt: moment, updatedAt: moment,
                              providerID: "teste", origin: .shortcut)
        let last = Transcript(id: UUID(), text: Self.last, isFinal: true, locale: "pt-BR", startedAt: moment, updatedAt: moment,
                              providerID: "teste", conversation: .silence)
        #expect(await bench.live.takes(stop, soundPlaying: false, saidTo: nil) == false)
        let taking = Task { @MainActor in await bench.live.takes(last, soundPlaying: false, saidTo: nil) }
        await pause.waitUntilEntered()
        await bench.session.interrupt(source: .voice, keepsMicrophone: false, saidAt: moment)
        pause.letGo()
        #expect(await taking.value == false, "a final said after the stop is not stopped by it")
        await bench.end()
    }

    /// A final said before the stop, still waiting for the session, is stopped with it and never runs.
    @Test func aFinalSaidBeforeTheStopIsNotTaken() async throws {
        let pause = Pause()
        let bench = await LineBench(keepsTheMicrophone: false, hears: false)
        await MainActor.run { bench.live.endsUtterance = { await pause.pause() } }
        await bench.requests.hold(Self.first)
        let now = Date()
        await bench.session.handleTranscript(Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                                        providerID: "teste", origin: .typed))
        await bench.requests.waitUntilAsked(count: 1)

        var events = bench.voice.events.makeAsyncIterator()
        bench.microphone.say(Self.last)
        await pause.waitUntilEntered()
        await bench.session.interrupt(source: .escapeKey, saidAt: Date().addingTimeInterval(1))
        pause.letGo()
        let event = try #require(await events.next())
        guard case let .transcript(words) = event else { Issue.record("not a transcript"); await bench.end(); return }
        let taken = bench.voice.wasTaken(words)
        if !taken {
            await bench.session.handleVoiceEvent(event)
            await pollWhile { await bench.requests.asked.count < 2 }
        }
        #expect(taken, "the stop takes the final said before it")
        #expect(await bench.requests.asked == [Self.first])
        await bench.end()
    }

    /// A final said before the person left, still waiting for the session, goes with the conversation and never runs.
    @Test func aFinalSaidBeforeLeavingIsNotTaken() async throws {
        let pause = Pause()
        let bench = await LineBench(keepsTheMicrophone: false, hears: false)
        await MainActor.run { bench.live.endsUtterance = { await pause.pause() } }
        await bench.requests.hold(Self.first)
        let now = Date()
        await bench.session.handleTranscript(Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                                        providerID: "teste", origin: .typed))
        await bench.requests.waitUntilAsked(count: 1)

        var events = bench.voice.events.makeAsyncIterator()
        bench.microphone.say(Self.last)
        await pause.waitUntilEntered()
        await bench.requests.letGo(Self.first)
        await bench.requests.waitUntilDone(Self.first)
        await pollWhile {
            let state = await bench.session.state
            return state != .idle && state != .listening
        }
        await MainActor.run { bench.voice.endConversation() }
        await bench.voice.stopListening()
        pause.letGo()
        let event = try #require(await events.next())
        guard case let .transcript(words) = event else { Issue.record("not a transcript"); await bench.end(); return }
        let taken = bench.voice.wasTaken(words)
        if !taken {
            await bench.session.handleVoiceEvent(event)
            await pollWhile { await bench.requests.asked.count < 2 }
        }
        #expect(taken, "leaving takes the final said before it")
        #expect(await bench.requests.asked == [Self.first])
        await bench.end()
    }

    /// A final said after the stop, still waiting for the session, goes whole to the session and runs.
    @Test func aFinalSaidAfterTheStopStillRuns() async throws {
        let pause = Pause()
        let bench = await LineBench(keepsTheMicrophone: false, hears: false)
        await MainActor.run { bench.live.endsUtterance = { await pause.pause() } }
        await bench.requests.hold(Self.first)
        let now = Date()
        await bench.session.handleTranscript(Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                                        providerID: "teste", origin: .typed))
        await bench.requests.waitUntilAsked(count: 1)

        var events = bench.voice.events.makeAsyncIterator()
        bench.microphone.say(Self.last)
        await pause.waitUntilEntered()
        await bench.session.interrupt(source: .escapeKey, saidAt: Date().addingTimeInterval(-1))
        pause.letGo()
        let event = try #require(await events.next())
        guard case let .transcript(words) = event else { Issue.record("not a transcript"); await bench.end(); return }
        let taken = bench.voice.wasTaken(words)
        if !taken {
            await bench.session.handleVoiceEvent(event)
            await bench.requests.waitUntilAsked(count: 2)
        }
        #expect(!taken, "a final said after the stop goes to the session")
        #expect(await bench.requests.asked == [Self.first, Self.last])
        await bench.end()
    }

    /// A final waiting for the session while the microphone is given up goes whole to the session, as any other.
    @Test func aFinalAbandonedWhileWaitingForTheSessionIsNotTaken() async throws {
        let hold = Hold()
        let bench = await LineBench(keepsTheMicrophone: false, onHostTime: { hold.pass() })
        await bench.requests.hold(Self.first)
        let now = Date()
        await bench.session.handleTranscript(Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                                        providerID: "teste", origin: .typed))
        await bench.requests.waitUntilAsked(count: 1)

        hold.arm()
        let holding = Task {
            await bench.session.handleVoiceEvent(.transcript(Transcript(id: UUID(), text: "abre", isFinal: false, locale: "pt-BR",
                                                                     startedAt: now, updatedAt: now, providerID: "teste")))
        }
        await hold.waitUntilEntered()

        let final = Transcript(id: UUID(), text: Self.last, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "teste")
        let started = AsyncStream.makeStream(of: Void.self)
        let taking = Task { @MainActor in
            started.continuation.yield(())
            return await bench.live.takes(final, soundPlaying: false, saidTo: nil)
        }
        var startedIterator = started.stream.makeAsyncIterator()
        _ = await startedIterator.next()
        // It runs to its `await` and stops there, waiting for the session.
        await MainActor.run {}
        await MainActor.run { bench.live.giveUp() }
        hold.letGo()
        await holding.value
        #expect(await taking.value == false)

        await bench.requests.letGo(Self.first)
        await bench.requests.waitUntilDone(Self.first)
        await bench.session.handleVoiceEvent(.transcript(final))
        await bench.requests.waitUntilDone(Self.last)
        #expect(await bench.requests.done.contains(Self.last))
        await bench.end()
    }

    @Test func aStopByTheHandIsForAllToo() async {
        let bench = await busy()
        await bench.session.interrupt(source: .ui)
        await bench.isQuiet()
        await bench.listens()
        bench.microphone.say(Self.last)
        #expect(await bench.ends(with: Self.last) == [Self.last])
        await bench.end()
    }

    @Test func aStopByTheHandBetweenRequestsEmptiesTheLine() async throws {
        let bench = try Bench(), overlay = Silent(), requests = Requests()
        defer { bench.end() }
        let (assembly, live) = try await makeAssembly(bench, overlay: overlay, router: requests)
        let session = try #require(assembly.currentSession())
        let now = Date()
        await overlay.holdShow()
        await live.opened(runsEarly: true, held: false)
        _ = await live.takes(Transcript(id: UUID(), text: "abre", isFinal: false, locale: "pt-BR", startedAt: now, updatedAt: now,
                                        providerID: "teste"), soundPlaying: false, saidTo: nil)
        await MainActor.run {
            live.live.enqueue([LiveSpeechRequest(kind: .finalTurn(Transcript(id: UUID(), text: Self.second, isFinal: true, locale: "pt-BR",
                                                                             startedAt: now, updatedAt: now, providerID: "teste")),
                                                 detail: Self.second, clause: .other)])
        }
        await overlay.waitUntilShown()
        #expect(await session.state == .idle)
        await assembly.interrupt()
        await overlay.letShowGo()
        await live.live.queueTask?.value
        #expect(await requests.asked.isEmpty)
        await assembly.stop()
    }

    // Between requests the session is at rest: stopping there never lets the next one act.
    @Test func aStopBetweenTwoRequestsNeverStartsTheSecond() async throws {
        let bench = try Bench(), overlay = Silent(), requests = Requests()
        defer { bench.end() }
        let (assembly, live) = try await makeAssembly(bench, overlay: overlay, router: requests)
        let session = try #require(assembly.currentSession())
        let now = Date()
        await overlay.holdShow(of: Self.second)
        await live.opened(runsEarly: true, held: false)
        _ = await live.takes(Transcript(id: UUID(), text: "abre", isFinal: false, locale: "pt-BR", startedAt: now, updatedAt: now,
                                        providerID: "teste"), soundPlaying: false, saidTo: nil)
        await MainActor.run {
            live.live.enqueue([Self.first, Self.second].map {
                LiveSpeechRequest(kind: .finalTurn(Transcript(id: UUID(), text: $0, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                                               providerID: "teste")), detail: $0, clause: .other)
            })
        }
        await requests.waitUntilDone(Self.first)
        await overlay.waitUntilShown()
        #expect(await session.state == .idle)
        let queued = await MainActor.run { live.live.queueTask }
        await assembly.interrupt()
        await overlay.letShowGo()
        await queued?.value
        #expect(await requests.asked == [Self.first])
        #expect(await requests.done == [Self.first])
        await assembly.stop()
    }

    // Said after the stop, a request runs when its turn comes: the stop takes only what was said until it.
    @Test func whatIsSaidAfterTheStopStillRuns() async throws {
        let bench = try Bench(), overlay = Silent(), requests = Requests()
        defer { bench.end() }
        let (assembly, live) = try await makeAssembly(bench, overlay: overlay, router: requests)
        let now = Date()
        await requests.hold(Self.first)
        await live.opened(runsEarly: true, held: false)
        await MainActor.run {
            live.live.enqueue([LiveSpeechRequest(kind: .finalTurn(Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR",
                                                                             startedAt: now, updatedAt: now, providerID: "teste")),
                                                 detail: Self.first, clause: .other)])
        }
        await requests.waitUntilAsked(count: 1)
        let after = now.addingTimeInterval(60)
        await MainActor.run {
            live.live.enqueue([LiveSpeechRequest(kind: .finalTurn(Transcript(id: UUID(), text: Self.second, isFinal: true, locale: "pt-BR",
                                                                             startedAt: after, updatedAt: after, providerID: "teste")),
                                                 detail: Self.second, clause: .other)])
        }
        let queued = await MainActor.run { live.live.queueTask }
        await assembly.interrupt()
        await queued?.value
        #expect(await requests.asked == [Self.first, Self.second])
        #expect(await requests.done == [Self.second])
        await assembly.stop()
    }

    // Stopping reaches the request without waiting for the screen's thread.
    @Test(.timeLimit(.minutes(1))) func stoppingDoesNotWaitForTheScreen() async throws {
        let bench = try Bench(), overlay = Silent(), requests = Requests()
        defer { bench.end() }
        let (assembly, live) = try await makeAssembly(bench, overlay: overlay, router: requests)
        let now = Date()
        await requests.hold(Self.first)
        await live.opened(runsEarly: true, held: false)
        await MainActor.run {
            live.live.enqueue([LiveSpeechRequest(kind: .finalTurn(Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR",
                                                                             startedAt: now, updatedAt: now, providerID: "teste")),
                                                 detail: Self.first, clause: .other)])
        }
        await requests.waitUntilAsked(count: 1)
        let queued = await MainActor.run { live.live.queueTask }
        let stopping = await MainActor.run {
            let stopped = DispatchSemaphore(value: 0)
            let stop = Task.detached { await assembly.interrupt() }
            Task.detached {
                while await requests.stopped.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
                stopped.signal()
            }
            #expect(stopped.wait(timeout: .now() + 3) == .success, "the request was not stopped while the screen was busy")
            return stop
        }
        await stopping.value
        await queued?.value
        #expect(await requests.stopped == [Self.first])
        await assembly.stop()
    }

    // 3. Order is preserved over a question.
    @Test("a request said over a question goes behind the one that waits already, and the answer is still for the question",
          arguments: [("confirmar", 1), ("não", 0)])
    func theOrderOverAQuestion(answer: String, opened: Int) async {
        let bench = await busy(with: Self.asking, [Self.second])
        await bench.requests.letGo(Self.asking)
        await bench.overlay.waitUntilAsking()
        bench.microphone.say(Self.third)
        await bench.inLine(2)
        #expect(await bench.session.hasPendingConfirmation)
        bench.time.pass(.seconds(1))
        bench.microphone.say(answer, at: bench.time.host, measured: .room)
        #expect(await bench.ends(with: Self.third) == [Self.asking, Self.second, Self.third])
        #expect(await bench.requests.asked == [Self.asking, Self.second, Self.third])
        #expect(await bench.steps.opened == opened)
        await bench.end()
    }

    @Test func withNobodyWaitingItTakesThePlaceOfTheQuestion() async {
        let bench = await busy(with: Self.asking, [])
        await bench.requests.letGo(Self.asking)
        await bench.overlay.waitUntilAsking()
        bench.microphone.say(Self.third)
        #expect(await bench.ends(with: Self.third) == [Self.asking, Self.third])
        #expect(await bench.steps.opened == 0)
        await bench.end()
    }

    // 4. What waits does not vanish silently.
    @Test func openingTheMicrophoneAgainKeepsWhatWaits() async {
        let bench = await busy([Self.second])
        await bench.live.opened(runsEarly: true, held: false)
        await bench.requests.letGo(Self.first)
        #expect(await bench.ends(with: Self.second) == [Self.first, Self.second])
        await bench.end()
    }

    @Test(arguments: [false, true])
    func theBarCloses(byItself: Bool) async throws {
        let bench = try Bench(), overlay = Silent(), requests = Requests()
        defer { bench.end() }
        let (assembly, live) = try await makeAssembly(bench, overlay: overlay, router: requests)
        await requests.hold(Self.first)
        let now = Date()
        let queued = [Self.first, Self.second].map {
            LiveSpeechRequest(kind: .finalTurn(Transcript(id: UUID(), text: $0, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                                          providerID: "teste")), detail: $0, clause: .other)
        }
        await MainActor.run { live.live.enqueue(queued) }
        await requests.waitUntilAsked(count: 1)
        if byItself { await assembly.closeUnused(nil) } else { await assembly.closeTheRequest() }
        await requests.letGo(Self.first)
        await live.live.queueTask?.value
        #expect(await requests.done == (byItself ? [Self.first, Self.second] : [Self.first]))
        await assembly.stop()
    }

    // 5. Leaving stops the request and empties the line; a screen that only darkened stops nothing.
    @Test(arguments: [false, true])
    func onlyThePersonLeavingStopsWhatWasAsked(fromSystem: Bool) async throws {
        let bench = try Bench(), overlay = Silent(), requests = Requests()
        defer { bench.end() }
        let (assembly, live) = try await makeAssembly(bench, overlay: overlay, router: requests)
        assembly.recentRequest.conversation.note(.init(said: "quanto é 20 vezes 30", outcome: .answered("600"), thread: .sum(.init(value: 600))), at: .now)
        await requests.hold(Self.first)
        let now = Date()
        let queued = [Self.first, Self.second].map {
            LiveSpeechRequest(kind: .finalTurn(Transcript(id: UUID(), text: $0, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                                          providerID: "teste")), detail: $0, clause: .other)
        }
        await MainActor.run { live.live.enqueue(queued) }
        await requests.waitUntilAsked(count: 1)

        assembly.heard(.screenDarkened)
        #expect(await MainActor.run { assembly.voiceSession.isDark })
        #expect(!assembly.voiceSession.isAway)
        #expect(!assembly.recentRequest.conversation.exchanges().isEmpty)
        #expect(await requests.stopped.isEmpty)
        #expect(await MainActor.run { live.live.hasOneWaiting })

        if fromSystem {
            await MainActor.run { assembly.presenceChanged(false) }
        } else {
            assembly.heard(.personLeft)
        }
        await requests.waitUntilStopped()
        await pollWhile { await live.live.queueTask != nil }
        #expect(await requests.asked == [Self.first])
        #expect(assembly.recentRequest.conversation.exchanges().isEmpty)
        await assembly.stop()
    }

    // 6. "Para de seguir a Ana" undoes only that request.
    @Test func unfollowingLeavesWhatFollows() async {
        let bench = await busy(with: Self.first, ["Segue a Ana Luz.", Self.last])
        await bench.requests.hold("Segue a Ana Luz.")
        await bench.requests.letGo(Self.first)
        await bench.requests.waitUntilAsked(count: 2)
        bench.microphone.say("Para de seguir a Ana Luz.")
        #expect(await bench.ends(with: Self.last) == [Self.first, Self.last])
        #expect(await bench.requests.asked == [Self.first, "Segue a Ana Luz.", Self.last])
        await bench.end()
    }

    // A final dropped by UnwrittenCall after live.takes returned false closes its handover so the next request still runs.
    @Test func aDroppedFinalDoesNotBlockTheNextRequest() async {
        let requests = Requests(), steps = Steps(), microphone = Spoken(), overlay = Silent()
        let voice = CalledVoiceIO(microphone, isRequest: { _, _ in false })
        let (activity, _) = AsyncStream.makeStream(of: UserInputEvent.self)
        let session = SessionCoordinator(
            dependencies: .init(router: requests, gate: AsksToOpen(), executor: steps, observer: Desktop(), voice: voice, overlay: overlay,
                                journal: ActionJournal(), eventBus: EventBus(), userActivity: activity,
                                keepsMicrophoneOnVoiceStop: { true }),
            configuration: .init(confirmationTimeout: .seconds(3600), silentMode: true), system: .linux)
        let live = await WindowsLiveSpeech(over: voice, session: session, pill: overlay, grammar: { (FastPathEngine(), nil, nil) },
                                           isRequest: { _, _ in true }, frontmostApplication: { nil }, tell: { _ in })
        voice.live = live
        let hearing = Task { [events = voice.events] in
            for await event in events {
                guard case let .transcript(words) = event, words.isFinal else {
                    await session.handleVoiceEvent(event)
                    continue
                }
                if voice.wasTaken(words) {
                    // It runs in the queue.
                } else if let question = voice.question(of: words) {
                    await session.handleAnswer(words, to: question)
                } else {
                    await session.handleVoiceEvent(event)
                }
                await voice.live?.handedOver(words.id)
            }
        }
        await session.start(monitorVoice: false)
        let names = WakePhraseDetector(settings: WakeSettings(isEnabled: true, phrases: ["Versailles"], preferredLanguages: ["pt-BR"]))
        let call = UnwrittenCall(names: names, isInTheSound: { true }, requestWithoutTheName: { $0.text == Self.last ? Self.last : nil })
        await voice.press(by: .shortcut, unfinishedCall: call) { await session.beginListening() }
        microphone.say("Vê-se a Ilhes.")
        microphone.say(Self.last)
        await requests.waitUntilDone(Self.last)
        await pollWhile { await live.live.queueTask != nil }
        #expect(await requests.done == [Self.last])
        hearing.cancel()
        await hearing.value
        await session.stop()
    }

    // Cancelling `hear` closes an open handover so a queued request does not wait forever.
    @Test func aCancelledHearClosesTheHandover() async throws {
        let bench = try Bench(), overlay = Silent(), requests = Requests()
        defer { bench.end() }
        let (assembly, live) = try await makeAssembly(bench, overlay: overlay, router: requests)
        let session = try #require(assembly.currentSession())
        let voice = try #require(assembly.voiceOfTheSession)
        let (events, _) = AsyncStream<VoiceEvent>.makeStream()
        let hearing = Task { await assembly.hear(events, of: voice, for: session) }
        let now = Date()
        let dropped = Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "teste")
        let next = Transcript(id: UUID(), text: Self.second, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "teste")
        await live.opened(runsEarly: true, held: false)
        #expect(await live.takes(dropped, soundPlaying: false, saidTo: nil) == false)
        #expect(await live.takes(next, soundPlaying: false, saidTo: nil) == true)
        hearing.cancel()
        await hearing.value
        await requests.waitUntilDone(Self.second)
        await live.live.queueTask?.value
        #expect(await requests.done == [Self.second])
        await assembly.stop()
    }

    // Locking the screen before `whileItCounts` runs its body still closes the handover so a queued request runs.
    @Test func aLockedFinalInHearClosesTheHandover() async throws {
        let bench = try Bench(), overlay = Silent(), requests = Requests()
        defer { bench.end() }
        let (assembly, live) = try await makeAssembly(bench, overlay: overlay, router: requests)
        let session = try #require(assembly.currentSession())
        let voice = CalledVoiceIO(Spoken(), recognizer: HeardSinceTheLock(base: UnavailableSpeechToTextProvider(), presence: { nil }))
        voice.live = live
        let (events, input) = AsyncStream<VoiceEvent>.makeStream()
        let hearing = Task { await assembly.hear(events, of: voice, for: session) }
        let now = Date()
        let dropped = Transcript(id: UUID(), text: Self.first, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "teste")
        let next = Transcript(id: UUID(), text: Self.second, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "teste")
        await live.opened(runsEarly: true, held: false)
        #expect(await live.takes(dropped, soundPlaying: false, saidTo: nil) == false)
        #expect(await live.takes(next, soundPlaying: false, saidTo: nil) == true)
        input.yield(.transcript(dropped))
        await requests.waitUntilDone(Self.second)
        await live.live.queueTask?.value
        #expect(await requests.done == [Self.second])
        input.finish()
        await hearing.value
        await assembly.stop()
    }
}
