import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

@Suite("OneStepAtATime", .serialized, .timeLimit(.minutes(2)))
struct OneStepAtATimeTests {
    private static let slowStep = LoopTestFixtures.step(.click(target: .element(ElementID(rawValue: "e1")), button: .left, count: 1))
    private static let fastStep = LoopTestFixtures.step(.click(target: .element(ElementID(rawValue: "e1")), button: .left, count: 1))
    /// Keeps the interrupted-reset timer above the 1 s step-wait limit so `nextWake <= .seconds(1)` only matches the step wait.
    private static let testConfiguration = SessionCoordinatorConfiguration(interruptedDisplayDuration: .seconds(10))

    private static func makeRouter() -> FakeTurnRouter {
        FakeTurnRouter { transcript, _ in
            if transcript.text.contains("lento") {
                return .local(steps: [slowStep])
            }
            return .local(steps: [fastStep])
        }
    }

    /// Holds `slowStep` inside `executeStep` until `release` is opened, ignoring cancellation.
    private static func makeLatchingExecutor(entered: Box<Bool>, release: LoopLatch) -> FakeStepExecutor {
        FakeStepExecutor(customHandler: { step in
            if step.id == slowStep.id {
                entered.value = true
                await release.enterAndWait()
            }
            return ActionExecutionResult(
                step: step,
                outcome: Task.isCancelled ? .cancelled : .success,
                duration: .zero,
                effectApplied: !Task.isCancelled
            )
        })
    }

    @Test("New turn waits for cancelled step to finish before running its first step")
    func newStepWaitsForCancelledStepToFinish() async {
        let entered = Box(false)
        let release = LoopLatch()
        let executor = Self.makeLatchingExecutor(entered: entered, release: release)
        let harness = LoopTestHarness(router: Self.makeRouter(), executor: executor, configuration: Self.testConfiguration)

        await harness.coordinator.handleTranscript(LoopTestFixtures.transcript("turno lento"))
        #expect(await waitUntil { entered.value })

        let bargeIn = Task {
            await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("clica rápido"))
        }

        // Wait until the new turn parks on the 1 s step-wait deadline (or wrongly starts the second step).
        let settled = await waitUntil {
            if await executor.executedSteps.count >= 2 { return true }
            return harness.time.nextWake.map { $0 <= .seconds(1) } ?? false
        }
        #expect(settled)
        #expect(await executor.executedSteps.map(\.id) == [Self.slowStep.id])
        #expect(await executor.maxConcurrentExecutions == 1)

        await release.open()
        await bargeIn.value

        #expect(await executor.maxConcurrentExecutions == 1)
        #expect(await executor.executedSteps.map(\.id) == [Self.slowStep.id, Self.fastStep.id])
        #expect(await harness.coordinator.state == .idle)

        await harness.coordinator.stop()
    }

    @Test("Stop updates state and silences voice before a cancelled step finishes")
    func stopChangesStateBeforeCancelledStepFinishes() async {
        let entered = Box(false)
        let release = LoopLatch()
        let executor = Self.makeLatchingExecutor(entered: entered, release: release)
        let harness = LoopTestHarness(router: Self.makeRouter(), executor: executor, configuration: Self.testConfiguration)

        await harness.coordinator.handleTranscript(LoopTestFixtures.transcript("turno lento"))
        #expect(await waitUntil { entered.value })

        await harness.coordinator.handleTranscript(LoopTestFixtures.transcript("pare"))

        #expect(await harness.coordinator.state == .interrupted)
        #expect(await waitUntil { await harness.voice.stopSpeakingCount >= 1 })
        #expect(await executor.executedSteps.count == 1)

        await release.open()
        await harness.coordinator.stop()
    }

    @Test("A step that never finishes stops waiting at the limit and never overlaps")
    func stepThatNeverFinishesDoesNotBlockOrOverlap() async {
        let entered = Box(false)
        let release = LoopLatch()
        let executor = Self.makeLatchingExecutor(entered: entered, release: release)
        let harness = LoopTestHarness(router: Self.makeRouter(), executor: executor, configuration: Self.testConfiguration)

        await harness.coordinator.handleTranscript(LoopTestFixtures.transcript("turno lento"))
        #expect(await waitUntil { entered.value })

        let bargeIn = Task {
            await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("clica rápido"))
        }

        let settled = await waitUntil {
            if await executor.executedSteps.count >= 2 { return true }
            return harness.time.nextWake.map { $0 <= .seconds(1) } ?? false
        }
        #expect(settled)
        let waitDeadline = harness.time.nextWake
        #expect(waitDeadline != nil && waitDeadline! <= .seconds(1))
        #expect(await executor.executedSteps.map(\.id) == [Self.slowStep.id])

        harness.time.advance(by: .seconds(1))
        await bargeIn.value

        #expect(await executor.maxConcurrentExecutions == 1)
        #expect(await executor.executedSteps.map(\.id) == [Self.slowStep.id])
        #expect(await harness.overlay.states.contains { $0.0 == .error && $0.1 != nil })
        #expect(await harness.coordinator.state == .idle)

        await release.open()
        #expect(await waitUntil { await !harness.coordinator.isCurrentlyExecutingStep })
        await harness.coordinator.stop()
    }

    @Test("With no step in flight the next step runs immediately without sleeping on timeSource")
    func noStepInFlightDoesNotWait() async {
        let entered = Box(false)
        let release = LoopLatch()
        let executor = FakeStepExecutor(customHandler: { step in
            entered.value = true
            await release.enterAndWait()
            return ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: true)
        })
        let harness = LoopTestHarness(router: Self.makeRouter(), executor: executor, configuration: Self.testConfiguration)

        let turn = Task {
            await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("clica rápido"))
        }
        #expect(await waitUntil { entered.value })
        #expect(await executor.executedSteps.map(\.id) == [Self.fastStep.id])
        if let nextWake = harness.time.nextWake {
            #expect(nextWake > .seconds(1))
        }

        await release.open()
        await turn.value

        #expect(harness.time.elapsed == .zero)
        #expect(await executor.maxConcurrentExecutions == 1)
        #expect(await harness.coordinator.state == .idle)

        await harness.coordinator.stop()
    }

    @Test("A new request after stop still waits for the stopped step before running")
    func requestAfterStopWaitsForStoppedStep() async {
        let entered = Box(false)
        let release = LoopLatch()
        let executor = Self.makeLatchingExecutor(entered: entered, release: release)
        let harness = LoopTestHarness(router: Self.makeRouter(), executor: executor, configuration: Self.testConfiguration)

        await harness.coordinator.handleTranscript(LoopTestFixtures.transcript("turno lento"))
        #expect(await waitUntil { entered.value })
        await harness.coordinator.handleTranscript(LoopTestFixtures.transcript("pare"))
        #expect(await harness.coordinator.state == .interrupted)

        let next = Task {
            await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("clica rápido"))
        }
        let settled = await waitUntil {
            if await executor.executedSteps.count >= 2 { return true }
            return harness.time.nextWake.map { $0 <= .seconds(1) } ?? false
        }
        #expect(settled)
        #expect(await executor.executedSteps.map(\.id) == [Self.slowStep.id])

        await release.open()
        await next.value

        #expect(await executor.maxConcurrentExecutions == 1)
        #expect(await executor.executedSteps.map(\.id) == [Self.slowStep.id, Self.fastStep.id])

        await harness.coordinator.stop()
    }

    @Test("Cancelled steps that only ask the system or wait do not block the next turn", arguments: [
        Action.openApplication(name: "Blender"),
        Action.openURL(URL(fileURLWithPath: "/tmp/file.txt")),
        Action.wait(milliseconds: 500),
    ])
    func nonInputStepDoesNotBlockNextTurn(action: Action) async {
        let oldStep = LoopTestFixtures.step(action)
        let entered = Box(false)
        let release = LoopLatch()
        let router = FakeTurnRouter { transcript, _ in
            if transcript.text.contains("lento") {
                return .local(steps: [oldStep])
            }
            return .local(steps: [Self.fastStep])
        }
        let executor = FakeStepExecutor(customHandler: { step in
            if step.id == oldStep.id {
                entered.value = true
                await release.enterAndWait()
            }
            return ActionExecutionResult(
                step: step,
                outcome: Task.isCancelled ? .cancelled : .success,
                duration: .zero,
                effectApplied: !Task.isCancelled
            )
        })
        let harness = LoopTestHarness(router: router, executor: executor, configuration: Self.testConfiguration)

        await harness.coordinator.handleTranscript(LoopTestFixtures.transcript("turno lento"))
        #expect(await waitUntil { entered.value })

        await harness.coordinator.handleTranscript(LoopTestFixtures.transcript("pare"))
        #expect(await harness.coordinator.state == .interrupted)

        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("clica rápido"))

        #expect(await executor.executedSteps.map(\.id) == [oldStep.id, Self.fastStep.id])
        #expect(harness.time.elapsed == .zero)
        if let nextWake = harness.time.nextWake {
            #expect(nextWake > .seconds(1))
        }
        #expect(await harness.coordinator.state == .idle)

        await release.open()
        #expect(await waitUntil { await !harness.coordinator.isCurrentlyExecutingStep })
        #expect(await executor.executedSteps.map(\.id) == [oldStep.id, Self.fastStep.id])

        await harness.coordinator.stop()
    }

    @Test("WaysBack undo waits for a cancelled input step before pressing keys")
    func waysBackUndoWaitsForCancelledStep() async throws {
        let switchTab = try #require(TabCommands.actions(offset: 1).first)
        let undoTab = try #require(TabCommands.actions(offset: -1).first)
        let tabStep = LoopTestFixtures.step(switchTab)
        let slowPress = LoopTestFixtures.step(.click(target: .point(Point(x: 10, y: 10)), button: .left, count: 1))
        let entered = Box(false)
        let undoReachedGate = Box(false)
        let release = LoopLatch()
        let router = FakeTurnRouter { transcript, _ in
            if transcript.text.contains("aba") {
                return .local(steps: [tabStep])
            }
            return .local(steps: [slowPress])
        }
        let gate = FakeStepGate { step, _ in
            if step.action == undoTab { undoReachedGate.value = true }
            return .allow
        }
        let executor = FakeStepExecutor(customHandler: { step in
            if step.id == slowPress.id {
                entered.value = true
                await release.enterAndWait()
            }
            return ActionExecutionResult(
                step: step,
                outcome: Task.isCancelled ? .cancelled : .success,
                duration: .zero,
                effectApplied: !Task.isCancelled
            )
        })
        let tab1 = Self.tabSnapshot(title: "Primeira", selectedIndex: 0)
        let tab2 = Self.tabSnapshot(title: "Segunda", selectedIndex: 1)
        let observer = FakeObserver(snapshot: tab1)
        await observer.answerGlance(ObservationUpdate(snapshot: tab2))
        let harness = LoopTestHarness(observer: observer, router: router, gate: gate, executor: executor, configuration: Self.testConfiguration)

        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("próxima aba"))
        let firstTurn = await harness.coordinator.lastTurnDid
        await firstTurn.settled()
        await observer.setSnapshot(tab2)

        await harness.coordinator.handleTranscript(LoopTestFixtures.transcript("turno lento"))
        #expect(await waitUntil { entered.value })
        await harness.coordinator.handleTranscript(LoopTestFixtures.transcript("pare"))
        #expect(await harness.coordinator.state == .interrupted)

        let undoTask = Task { await firstTurn.takeBack() }
        let settled = await waitUntil {
            if await executor.executedSteps.count >= 3 { return true }
            return undoReachedGate.value && (harness.time.nextWake.map { $0 <= .seconds(1) } ?? false)
        }
        #expect(settled)
        #expect(await executor.executedSteps.count == 2)
        #expect(await executor.maxConcurrentExecutions == 1)

        await release.open()
        #expect(await undoTask.value)
        #expect(await executor.maxConcurrentExecutions == 1)
        #expect(await executor.executedSteps.count == 3)

        await harness.coordinator.stop()
    }

    @Test("Presence check runs after waiting so a lock during the wait stops the new step")
    func presenceCheckRunsAfterWaitingForPreviousStep() async {
        let entered = Box(false)
        let release = LoopLatch()
        let isPresent = Box(true)
        let checkCount = Box(0)
        let executor = Self.makeLatchingExecutor(entered: entered, release: release)
        let (activityStream, _) = AsyncStream.makeStream(of: UserInputEvent.self, bufferingPolicy: .bufferingNewest(64))
        let time = ManualTimeSource()
        let coordinator = SessionCoordinator(
            dependencies: SessionCoordinator.Dependencies(
                router: Self.makeRouter(),
                gate: FakeStepGate(),
                executor: executor,
                observer: FakeObserver(),
                voice: FakeVoiceIO(),
                overlay: LoopFakeOverlay(),
                journal: ActionJournal(),
                eventBus: EventBus(),
                userActivity: activityStream,
                hostTime: { time.host },
                confirmPresent: {
                    checkCount.value += 1
                    return isPresent.value
                }
            ),
            configuration: Self.testConfiguration,
            system: .mac,
            timeSource: time.source
        )

        await coordinator.handleTranscript(LoopTestFixtures.transcript("turno lento"))
        #expect(await waitUntil { entered.value })
        let checksBeforeBargeIn = checkCount.value

        let bargeIn = Task {
            await coordinator.runTurn(transcript: LoopTestFixtures.transcript("clica rápido"))
        }
        let parked = await waitUntil {
            if await executor.executedSteps.count >= 2 { return true }
            return time.nextWake.map { $0 <= .seconds(1) } ?? false
        }
        #expect(parked)
        let checksWhileParked = checkCount.value

        // Screen locks while the new turn waits for the cancelled step.
        isPresent.value = false
        await release.open()
        await bargeIn.value

        #expect(checksWhileParked >= checksBeforeBargeIn)
        #expect(checkCount.value == checksWhileParked + 1)
        #expect(await executor.executedSteps.map(\.id) == [Self.slowStep.id])
        #expect(await executor.maxConcurrentExecutions == 1)

        await coordinator.stop()
    }

    @Test("A cancelled openApplication does not poll frontmost windows after the system returns")
    func cancelledOpenDoesNotAwaitWindowAfterReturning() async {
        let entered = Box(false)
        let release = LoopLatch()
        let apps = LatchingApplicationController(entered: entered, release: release)
        let accessibility = CountingAccessibilityReader()
        let executor = ActionExecutor(
            input: FakeInputDriver(),
            applications: apps,
            accessibility: accessibility,
            eventBus: EventBus(),
            clock: RecordingClock(),
            style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) }
        )

        let task = Task {
            await executor.executeStep(LoopTestFixtures.step(.openApplication(name: "Blender")))
        }
        #expect(await waitUntil { entered.value })
        task.cancel()
        await release.open()

        let result = await task.value
        #expect(result.outcome == .cancelled)
        #expect(accessibility.frontmostCalls == 0)
    }

    private static func tabSnapshot(title: String, selectedIndex: Int) -> AccessibilitySnapshot {
        let app = AppRef(bundleID: "com.example.browser", name: "Browser", pid: 77)
        let tabs = ["Aba Um", "Aba Dois"].enumerated().map { index, label in
            ScreenElement(
                id: ElementID(rawValue: "tab-\(index)"),
                role: .tab,
                rawRole: "AXRadioButton",
                subrole: "AXTabButton",
                title: label,
                label: label,
                frame: Rect(origin: Point(x: Double(index * 100), y: 0), size: Size(width: 100, height: 28)),
                isEnabled: true,
                isFocused: false,
                isSelected: index == selectedIndex,
                actions: ["AXPress"],
                depth: 1,
                app: app
            )
        }
        var snapshot = AccessibilitySnapshot(app: app, windowTitle: title, elements: tabs, capturedAt: Date())
        snapshot.windowIdentity = 1234
        return snapshot
    }
}

private final class LatchingApplicationController: ApplicationController, @unchecked Sendable {
    let entered: Box<Bool>
    let release: LoopLatch

    init(entered: Box<Bool>, release: LoopLatch) {
        self.entered = entered
        self.release = release
    }

    func runningApplications() async throws -> [AppRef] { [] }
    func open(application: String) async throws -> AppRef {
        entered.value = true
        await release.enterAndWait()
        return AppRef(bundleID: "org.blenderfoundation.blender", name: application, pid: 999)
    }
    func open(url: URL) async throws {}
    func activate(_ app: AppRef) async throws {}
}

private final class CountingAccessibilityReader: AccessibilityReader, @unchecked Sendable {
    private let lock = NSLock()
    private var _frontmostCalls = 0
    var frontmostCalls: Int { lock.withLock { _frontmostCalls } }

    func frontmostApplication() async throws -> AppRef? {
        lock.withLock { _frontmostCalls += 1 }
        return nil
    }
    func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot {
        AccessibilitySnapshot(app: query.app ?? LoopTestFixtures.sampleApp, windowTitle: nil, elements: [], capturedAt: Date())
    }
    func element(at point: Point) async throws -> ScreenElement? { nil }
    func pin(_ approved: ScreenElement) async throws -> ScreenElement { approved }
    func perform(_ actionName: String, on element: ElementID) async throws {}
    func setValue(_ value: String, on element: ElementID) async throws {}
    func focus(_ element: ElementID) async throws {}
    func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { AsyncStream { $0.finish() } }
}
