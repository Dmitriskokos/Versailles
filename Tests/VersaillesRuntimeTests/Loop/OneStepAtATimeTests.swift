import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

@Suite("OneStepAtATime", .serialized, .timeLimit(.minutes(2)))
struct OneStepAtATimeTests {
    private static let slowStep = LoopTestFixtures.step(.wait(milliseconds: 500))
    private static let fastStep = LoopTestFixtures.step(.click(target: .element(ElementID(rawValue: "e1")), button: .left, count: 1))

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
        let harness = LoopTestHarness(router: Self.makeRouter(), executor: executor)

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
        let harness = LoopTestHarness(router: Self.makeRouter(), executor: executor)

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
        let harness = LoopTestHarness(router: Self.makeRouter(), executor: executor)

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
        let harness = LoopTestHarness(router: Self.makeRouter(), executor: executor)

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
        let harness = LoopTestHarness(router: Self.makeRouter(), executor: executor)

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
}
