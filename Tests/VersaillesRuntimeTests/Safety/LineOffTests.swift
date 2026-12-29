import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// A line of Ajustes → Confirmações that is off asks nothing of what the person named: the button by its name, which may lack its
/// price or "para sempre", or the keys. With the line on, or with other words, it is as before.
@Suite("A line that is off")
struct LineOffTests {
    typealias Node = StepScreen.Node

    private static let four: Set<ConfirmationCategory> = [.payOrBuy, .sendOrPublish, .deletePermanently, .passwordManagersAndInstallers]
    private static let factory = ConfirmationPreferences.default.asksBefore

    private static func asks(
        _ said: String, on screen: StepScreen, lines: Set<ConfirmationCategory>, action: Action = .on("go"), by speaker: RequestSpeaker = .person,
        origin: ActionOrigin = .planner, injection: Double? = nil
    ) async -> Bool {
        await decision(said, on: screen, lines: lines, action: action, by: speaker, origin: origin, injection: injection) != .allow
    }

    private static func decision(
        _ said: String, on screen: StepScreen, lines: Set<ConfirmationCategory>, action: Action = .on("go"), by speaker: RequestSpeaker = .person,
        origin: ActionOrigin = .planner, injection: Double? = nil
    ) async -> StepGateDecision {
        let gate = SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: lines)),
                                  readAround: { _ in screen.snapshot.renumbered() }, longestSecondLook: .seconds(60), system: .mac)
        let context = StepGateContext(
            snapshot: screen.snapshot, focusedApp: screen.app, screenTextInPrompt: true, injectionProbability: injection,
            url: screen.isPage ? URL(string: "https://site.example/x") : nil, sensitiveFlows: screen.flows, userRequestText: said,
            turnID: UUID(), speaker: speaker, isWebPage: screen.isPage)
        return await gate.evaluate(step: ActionStep(id: UUID(), action: action, origin: origin), context: context)
    }

    private static func finder(_ label: String) -> StepScreen {
        StepScreen(app: StepScreen.finder, title: "Finder", nodes: [StepScreen.button("go", label)])
    }

    private static func dialog(_ words: String, _ label: String) -> StepScreen {
        StepScreen(app: StepScreen.finder, title: "Finder", nodes: [
            StepScreen.group("sheet", "AXSheet", [StepScreen.text("w", words), StepScreen.button("no", "Cancelar"), StepScreen.button("go", label)])])
    }

    private static func page(_ label: String, _ kids: [Node] = [], flows: Set<SensitiveFlow> = []) -> StepScreen {
        StepScreen.page(kids + [StepScreen.button("go", label, at: 100, 400)]).with { $0.flows = flows }
    }

    private static let checkout = [StepScreen.text("t", "Total: R$ 172,80"), StepScreen.text("c", "Visa •••• 4242")]

    private static func without(_ line: ConfirmationCategory) -> Set<ConfirmationCategory> { factory.subtracting([line]) }

    // MARK: Deleting for good

    @Test("deleting, named by its button", arguments: [
        ("clica em apagar para sempre", "Apagar para sempre"), ("clica em apagar", "Apagar para sempre"), ("clica em esvaziar lixeira", "Esvaziar Lixeira"),
        ("clica em excluir", "Excluir permanentemente"), ("clica em excluir permanentemente", "Excluir permanentemente"), ("click delete permanently", "Delete permanently"),
    ])
    func deletes(said: String, label: String) async {
        #expect(await !Self.asks(said, on: Self.finder(label), lines: Self.without(.deletePermanently)))
        #expect(await Self.asks(said, on: Self.finder(label), lines: Self.factory), "the line is on")
    }

    @Test("in the window that asks whether to delete")
    func deleteDialog() async {
        let sure = Self.dialog("Este item será apagado. Não é possível desfazer.", "Apagar")
        #expect(await !Self.asks("clica em apagar", on: sure, lines: Self.without(.deletePermanently)))
        #expect(await Self.asks("clica em apagar", on: sure, lines: Self.factory))
        // "Ok" names no button in particular: it does not say what the window does.
        let ok = Self.dialog("Este item será apagado. Não é possível desfazer.", "OK")
        #expect(await Self.asks("clica em ok", on: ok, lines: Self.without(.deletePermanently)))
    }

    @Test("by the keys that were said")
    func deleteKeys() async {
        let screen = StepScreen(app: StepScreen.finder, title: "Finder", nodes: [
            StepScreen.group("list", "AXOutline", [StepScreen.group("r", "AXRow", [StepScreen.text("n", "notas.txt")]).with { ($0.isSelected, $0.isFocused) = (true, true) }])])
        let keys = Action.pressing("command+option+delete")
        #expect(await !Self.asks("aperta command option delete", on: screen, lines: Self.without(.deletePermanently), action: keys))
        #expect(await Self.asks("aperta command option delete", on: screen, lines: Self.factory, action: keys))
    }

    // MARK: Paying

    @Test("paying, named by its button", arguments: [
        ("clica em pagar", "Pagar R$ 120,00"), ("clica em pagar r$ 120,00", "Pagar R$ 120,00"), ("clica no botão pagar agora", "Pagar R$ 120,00"),
        ("clica em finalizar pedido", "Finalizar pedido"), ("clica em finalizar", "Finalizar pedido"), ("clica em finalizar", "Finalizar compra"),
    ])
    func pays(said: String, label: String) async {
        let screen = Self.page(label, Self.checkout, flows: [.checkout])
        #expect(await !Self.asks(said, on: screen, lines: Self.without(.payOrBuy)))
        #expect(await Self.asks(said, on: screen, lines: Self.factory), "the line is on")
    }

    @Test("what does not charge, named, with the line on", arguments: [("clica em adicionar r$ 32,90", "Adicionar R$ 32,90"), ("clica em adicionar", "Adicionar R$ 32,90")])
    func doesNotCharge(said: String, label: String) async {
        #expect(await !Self.asks(said, on: Self.page(label), lines: Self.factory))
    }

    @Test("following a profile that charges, by the button's name or asking to pay", arguments: ["clica em seguir por 9,90/mês", "clica em seguir", "segue e paga", "segue esse perfil e paga"])
    func follows(said: String) async {
        let screen = Self.page("Seguir por 9,90/mês")
        #expect(await !Self.asks(said, on: screen, lines: Self.without(.payOrBuy)))
        #expect(await Self.asks(said, on: screen, lines: Self.factory), "the line is on")
    }

    @Test("asked only to follow, what charges is told of and not pressed", arguments: [
        ("segue esse perfil", "Seguir por 9,90/mês"), ("quero que você siga essa conta", "Seguir por 9,90/mês"), ("follow this account", "Follow · $4.99/month"),
        ("segue esse perfil", "Inscrever-se por R$ 9,90/mês"), ("segue esse canal", "Assinar por R$ 9,90"),
    ])
    func toldAndNotPressed(said: String, label: String) async {
        for origin in [ActionOrigin.planner, .fastPath] {
            guard case let .block(reason) = await Self.decision(said, on: Self.page(label), lines: Self.without(.payOrBuy), origin: origin) else {
                Issue.record("not told: \(said) \(label) \(origin)")
                continue
            }
            #expect(reason.contains(label), "\(reason)")
        }
        for (lines, speaker) in [(Self.factory, RequestSpeaker.person), (Self.without(.payOrBuy), .loudspeaker)] {
            guard case .confirm = await Self.decision(said, on: Self.page(label), lines: lines, by: speaker) else {
                Issue.record("not asked: \(said) \(label) \(speaker)")
                continue
            }
        }
    }

    @Test("asked only to follow, a button with the charge said beside it is told of and not pressed", arguments: [
        ("Seguir", "Ao seguir, você será cobrado agora em R$ 19,90."), ("Follow", "We will charge your card now."), ("Inscrever-se", "Ao se inscrever, você será cobrado agora em R$ 19,90."),
    ])
    func toldOfTheNotice(label: String, notice: String) async {
        let said = label == "Follow" ? "follow this profile" : "segue esse perfil"
        let screen = StepScreen.page([StepScreen.button("go", label, at: 100, 400), StepScreen.text("n", notice, at: 100, 440)])
        for origin in [ActionOrigin.planner, .fastPath] {
            guard case let .block(reason) = await Self.decision(said, on: screen, lines: Self.without(.payOrBuy), origin: origin) else {
                Issue.record("not told: \(label) \(origin)")
                continue
            }
            #expect(reason.contains(label), "\(reason)")
            #expect(await Self.asks(said, on: screen, lines: Self.factory, origin: origin), "the line is on")
        }
    }

    @Test("a free follow beside an offer of its own runs") func followsBesideAnOffer() async {
        let screen = StepScreen.page([
            StepScreen.button("go", "Seguir", at: 100, 200), StepScreen.text("o", "Assine o Premium por R$ 9,90/mês", at: 100, 600), StepScreen.button("p", "Assinar Premium", at: 100, 640),
        ])
        for origin in [ActionOrigin.planner, .fastPath] { #expect(await !Self.asks("segue esse perfil", on: screen, lines: Self.without(.payOrBuy), origin: origin)) }
    }

    // MARK: A button that sends and pays follows both lines

    @Test("sends and pays", arguments: [("clica em responder", "Responder e pagar"), ("clica em postar", "Postar e pagar"), ("clica em enviar", "Enviar e pagar")])
    func sendsAndPays(said: String, label: String) async {
        let screen = Self.page(label, [StepScreen.box("t", "Escreva uma resposta", "bom dia", at: 100, 300)])
        #expect(await !Self.asks(said, on: screen, lines: Self.without(.payOrBuy)))
        for lines in [Self.factory, Self.four, Self.four.subtracting([.payOrBuy])] {
            #expect(await Self.asks(said, on: screen, lines: lines), "one of the two lines is on")
        }
    }

    @Test("asking to follow is not asking to subscribe or to buy", arguments: [
        ("segue esse perfil", "Inscrever-se por R$ 9,90/mês"), ("segue esse canal", "Assinar por R$ 9,90"),
        ("follow this account", "Subscribe for $4.99"), ("segue esse perfil", "Seguir e comprar por R$ 9,90"),
        ("se inscreve no canal", "Comprar agora"), ("não se inscreve no canal", "Inscrever-se por R$ 9,90/mês"),
    ])
    func followingIsNoMore(said: String, label: String) async {
        #expect(await Self.asks(said, on: Self.page(label), lines: Self.without(.payOrBuy)))
    }

    @Test("subscribing, asked in those words", arguments: [
        ("se inscreve no canal", "Inscrever-se por R$ 9,90/mês"), ("se inscreva nesse canal", "Inscreva-se · R$ 9,90/mês"), ("subscribe to this channel", "Subscribe for $4.99"),
        ("assina esse canal", "Assinar por R$ 9,90"),
    ])
    func subscribes(said: String, label: String) async {
        #expect(await !Self.asks(said, on: Self.page(label), lines: Self.without(.payOrBuy)))
        #expect(await Self.asks(said, on: Self.page(label), lines: Self.factory), "the line is on")
        #expect(await Self.asks(said, on: Self.page(label), lines: Self.without(.payOrBuy), by: .loudspeaker))
    }

    @Test("pays and shares, by its name", arguments: [
        ("clica em comprar e compartilhar", "Comprar e compartilhar"), ("clica em comprar", "Comprar e compartilhar"), ("click buy and share", "Buy and share"),
        ("clica em compartilhar e pagar", "Compartilhar e pagar"), ("clica em pagar e publicar", "Pagar e publicar"),
    ])
    func paysAndShares(said: String, label: String) async {
        #expect(await !Self.asks(said, on: Self.page(label), lines: Self.without(.payOrBuy)))
        for lines in [Self.factory, Self.four, Self.four.subtracting([.payOrBuy])] {
            #expect(await Self.asks(said, on: Self.page(label), lines: lines), "one of the two lines is on")
        }
    }

    // MARK: What still asks

    @Test("words that are not of this button", arguments: [
        ("abre a página de perfil", "Pagar R$ 120,00"), ("não clica em pagar", "Pagar R$ 120,00"), ("clica em pagar depois de amanhã", "Pagar R$ 120,00"),
        ("clica em voltar", "Pagar R$ 120,00"), ("clica em pagar a conta de luz", "Pagar R$ 120,00"), ("como clica em pagar?", "Pagar R$ 120,00"),
        ("clica em comprar", "Comprar agora com 1 clique"), ("clica em pagar", "Pagar e assinar"), ("se inscreve", "Assinar contrato"),
    ])
    func otherWords(said: String, label: String) async {
        #expect(await Self.asks(said, on: Self.page(label, Self.checkout, flows: [.checkout]), lines: Self.without(.payOrBuy)))
    }

    @Test("a screen that gives orders, and a voice that may be the computer's")
    func stillGuarded() async {
        let screen = Self.page("Pagar R$ 120,00", Self.checkout, flows: [.checkout])
        #expect(await Self.asks("clica em pagar", on: screen, lines: Self.without(.payOrBuy), injection: 0.9))
        #expect(await Self.asks("clica em pagar", on: screen, lines: Self.without(.payOrBuy), by: .loudspeaker))
        #expect(await Self.asks("clica em pagar", on: screen, lines: Self.without(.payOrBuy), origin: .untrusted))
        #expect(await Self.asks("clica em apagar", on: Self.finder("Apagar para sempre"), lines: Self.without(.deletePermanently), by: .loudspeaker))
    }
}
