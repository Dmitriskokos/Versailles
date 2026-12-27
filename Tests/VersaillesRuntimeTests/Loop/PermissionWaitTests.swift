import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

/// A timed run, 27/12/2026: the model answered with the address of the Documents folder, macOS asked whether the app may
/// read it, the step waited for the answer, and 45 s later the pill said the transcription had not answered.
@Suite("Waiting on the system's question", .timeLimit(.minutes(1)))
struct PermissionWaitTests {
    private static let home = FileManager.default.homeDirectoryForCurrentUser

    @Test("Only a file address in Desktop, Documents or Downloads of a Mac is one the system asks about")
    func whichAddresses() {
        let home = URL(fileURLWithPath: "/Users/ana", isDirectory: true)
        func folder(_ address: String) -> String? {
            PermissionWait.folder(of: .openURL(URL(string: address)!), on: .mac, home: home)
        }
        #expect(folder("file:///Users/ana/Documents") != nil)
        #expect(folder("file:///Users/ana/documents/lista.txt") != nil)
        #expect(folder("file:///Users/ana/Desktop/") != nil)
        #expect(folder("file:///Users/ana/Downloads/a.pdf") != nil)
        #expect(folder("file:///Users/ana/work/Documents/lista.txt") == nil)
        #expect(folder("file:///Users/ana/Documents/../work") == nil)
        #expect(folder("file:///Users/ana") == nil)
        #expect(folder("https://example.com/Users/ana/Documents") == nil)
    }

    @Test("The pill says what is waited for, a click answers the system without stopping the request, and it goes on")
    func saidAndGoesOn() async {
        let url = Self.home.appendingPathComponent("Documents", isDirectory: true)
        let open = LoopTestFixtures.step(.openURL(url))
        let (held, release) = AsyncStream.makeStream(of: Void.self)
        let executor = FakeStepExecutor(customHandler: { step in
            for await _ in held {}
            return ActionExecutionResult(step: step, outcome: .success, duration: .zero)
        })
        let router = FakeTurnRouter { _, _ in .planner(stream: makePlannedStream([.action(open), .control(.done)])) }
        let harness = LoopTestHarness(router: router, executor: executor)

        let turn = Task { await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("abre a pasta Documentos")) }
        _ = await waitUntil { await harness.executor.executedSteps.count == 1 }
        let notice = PermissionWait.notice(folder: appText("Documentos", "Documents"))
        // Within the patience only: the wait may not be asleep yet, and the turn's own limit is not to pass in its place.
        #expect(await harness.time.advanceUntil(within: PermissionWait.patience) {
            await harness.overlay.states.contains { $0.0 == .acting && $0.1 == notice }
        })

        await harness.coordinator.handleUserInputEvent(.mouseClicked)
        #expect(await harness.coordinator.state == .acting)
        release.finish()
        await turn.value
        _ = await waitUntil { await harness.coordinator.state == .idle }

        #expect(await harness.overlay.states.filter { $0.0 == .error || $0.0 == .interrupted }.isEmpty)
        await harness.coordinator.stop()
    }

    @Test("The click on the system's question does not cancel the step; on any other step it still does",
          arguments: [("Documents", ActionOutcome.success), ("work", .cancelled)])
    func clickDuringTheStep(folder: String, outcome: ActionOutcome) async {
        let apps = FakeApplicationController()
        let input = FakeInputDriver()
        let (held, release) = AsyncStream.makeStream(of: Void.self)
        apps.holdOpening { for await _ in held {} }
        let executor = ActionExecutor(
            input: input, applications: apps, accessibility: FakeAccessibilityReader(), eventBus: EventBus(),
            configuration: ActionExecutorConfiguration(), clock: RecordingClock(),
            style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) }, system: .mac)
        let url = Self.home.appendingPathComponent(folder, isDirectory: true)

        let step = Task {
            await executor.executeStep(ActionStep(id: UUID(), action: .openURL(url), origin: .planner),
                                       approvedTarget: nil, approvedDropTarget: nil, approvedApplication: nil)
        }
        _ = await waitUntil { apps.recordedOpenedURLs().count == 1 }
        input.simulateUserActivity(.mouseClicked)
        _ = await waitUntil { await executor.interruptionSnapshot().handledInputEventCount == 1 }
        release.finish()

        #expect(await step.value.outcome == outcome)
    }
}
