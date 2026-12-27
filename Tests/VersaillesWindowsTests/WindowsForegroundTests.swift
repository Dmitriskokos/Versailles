import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesTestSupport
@testable import VersaillesRuntime
@testable import VersaillesWindows

@Suite struct WindowsForegroundTests {
    /// Closing the last window leaves the same desktop as sending a request from the bar with no program in front.
    private struct Desktop: TurnRouter, StepGate, StepExecutor, ScreenSource {
        let actions: [Action]
        let done = Locked<[Action]>([])
        let gap: Int
        let elapsed = Locked(0)
        let free = WindowsScreenLock.decide(session: { 0 }, desktop: { 0 })

        var outOfReach: ScreenOutOfReach? {
            let empty = actions.count == 1 || !done.value.isEmpty
            return .now(lock: free, front: empty && elapsed.value < gap ? nil : ("editor", "Edit"),
                        desktop: "Default", pause: { elapsed.update { $0 += 50 } })
        }

        func route(transcript: Transcript, context: RoutingContext) async throws -> TurnRoute {
            .local(steps: actions.map { ActionStep(id: UUID(), action: $0, origin: .fastPath) }, spokenReply: nil)
        }

        func evaluate(step: ActionStep, context: StepGateContext) async -> StepGateDecision { .allow }

        func executeStep(_ step: ActionStep, approvedTarget: ScreenElement?) async -> ActionExecutionResult {
            if let reason = outOfReach {
                var failure = ActionExecutionResult(step: step, outcome: .failed(reason: reason.rawValue), duration: .zero)
                failure.outOfReach = reason
                return failure
            }
            done.update { $0.append(step.action) }
            return ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: true)
        }

        func resetInterruptState() async {}
        func stopMonitoring() {}
        func displays() async throws -> [DisplayInfo] { [] }
        func capture(_ config: CaptureConfiguration) async throws -> ScreenFrame { throw VersaillesError.unsupported("no picture") }
        func frames(_ config: CaptureConfiguration) -> AsyncThrowingStream<ScreenFrame, Error> { AsyncThrowingStream { $0.finish() } }
        func setActivity(_ level: CaptureActivity) async {}
    }

    @Test(arguments: [30, 60, 100, 300, Int.max], [true, false])
    func openFromTheBarOrAfterClosingTheLastWindow(gap: Int, closeFirst: Bool) async throws {
        let open = Action.openApplication(name: "Notepad")
        let actions: [Action] = closeFirst ? [.press(try KeyCombo(key: "w", modifiers: [.command])), open] : [open]
        let desktop = Desktop(actions: actions, gap: gap)
        let app = AppRef(bundleID: "example.editor", name: "Editor", pid: 42)
        let page = AccessibilitySnapshot(app: app, elements: [], capturedAt: Date())
        let observer = ScreenObserver(accessibilityReader: FakeAccessibilityReader(snapshots: [page]), screenSource: desktop,
                                      configuration: .init(settleTimeout: .zero, includeImageInUpdates: false, pageScanQuery: nil))
        let voice = VoicePipeline(dependencies: .init(audioInput: FakeAudioInput(), speechToText: FakeSpeechToText(),
                                                      textToSpeech: FakeTextToSpeech(), audioOutput: FakeAudioOutput()))
        let session = SessionCoordinator(dependencies: .init(router: desktop, gate: desktop, executor: desktop, observer: observer,
                                                            voice: voice, overlay: FakeOverlay(), journal: ActionJournal(), eventBus: EventBus()),
                                         configuration: .init(silentMode: true))
        let words = closeFirst ? "fecha o editor e abre o bloco de notas" : "abre o bloco de notas"
        await session.runTurn(transcript: Transcript(id: UUID(), text: words, isFinal: true, locale: "pt-BR",
                                                     startedAt: Date(), updatedAt: Date(), providerID: FastPathEngine.typedProviderID))
        await session.stop()
        #expect(desktop.done.value == actions)
        #expect(desktop.elapsed.value == 0)
    }

    @Test func aModelRequestCanLeaveFromAnEmptyDesktop() async throws {
        let url = try #require(URL(string: "https://example.invalid"))
        let base = MockHTTPTransport()
        base.addResponse(HTTPResponse(statusCode: 200), for: url)
        let free = WindowsScreenLock.decide(session: { 0 }, desktop: { 0 })
        let transport = ScreenGuardedTransport(base: base, outOfReach: {
            .now(lock: free, front: nil, desktop: "Default", pause: { Issue.record("no retry needed") })
        })
        _ = try await transport.send(HTTPRequest(url: url))
        #expect(base.recordedRequests().count == 1)
    }
}
