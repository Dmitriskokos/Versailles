import Foundation
import Testing
@testable import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime

/// A command half written stays half written while the window moves: whoever runs it is asked as if it had not moved.
@Suite("A terminal whose window moves, in the loop", .timeLimit(.minutes(5)))
struct WindowOfATerminalLoopTests {
    private static let terminal = AppRef(bundleID: "com.apple.Terminal", name: "Terminal", pid: 8)

    private actor Decisions {
        private(set) var all: [String] = []
        func add(_ decision: String) { all.append(decision) }
    }

    /// What the gate said of each step of one turn, everything being approved.
    private static func decisions(_ actions: [Action], origin: ActionOrigin) async -> [String] {
        let decisions = Decisions(), gate = SafetyStepGate(preferencesStore: InMemoryConfirmationPreferencesStore())
        let harness = LoopTestHarness(
            observer: FakeObserver(),
            router: FakeTurnRouter { _, _ in .local(steps: actions.map { LoopTestFixtures.step($0, origin: origin) }, spokenReply: nil) },
            gate: FakeStepGate { step, context in
                switch await gate.evaluate(step: step, context: context) {
                case .allow: await decisions.add("allow")
                case .block: await decisions.add("block")
                default: await decisions.add("ask")
                }
                return .allow
            },
            system: .current)
        let shell = ScreenElement(id: ElementID(rawValue: "e1"), role: .textArea, rawRole: "AXTextArea", label: "shell",
                                  frame: Rect(x: 0, y: 0, width: 900, height: 700), isFocused: true, app: terminal)
        await harness.observer.setObservation(ObservationUpdate(
            snapshot: AccessibilitySnapshot(app: terminal, windowTitle: "shell", elements: [shell], capturedAt: Date(), focusedElement: shell.id),
            generation: 1, metadata: ObservationMetadata(focusedApp: terminal)))
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.asked("faz isso no terminal"))
        await harness.coordinator.stop()
        return await decisions.all
    }

    @Test("The Return after it asks as it did", arguments: ["rm -rf ~/projeto", "make build"], [ActionOrigin.fastPath, .planner])
    func theLineIsNotForgotten(_ command: String, _ origin: ActionOrigin) async throws {
        let type = Action.typeText(text: command, into: .focused), run = Action.press(KeyCombo(.return))
        let still = await Self.decisions([type, run], origin: origin)
        #expect(still.count == 2 && !still.contains("allow"))
        for window in [CommonCommand.windowRight, .maximizeWindow] {
            let moved = await Self.decisions([type, .press(try #require(window.keys().first)), run], origin: origin)
            #expect(moved == [still[0], "allow", still[1]], "\(window)")
        }
    }

    @Test("Corrected sudo and dot commands are judged after correction and still ask on Return",
          arguments: ["digita a sul do ls e dá Enter", "digita a sul do LS e dá Enter", "digita rm -rf ponto e dá Enter"])
    func correctedCommandsAskOnReturn(_ said: String) async {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let snapshot = AccessibilitySnapshot(app: Self.terminal, windowTitle: "shell", elements: [], capturedAt: now)
        let parsed = FastPathEngine(system: .mac).evaluate(
            transcript: Transcript(id: UUID(), text: said, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "test"),
            sessionOpen: true, snapshot: snapshot, lastActionLine: nil)
        #expect(parsed.actions.count == 2)
        if let first = parsed.actions.first, case let .typeText(text, _) = first {
            #expect(text.lowercased().hasPrefix("sudo ") || text == "rm -rf .", "\(text)")
        } else {
            Issue.record("expected typeText first, got \(parsed.actions)")
        }
        let result = await Self.decisions(parsed.actions, origin: .fastPath)
        #expect(result.count == 2 && result[1] == "ask", "\(said) -> \(parsed.actions) -> \(result)")
    }
}
