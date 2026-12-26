import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime

struct SystemControlsTests {
    private actor Output {
        var requests: [Int] = []
        func set(_ value: Int) -> SettingResult {
            requests.append(value)
            return .changed
        }
    }

    @Test func modelCannotSendASettingAsAKey() async throws {
        let step = ActionStep(id: UUID(), action: try #require(Action(line: "press volume-80")), origin: .planner)
        guard case .block = await SafetyStepGate().evaluate(step: step, input: .init()) else {
            Issue.record("A model could set the volume")
            return
        }
    }

    @Test(arguments: [("coloca o volume em 20 por cento", 20), ("Versailles, volume em 50, por favor", 50)])
    func spokenVolumeGetsThroughTheGateWithoutAProvider(_ said: String, _ percent: Int) async {
        let output = Output()
        let voice = FakeVoiceIO()
        let session = SessionCoordinator(dependencies: .init(
            router: InvokedRouter(engine: TurnRouterEngine(), agent: AgentProcessIdentity(), isOfOnePress: true, log: { _ in }),
            controls: SystemControls(setVolume: { await output.set($0) }),
            gate: SafetyStepGate(), executor: FakeStepExecutor(), observer: FakeObserver(),
            voice: voice, overlay: LoopFakeOverlay(), journal: ActionJournal(), eventBus: EventBus()))
        await session.runTurn(transcript: LoopTestFixtures.asked(said))
        #expect(await output.requests == [percent])
        #expect(await voice.spokenTexts.isEmpty)
        await session.stop()
    }
}
