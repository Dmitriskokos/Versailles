import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// Hands that stay in the first step until they are let go.
private actor SlowHands: StepExecutor {
    private(set) var actions: [Action] = []
    private let (began, begin) = AsyncStream<Void>.makeStream(), (ended, end) = AsyncStream<Void>.makeStream()
    func executeStep(_ step: ActionStep, approvedTarget: ScreenElement?) async -> ActionExecutionResult {
        actions.append(step.action)
        begin.yield()
        for await _ in ended { break }
        return ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: true)
    }
    func resetInterruptState() async {}
    nonisolated func stopMonitoring() {}
    nonisolated func isWorking() async { for await _ in began { break } }
    nonisolated func letGo() { end.finish() }
}

@Suite struct LockedScreenTests {
    @Test(.timeLimit(.minutes(1))) func aRequestUnderWayEndsAndDoesNotGoOnWhenThePersonIsBack() async throws {
        let bench = try Bench(), hands = SlowHands()
        defer { bench.end() }
        let assembly = WindowsSessionAssembly(overlay: FakeOverlay(), secrets: bench.secrets, transport: MockHTTPTransport(), configurationStore: bench.store)
        assembly.voiceModels = bench.voice
        assembly.test = .init(observer: EditorInFront(), executor: hands)
        await assembly.setSilentMode(true)
        await assembly.start()
        assembly.catalog.replaceApps(["Calculadora", "Relógio"].map { InstalledApp(displayName: $0, bundleID: "org.example.\($0)", path: "/usr/bin/true") })
        let events = await assembly.eventBus.subscribe()
        let request = Task { await assembly.submitText("abra a calculadora e abra o relógio") }
        await hands.isWorking()
        let locked = Task { await assembly.personLeft() }
        for await event in events {
            if case let .interrupted(source) = event { #expect(source == .safety); break }
            if case .stateChanged(.idle) = event { Issue.record("it ended by itself"); break }
        }
        hands.letGo()
        await locked.value
        await assembly.personReturned()
        await request.value
        #expect(await hands.actions.count == 1, "the second program is not opened")
        await assembly.stop()
    }
}
