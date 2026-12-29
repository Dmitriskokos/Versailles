import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime

/// The extra round #982 takes to finish a part left over must not press an unnamed control again.
@Suite("An unnamed control acted on in this request is not acted on again in the extra round")
struct Review982UnnamedControlOnceTests {
    private static let shop = "https://loja.example/"
    private static let notes = AppRef(bundleID: "com.apple.Notes", name: "Notas", pid: 73)

    private static func screen(_ button: String?, id: String = "e3",
                               frame: Rect = Rect(x: 100, y: 200, width: 200, height: 20),
                               title: String = "Loja") -> AccessibilitySnapshot {
        let page = ScreenElement(id: ElementID(rawValue: "e0"), role: .other, rawRole: "AXWebArea", title: nil, label: nil, value: nil,
                                 frame: Rect(x: 0, y: 0, width: 1200, height: 800), actions: [], parent: nil, app: LoopTestFixtures.sampleApp)
        let target = ScreenElement(id: ElementID(rawValue: id), role: .button, rawRole: "AXButton", title: button, label: button, value: nil,
                                   frame: frame, actions: ["AXPress"], parent: ElementID(rawValue: "e0"), depth: 2, app: LoopTestFixtures.sampleApp)
        let bar = ScreenElement(id: ElementID(rawValue: "e9"), role: .textField, rawRole: "AXTextField", title: "Endereço", label: "Endereço", value: nil,
                                frame: Rect(x: 100, y: 20, width: 600, height: 20), actions: [], parent: nil, app: LoopTestFixtures.sampleApp)
        return AccessibilitySnapshot(app: LoopTestFixtures.sampleApp, windowTitle: title, elements: [page, target, bar],
                                     capturedAt: Date(timeIntervalSince1970: 0), focusedElement: bar.id)
    }

    private struct Result {
        var verbs: [String]
        var clicks: Int
        var questions: [String]
        var calls: Int
        var errors: [String]
    }

    /// `firstTarget` is the element the model clicks in round 1, `secondScreen` is the reread screen of round 2.
    private static func run(_ request: String, firstScreen: AccessibilitySnapshot, secondScreen: AccessibilitySnapshot,
                            firstTarget: String = "e3", secondTarget: String = "e7") async -> Result {
        let clickCount = Box(0)
        let gateQuestions = Box<[String]>([])
        let gate = CountingGate(clicks: clickCount, questions: gateQuestions, real: SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore()))
        let front = Box(MacInFront.mail)
        let show: @Sendable (AppRef, Int) -> AccessibilitySnapshot = { app, round in
            if app.pid == Self.notes.pid {
                return AccessibilitySnapshot(app: Self.notes, windowTitle: "Notas", elements: [], capturedAt: Date())
            }
            return round == 0 ? firstScreen : secondScreen
        }
        let look: @Sendable (Int) -> ObservationUpdate = { index in
            let s = show(front.value, index == 0 ? 0 : 1)
            return ObservationUpdate(snapshot: s, elementsInvalidated: true, generation: UInt64(index + 2),
                                     metadata: ObservationMetadata(focusedApp: s.app))
        }
        let observer = FakeObserver(snapshot: look(0).snapshot, reobserveHandler: { _, index in look(index) })
        let executor = FakeStepExecutor(customHandler: { step in
            if LoopDiagnostics.verb(of: step.action) == "click" { clickCount.value += 1 }
            switch step.action {
            case let .openApplication(name):
                var result = ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: true)
                result.openedApplication = MacInFront.apps.first { $0.name == name }
                front.value = result.openedApplication ?? front.value
                return result
            default:
                return ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: true)
            }
        })
        let answers = ["open-url \(Self.shop)\nclick @\(firstTarget)\ndone", "click @\(secondTarget)\ndone", "done", "done"]
        let scripted = ScriptedAnswers(answers), overlay = LoopFakeOverlay(), log = RetestLogLines()
        let activity = AsyncStream<UserInputEvent> { $0.finish() }
        let coordinator = SessionCoordinator(
            dependencies: SessionCoordinator.Dependencies(
                router: InvokedRouter(engine: MacInFront.engine(scripted), agent: .withoutProcessID, isOfOnePress: false, log: { _ in }),
                gate: gate, executor: executor, observer: observer, voice: FakeVoiceIO(), overlay: overlay,
                journal: ActionJournal(), eventBus: EventBus(), userActivity: activity, diagnostics: log.append),
            configuration: SessionCoordinatorConfiguration(interruptedDisplayDuration: .milliseconds(20), reopenListeningOnAsk: false),
            applicationResolver: MacInFront.catalog, system: .mac)
        await coordinator.runTurn(transcript: LoopTestFixtures.asked(request))
        await coordinator.stop()
        let verbs = await executor.executedSteps.map { LoopDiagnostics.verb(of: $0.action) }
        let errors = await overlay.states.filter { $0.0 == .error }.compactMap(\.1)
        return Result(verbs: verbs, clicks: clickCount.value, questions: gateQuestions.value, calls: scripted.calls, errors: errors)
    }

    @Test("Comprar agora and Enviar, unnamed, are pressed once when the reread gives another ID at the same place",
          arguments: ["abre a loja, clica em Comprar agora e abre o Notas", "abre a loja, clica em Enviar e abre o Notas"])
    func unnamedSamePlace(_ request: String) async {
        let s = Self.screen(nil)
        let r = await Self.run(request, firstScreen: s, secondScreen: Self.screen(nil, id: "e7"))
        #expect(r.verbs.filter { $0 == "click" }.count == 1, "\(r.verbs) \(r.errors)")
        #expect(r.questions.isEmpty)
    }

    @Test("An unnamed + is pressed once when the reread gives another ID at the same place")
    func unnamedPlus() async {
        let s = Self.screen(nil)
        let r = await Self.run("abre a loja, clica no + e abre o Notas", firstScreen: s, secondScreen: Self.screen(nil, id: "e7"))
        #expect(r.verbs.filter { $0 == "click" }.count == 1, "\(r.verbs) \(r.errors)")
    }

    @Test("An unnamed control that moved down with the same size and another ID is pressed once")
    func unnamedMovedSameSize() async {
        let first = Self.screen(nil, frame: Rect(x: 100, y: 200, width: 200, height: 20))
        let moved = Self.screen(nil, id: "e7", frame: Rect(x: 100, y: 600, width: 200, height: 20))
        let r = await Self.run("abre a loja, clica em Comprar agora e abre o Notas", firstScreen: first, secondScreen: moved)
        #expect(r.verbs.filter { $0 == "click" }.count == 1, "\(r.verbs) \(r.errors)")
    }


    @Test("A different unnamed control, another ID, another place and another size, can be pressed")
    func differentControl() async {
        let first = Self.screen(nil, frame: Rect(x: 100, y: 200, width: 200, height: 20))
        let other = Self.screen(nil, id: "e7", frame: Rect(x: 500, y: 600, width: 60, height: 40))
        let r = await Self.run("abre a loja, clica em Comprar agora e abre o Notas",
                               firstScreen: first, secondScreen: other, secondTarget: "e7")
        #expect(r.verbs.filter { $0 == "click" }.count == 2, "\(r.verbs) \(r.errors)")
    }
}

private actor CountingGate: StepGate {
    let clicks: Box<Int>
    let questions: Box<[String]>
    let real: SafetyStepGate
    init(clicks: Box<Int>, questions: Box<[String]>, real: SafetyStepGate) {
        self.clicks = clicks; self.questions = questions; self.real = real
    }
    func evaluate(step: ActionStep, context: StepGateContext) async -> StepGateDecision {
        var ctx = context
        ctx.url = URL(string: "https://loja.example/")
        let decision = await real.evaluate(step: step, context: ctx)
        if case let .confirm(request, _, _, _) = decision { questions.value.append(request.onScreen) }
        return decision
    }
}
