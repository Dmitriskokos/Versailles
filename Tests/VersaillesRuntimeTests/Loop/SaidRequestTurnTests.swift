import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// What the recognizer wrote for a request reaches the model as the request it was.
@Suite("A turn reads the request as it was said", .timeLimit(.minutes(5)))
struct SaidRequestTurnTests {
    private func routed(_ text: String, _ origin: RequestOrigin, sound: Bool? = false, claude: Bool = false) async -> String? {
        let router = FakeTurnRouter { _, _ in .planner(stream: makePlannedStream([.control(.done)])) }
        var dependencies = SessionCoordinator.Dependencies(
            router: router, gate: SafetyStepGate(preferencesStore: InMemoryConfirmationPreferencesStore()), executor: FakeStepExecutor(),
            observer: FakeObserver(), voice: FakeVoiceIO(), overlay: LoopFakeOverlay(confirmationBehavior: .hang), journal: ActionJournal(),
            eventBus: EventBus(), stopListener: FakeStopListener())
        dependencies.claudeIsHere = { claude }
        let coordinator = SessionCoordinator(dependencies: dependencies)
        var transcript = LoopTestFixtures.transcript(text)
        transcript.origin = origin
        transcript.soundWhileSaid = sound
        await coordinator.runTurn(transcript: transcript)
        return await router.routedTranscripts.first?.text
    }

    @Test(arguments: [
        ("Resumo que está escrito nesta página.", "Resume o que está escrito nesta página."),
        ("Traduzo o texto da página.", "Traduz o texto da página."), ("Ó, resume a página.", "resume a página."),
        ("Um, summarize this page.", "summarize this page."), ("A nota comprar leite.", "Anota comprar leite."),
        ("A nota da minha lista de compras, comprar leite.", "Anota na minha lista de compras: comprar leite."),
    ])
    func theModelGetsWhatWasAsked(heard: String, asked: String) async {
        for origin in [RequestOrigin.shortcut, .wakePhrase, .openMicrophone] {
            #expect(await routed(heard, origin) == asked, "\(origin)")
        }
    }

    @Test func whatIsTypedOrMayComeFromTheLoudspeakerGoesAsItIs() async {
        let text = "Resumo que está escrito nesta página."
        #expect(await routed(text, .typed) == text)
        #expect(await routed(text, .openMicrophone, sound: true) == text)
        #expect(await routed("Ele manda a mensagem.", .shortcut) == "Ele manda a mensagem.")
    }

    @Test func claudeWrittenAsCloudIsItsNameOnlyWhereClaudeIs() async {
        let heard = "Vai no terminal e abre o cloud."
        #expect(await routed(heard, .wakePhrase, claude: true) == "Vai no terminal e abre o Claude.")
        #expect(await routed(heard, .wakePhrase) == heard)
        #expect(await routed(heard, .typed, claude: true) == heard)
        #expect(await routed(heard, .openMicrophone, sound: true, claude: true) == heard)
    }
}

/// The whole turn: what reaches the keyboard when the recognizer ends the words with a stop.
@Suite("A turn types into a terminal without the recognizer's stop", .timeLimit(.minutes(5)))
struct TerminalStopTurnTests {
    private func turn(_ said: String, in bundle: String) async -> (steps: [Action], asked: Int) {
        let app = AppRef(bundleID: bundle, name: "Front", pid: 3)
        let area = ScreenElement(id: ElementID(rawValue: "t"), role: .textArea, rawRole: "AXTextArea",
                                 frame: Rect(x: 0, y: 40, width: 600, height: 400), isFocused: true, app: app)
        let observer = FakeObserver(snapshot: AccessibilitySnapshot(
            app: app, windowTitle: "w", elements: [area], capturedAt: Date(), truncated: false, focusedElement: area.id))
        let engine = TurnRouterEngine(fastPath: FastPathEngine(system: .mac))
        let gate = SafetyStepGate(preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: [])), system: .mac)
        let harness = LoopTestHarness(
            observer: observer,
            router: FakeTurnRouter(routeHandler: { try await engine.route(transcript: $0, context: $1) },
                                   need: { engine.screenNeed($0, context: $1) }),
            gate: FakeStepGate { await gate.evaluate(step: $0, context: $1) }, executor: FakeStepExecutor(),
            overlay: LoopFakeOverlay(confirmationBehavior: .deny()))
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.asked(said))
        let result = (await harness.executor.executedSteps.map(\.action), await harness.overlay.confirmationRequests.count)
        await harness.coordinator.stop()
        return result
    }

    @Test func theStopGoesOnlyInATerminal() async {
        let inTerminal = await turn("Digita Claude.", in: "com.apple.Terminal")
        #expect(inTerminal.steps == [.typeText(text: "Claude", into: nil)])
        #expect(inTerminal.asked == 0)
        #expect(await turn("Digita Claude.", in: "com.apple.TextEdit").steps == [.typeText(text: "Claude.", into: nil)])
    }

    @Test func soItDoesWithTheEnterAskedForInTheSameRequest() async throws {
        let done = await turn("Digita ls. Aperta enter.", in: "com.apple.Terminal")
        #expect(done.steps == [.typeText(text: "ls", into: nil), .press(try KeyCombo(key: "return", modifiers: []))])
        #expect(done.asked == 0)
    }
}
