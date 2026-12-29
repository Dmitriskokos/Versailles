import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// A button that sends and pays is asked by "Comprar ou pagar", also with "Enviar ou publicar" off, and whatever lets a sending go.
@Suite("A button that sends and pays")
struct SendAndPayTests {
    typealias Node = StepScreen.Node

    /// The line that sends: as it comes, and off.
    private static let lines = [ConfirmationPreferences.default, ConfirmationPreferences(asksBefore: [.payOrBuy], asksWithoutShortcut: false)]

    private static func runs(
        _ said: String, _ action: Action = .on("go"), on screen: StepScreen, _ preferences: ConfirmationPreferences, origin: ActionOrigin = .planner, by speaker: RequestSpeaker = .person
    ) async -> Bool {
        let gate = SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore(preferences), readAround: { _ in screen.snapshot.renumbered() }, longestSecondLook: .seconds(60), system: .mac)
        let context = StepGateContext(
            snapshot: screen.snapshot, focusedApp: screen.app, screenTextInPrompt: origin == .planner, url: screen.isPage ? URL(string: "https://site.example/contato") : nil, sensitiveFlows: screen.flows,
            userRequestText: said, turnID: UUID(), speaker: speaker, isWebPage: screen.isPage)
        return await gate.evaluate(step: ActionStep(id: UUID(), action: action, origin: origin), context: context) == .allow
    }

    private static let names = [
        "Enviar e pagar", "Enviar & pagar", "Pagar e enviar", "Pague e envie", "Pagar para responder", "Pagar para enviar", "Publicar e pagar", "Enviar formulário e pagar", "Comprar e enviar", "Compartilhar e pagar",
        "Pay to reply", "Pay and send", "Send and pay", "Send & pay", "Submit and pay", "Pay & submit", "Buy and send", "Post and pay", "Pay to post", "Share and pay", "Pay $5 to reply",
        "Enviar por R$ 5", "Responder por R$ 5,00", "Reply for $5", "Enviar R$ 5", "Enviar com pagamento", "Send with payment", "Enviar gorjeta", "Send tip", "Finalizar e pagar", "Inscrever-se e pagar", "Cadastrar e pagar", "Sign up and pay",
    ]
    private static let orders = ["envia o formulário", "faz a inscrição", "submit the form", "compartilha esse arquivo com a Ana", "manda oi pra Ana", "responde a Ana", "envia", "publica", "send it", "reply to Ana", "aperta enter"]

    private static func go(_ name: String, focused: Bool = false) -> Node { StepScreen.button("go", name, at: 0, 200).with { $0.isFocused = focused } }
    private static func form(_ button: Node, writing: Bool = false) -> StepScreen {
        StepScreen.page([StepScreen.line("name", "Nome", "Bia").with { $0.isFocused = writing }, StepScreen.line("mail", "E-mail", "bia@example.com"), StepScreen.box("text", "Mensagem", "Oi"), button])
    }
    private static func reply(_ button: Node, writing: Bool = false) -> StepScreen {
        StepScreen.page([StepScreen.text("t", "Ana"), StepScreen.line("text", "Responder a Ana", "Oi", at: 0, 160).with { $0.isFocused = writing }, button])
    }
    private static func dialog(_ button: Node) -> StepScreen {
        StepScreen.page([StepScreen.group("sheet", subrole: "AXApplicationDialog", [StepScreen.line("who", "Adicionar pessoas", "Ana"), StepScreen.button("no", "Cancelar"), button])])
    }

    @Test("it asks, by a click or by a key, whoever sends it and whatever the line of sending says", arguments: names) func asks(_ name: String) async throws {
        let enter = Action.press(try KeyCombo(key: "return")), space = Action.press(try KeyCombo(key: "space")), text = Action.typeText(text: "oi\n", into: .element(ElementID(rawValue: "text")))
        let places: [(String, Action, StepScreen)] = [
            ("a form", .on("go"), Self.form(Self.go(name))), ("a reply", .on("go"), Self.reply(Self.go(name))), ("a dialog", .on("go"), Self.dialog(Self.go(name))),
            ("a conversation", .on("go"), Self.reply(Self.go(name)).with { ($0.app, $0.isPage) = (StepScreen.messages, false) }),
            ("Return on it", enter, Self.form(Self.go(name, focused: true))), ("Space on it", space, Self.reply(Self.go(name, focused: true))),
            ("Return in a field far from it", enter, Self.form(Self.go(name), writing: true)), ("Return in the field beside it", enter, Self.reply(Self.go(name), writing: true)), ("a text with a Return", text, Self.reply(Self.go(name), writing: true)),
        ]
        for line in Self.lines { for said in Self.orders + ["clica em \(name)"] { for origin in [ActionOrigin.planner, .fastPath] { for (place, action, screen) in places {
            #expect(await !Self.runs(said, action, on: screen, line, origin: origin), "\(place), \(said), \(origin), always: \(line.asksWithoutShortcut)")
        } } } }
    }

    @Test("one that only sends goes on running for who asked") func onlySends() async throws {
        let enter = Action.press(try KeyCombo(key: "return"))
        for line in Self.lines { for name in ["Enviar", "Send"] {
            #expect(await Self.runs("envia", on: Self.reply(Self.go(name)), line))
            #expect(await Self.runs("envia o formulário", on: Self.form(Self.go(name)), line))
            #expect(await Self.runs("envia", enter, on: Self.reply(Self.go(name), writing: true), line))
            #expect(await Self.runs("envia", enter, on: Self.form(Self.go(name), writing: true), line))
        } }
        for name in ["Enviar comprovante de pagamento", "Send receipt"] { #expect(await Self.runs("clica em \(name)", on: Self.reply(Self.go(name)), Self.lines[0])) }
    }
}
