import Foundation
import Testing
@testable import VersaillesCore

/// Regressions of the two-orders check against `main`: a partial that ends mid-order must not go to the model,
/// a button clicked by its whole name is one click, and a remark after an order is no second order.
@Suite("Two orders: what must not change")
struct TwoOrdersRegressionTests {
    private struct Apps: FastPathApplicationResolving {
        func resolveApplication(named name: String) -> FastPathApplication? { resolveExactApplication(named: name) }
        func resolveExactApplication(named name: String) -> FastPathApplication? {
            ["safari", "mail", "calculadora", "calculator", "notas"].contains(TextNormalizer.normalize(name))
                ? FastPathApplication(displayName: name, bundleID: "com.example.\(name)") : nil
        }
        func isApplicationRunning(bundleID: String) -> Bool? { true }
    }

    private static let engine = FastPathEngine(appResolver: Apps(), system: .mac)

    private static func read(_ text: String, _ origin: RequestOrigin = .shortcut, on snapshot: AccessibilitySnapshot? = nil) -> FastPathDecision {
        let now = Date(timeIntervalSince1970: 0)
        return engine.evaluate(
            transcript: Transcript(id: UUID(), text: text, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                   providerID: "test", origin: origin, soundWhileSaid: false),
            sessionOpen: true, snapshot: snapshot, lastActionLine: nil)
    }

    private static func button(_ id: String, _ title: String) -> ScreenElement {
        ScreenElement(id: ElementID(rawValue: id), role: .button, rawRole: "AXButton", title: title, label: nil,
                      frame: Rect(x: 10, y: 10, width: 80, height: 30), isEnabled: true, actions: ["AXPress"])
    }

    private static func screen(_ elements: [ScreenElement]) -> AccessibilitySnapshot {
        AccessibilitySnapshot(app: AppRef(bundleID: "com.example.app", name: "App", pid: 1), windowTitle: "Janela",
                              elements: elements, capturedAt: Date(timeIntervalSince1970: 0))
    }

    /// Held with the shortcut, a partial read as two orders goes to the model, and the final would go there again.
    @Test("a partial cut in the middle of an order is no second order yet", arguments: [
        "rola pra baixo e minimiza a", "scroll down and minimize the", "Versailles, rola pra baixo e minimiza a",
    ])
    func partialMidOrder(_ text: String) {
        for origin in [RequestOrigin.shortcut, RequestOrigin.openMicrophone] {
            #expect(Self.read(text, origin).route == .local, "\(text) (\(origin)): \(Self.read(text, origin))")
        }
    }

    /// The live path reads a clause as overheard speech, and the session as asked: what only the session reads as two
    /// orders is not handed over early.
    @Test("a partial the session would give to the model waits for the final", arguments: [
        ("rola pra baixo e resume a página", "rola pra baixo e resume a página de vendas"),
        ("scroll down and summarize the page", "scroll down and summarize the page about sales"),
    ])
    func partialForTheModel(_ partial: String, _ final: String) {
        let now = Date(timeIntervalSince1970: 0)
        func transcript(_ text: String, final: Bool) -> Transcript {
            Transcript(id: UUID(), text: text, isFinal: final, locale: "pt-BR", startedAt: now, updatedAt: now,
                       providerID: "test", origin: .shortcut)
        }
        var live = LiveSpeechCoordinator(fastPath: Self.engine)
        #expect(live.atRest(transcript(partial, final: false)).isEmpty)
        let requests = live.ingest(transcript(final, final: true))
        guard requests.count == 1, case let .finalTurn(whole) = requests[0].kind else {
            Issue.record("\(final): \(requests)")
            return
        }
        #expect(whole.text == final)
    }

    @Test("the finished sentence with two orders still goes to the model", arguments: [
        "rola pra baixo e minimiza a janela", "scroll down and minimize the window", "rola pra baixo e manda um e-mail",
    ])
    func finishedTwoOrders(_ text: String) {
        #expect(Self.read(text).route == .planner, "\(text): \(Self.read(text))")
    }

    /// A button whose whole name is on screen is one click, joint and all: "clica em salvar e voltar" clicks
    /// "Salvar e voltar", and does not become two orders for the model.
    @Test("a button clicked by its whole name is one click", arguments: [
        ("clica em salvar e voltar", "Salvar e voltar"), ("clica em Salvar e voltar", "Salvar e voltar"),
        ("clica no botao salvar e voltar", "Salvar e voltar"), ("click save and go back", "Save and go back"),
        ("click Save and go back", "Save and go back"),
    ])
    func wholeNameButton(_ text: String, _ title: String) {
        let snapshot = Self.screen([Self.button("b1", title), Self.button("b2", "Cancelar")])
        let decision = Self.read(text, on: snapshot)
        #expect(decision.route == .local, "\(text): \(decision)")
        #expect(decision.actions == [.click(target: .element(ElementID(rawValue: "b1")), button: .left, count: 1)], "\(text): \(decision)")
    }

    @Test("an order said outside of the button's name is still a second order", arguments: [
        ("clica em salvar e voltar e manda um e-mail", "Salvar e voltar"), ("manda um e-mail e clica em salvar", "Salvar"),
    ])
    func orderBesideTheName(_ text: String, _ title: String) {
        let snapshot = Self.screen([Self.button("b1", title)])
        #expect(Self.read(text, on: snapshot).route == .planner, "\(text): \(Self.read(text, on: snapshot))")
    }

    @Test("the same words with no such button are not one click", arguments: [
        ("clica em salvar e voltar", ["Salvar", "Voltar"]), ("click save and go back", ["Save", "Go back"]),
    ])
    func noWholeNameButton(_ text: String, _ titles: [String]) {
        let snapshot = Self.screen(titles.enumerated().map { Self.button("b\($0.offset)", $0.element) })
        #expect(Self.read(text, on: snapshot).route != .local, "\(text): \(Self.read(text, on: snapshot))")
    }

    /// A remark after an order is no second order: "deixa eu ler" is said of the person, not asked of the Mac.
    @Test("a remark after an order stays local", arguments: [
        "rola pra baixo, deixa eu ler", "rola pra baixo e deixa eu ler", "rola pra baixo e deixa eu ler o texto",
        "scroll down, let me read", "scroll down and let me read", "rola pra baixo e deixa eu ver o relatorio",
        "rola pra baixo e deixa eu ouvir", "scroll down and let me hear", "rola pra baixo e deixa ver",
    ])
    func remarkAfterOrder(_ text: String) {
        let decision = Self.read(text)
        #expect(decision.route == .local, "\(text): \(decision)")
        #expect(decision.actions == Self.read("rola pra baixo").actions || decision.actions == Self.read("scroll down").actions,
                "\(text): \(decision)")
    }

    @Test("a real second order still goes to the model", arguments: [
        "rola pra baixo e manda um e-mail", "rola pra baixo e resume a pagina", "scroll down and send an email",
        "next tab, summarize the page", "rola pra baixo e traduz isso", "rola pra baixo e me diz que horas sao",
        "rola pra baixo e olha o relatorio", "rola pra baixo e faz login", "scroll down and check email",
    ])
    func realSecondOrder(_ text: String) {
        #expect(Self.read(text).route == .planner, "\(text): \(Self.read(text))")
    }
}
