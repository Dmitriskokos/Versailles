import Foundation
import Testing
import VersaillesCore
import VersaillesProviders
@testable import VersaillesRuntime
import VersaillesTestSupport

/// "Cola aqui" and "click the Delete button" wait for no model, and the gate asks about them what it asked when they did.
@Suite("Orders the screen settles for whoever called")
struct CalledOnScreenTests {
    private static let app = AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit", pid: 31)

    private static func element(_ id: String, _ role: ElementRole, _ title: String?, isEnabled: Bool = true, isFocused: Bool = false) -> ScreenElement {
        ScreenElement(id: ElementID(rawValue: id), role: role, rawRole: "AX", title: title, frame: Rect(x: 10, y: 10, width: 90, height: 24), isEnabled: isEnabled,
                      isFocused: isFocused, actions: ["AXPress"], app: app)
    }

    private static func screen(_ elements: [ScreenElement] = []) -> AccessibilitySnapshot {
        let field = element("field", .textArea, nil, isFocused: true)
        return AccessibilitySnapshot(app: app, windowTitle: "Rascunho", elements: [field] + elements, capturedAt: Date(timeIntervalSince1970: 0), focusedElement: field.id)
    }

    private static func said(_ text: String) -> Transcript {
        var transcript = RoutingFixtures.transcript(text)
        transcript.origin = .shortcut
        return transcript
    }

    private func step(_ text: String, on screen: AccessibilitySnapshot) -> ActionStep? {
        let steps = DecisionBatchBuilder().localSteps(transcript: Self.said(text), snapshot: screen, snapshotGeneration: nil)
        return steps?.count == 1 ? steps?[0] : nil
    }

    // MARK: - The button

    @Test("Only the button of that name, and only when it can be pressed", arguments: ["click the Next button", "click the button Next"])
    func theButton(_ text: String) {
        let link = Self.element("link", .link, "Next"), button = Self.element("button", .button, "Next"), greyed = Self.element("button", .button, "Next", isEnabled: false)
        let click = Action.click(target: .element(ElementID(rawValue: "button")), button: .left, count: 1)
        #expect(step(text, on: Self.screen([link, button]))?.action == click)
        #expect(step(text, on: Self.screen([link])) == nil, "a link is no button")
        #expect(step(text, on: Self.screen([link, greyed])) == nil, "the one meant is greyed")
        #expect(step(text, on: Self.screen([button, Self.element("other", .button, "Next")])) == nil, "two of them")
        #expect(step(text, on: Self.screen([Self.element("save", .button, "Save")])) == nil)
    }

    @Test func whatIsCalledAllOfThatComesFirst() async throws {
        let named = Self.element("named", .link, "Emergency button"), short = Self.element("short", .button, "Emergency")
        let engine = TurnRouterEngine(decisionProvider: FakeDecisionProvider(), generator: nil)
        let routed = try await engine.route(transcript: Self.said("click the emergency button"), snapshot: Self.screen([named, short]), screenImage: nil,
                                            context: RouterSessionContext(sessionOpen: true), speculated: nil)
        guard case let .steps(steps, _, _) = routed else { Issue.record("not local"); return }
        #expect(steps.map(\.action) == [.click(target: .element(named.id), button: .left, count: 1)])
    }

    // MARK: - No model

    @Test(arguments: [("copia isso", "press cmd+c"), ("now cut this", "press cmd+x"), ("cola aqui", "press cmd+v"), ("click the Send button", "click @send")])
    func noModelIsAsked(_ text: String, _ line: String) async throws {
        let decider = FakeDecisionProvider(), generator = FakeGeneratorProvider(events: [.textDelta("done\n"), .finished(GenerationUsage(model: "fake", total: .zero))])
        let routed = try await TurnRouterEngine(decisionProvider: decider, generator: generator).route(
            transcript: Self.said(text), snapshot: Self.screen([Self.element("send", .button, "Send")]), screenImage: nil, context: RouterSessionContext(sessionOpen: true),
            speculated: nil)
        guard case let .steps(steps, _, route) = routed else { Issue.record("not local"); return }
        #expect(route == .local && steps.compactMap { try? $0.action.line } == [line] && steps.allSatisfy { $0.origin == .planner })
        let asked = await (decider.recordedRequests().count, generator.recordedRequests().count)
        #expect(asked == (0, 0))
    }

    // MARK: - The gate

    private func isAsked(_ step: ActionStep, of text: String, on screen: AccessibilitySnapshot, clipboard: ClipboardAssessment?, asksBefore: Set<ConfirmationCategory>) async -> Bool {
        var context = StepGateContext(snapshot: screen, focusedApp: Self.app)
        context.clipboard = clipboard
        context.userRequestText = text
        let store = InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: asksBefore))
        guard case .confirm = await SafetyStepGate.forTests(preferencesStore: store).evaluate(step: step, context: context) else { return false }
        return true
    }

    @Test func aPasteOfWhatCouldNotBeReadStillAsks() async throws {
        let screen = Self.screen(), paste = try #require(step("cola aqui", on: screen))
        #expect(await isAsked(paste, of: "cola aqui", on: screen, clipboard: nil, asksBefore: []))
        #expect(await !isAsked(paste, of: "cola aqui", on: screen, clipboard: ClipboardAssessment(isEmpty: false, textLength: 12), asksBefore: []))
        #expect(await isAsked(paste, of: "cola aqui", on: screen, clipboard: ClipboardAssessment(isEmpty: false, textLength: 12), asksBefore: [.copyAndPaste]))
    }

    @Test func aDeletionStillAsksWhereThePersonWantsIt() async throws {
        let screen = Self.screen([Self.element("delete", .button, "Delete")]), text = "click the Delete button", click = try #require(step(text, on: screen))
        #expect(await isAsked(click, of: text, on: screen, clipboard: nil, asksBefore: [.deleteRecoverably, .deletePermanently]))
    }
}
