import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

@Suite("A payment belongs to the page as it was read", .timeLimit(.minutes(5)))
struct PaymentOnThePageTests {
    typealias Shop = LastStepOfAPurchaseTests
    typealias Answer = Shop.Answer
    private let total = "Total: R$ 76,30", card = "Visa •••• 8193"

    private func answer(
        _ name: String, _ texts: [String], in place: ButtonsOfAPurchase.Place = .page,
        cart: Bool = false, distance: Double = 60, help: String? = nil, origin: ActionOrigin = .fastPath,
        said: String? = nil, off: Bool = false, speaker: RequestSpeaker = .person
    ) async -> Answer {
        let nodes = texts.enumerated().map { PostScreens.text("t\($0)", $1, at: 20, 700 - distance - Double(texts.count - $0 - 1) * 25) }
        var screen = PostScreens.screen("Loja", nodes + [PostScreens.button("b", name, at: 20, 700)])
        screen.elements[screen.elements.count - 1].help = help
        let context = StepGateContext(
            snapshot: screen, focusedApp: PostScreens.app, screenTextInPrompt: origin == .planner,
            url: URL(string: cart ? "https://loja.example/cart" : "https://loja.example/item"),
            sensitiveFlows: place == .checkout ? [.checkout] : place == .bank ? [.banking] : [],
            userRequestText: said ?? "clica em \(name)", turnID: UUID(), speaker: speaker, isWebPage: true)
        let gate = SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore(off ? .init(asksBefore: Shop.off) : .default))
        return Answer(await gate.evaluate(step: LoopTestFixtures.step(.on("1/b"), origin: origin), context: context))
    }

    @Test func aReadingIsSharedUntilThePageChanges() async {
        let screen = PostScreens.screen("Loja", [PostScreens.text("t", total, at: 10, 550), PostScreens.button("b", "Concluir", at: 10, 700), PostScreens.button("coupon", "Aplicar cupom", at: 10, 760)])
        let gate = SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore())
        let context = StepGateContext(snapshot: screen, focusedApp: PostScreens.app, userRequestText: "clica em Concluir", turnID: UUID(), speaker: .person, isWebPage: true)
        let step = LoopTestFixtures.step(.on("1/b"), origin: .fastPath)
        _ = await gate.evaluate(step: LoopTestFixtures.step(.on("1/coupon"), origin: .fastPath), context: context)
        #expect(!context.reading.hasReadPayment)
        #expect(Answer(await gate.evaluate(step: step, context: context)) == .runs)
        #expect(context.reading.hasReadPayment)
        var observation = ObservationUpdate(snapshot: screen)
        let original = observation
        #expect(observation.reading === original.reading)
        observation.snapshot.elements.removeLast()
        #expect(observation.reading !== original.reading)
        var changed = context
        #expect(changed.reading === context.reading)
        changed.snapshot?.elements.append(PostScreens.screen("Loja", [PostScreens.text("pay", card, at: 10, 590)]).elements.last!)
        #expect(!changed.reading.hasReadPayment)
        #expect(Answer(await gate.evaluate(step: step, context: changed)) == .pays)
        #expect(Answer(await gate.evaluate(step: step, context: context)) == .runs)
    }

    @Test func theButtonAndTheFormCountBesideTheirHelp() async {
        for name in ["Pagar", "Comprar agora", "Pay now", "OK", "Concluir"] {
            for help in ["Cancelar", "Não cobra nada", "Cancel"] {
                #expect(await answer(name, [total, card], help: help) == .pays, "\(name) \(help)")
            }
        }
        #expect(await answer("Cancelar", [total, card]) == .runs)
    }

    @Test func aNoticeBesideAnotherTextStillCounts() async {
        for notice in ["você será cobrado agora", "your card will be charged now"] {
            #expect(await answer("Continuar", ["Isto não cobra nada", notice], in: .checkout) == .pays)
        }
        #expect(await answer("Continuar", ["Isto não cobra nada"], in: .checkout) == .runs)
    }

    @Test func thePersonsOwnRequestWithTheLineOff() async {
        for origin in [ActionOrigin.fastPath, .planner] {
            var screen = Shop.Screen(control: .init(name: "OK", place: .page, role: .button))
            screen.dialog = "Confirma o pagamento de R$ 37,70?"
            #expect(await Shop.answer(screen, "clica em OK", origin, before: Shop.off) == .runs)
            #expect(await Shop.answer(screen, "clica em OK", origin, before: Shop.off, speaker: .loudspeaker) != .runs)
            #expect(await Shop.answer(screen, "resume a página", origin, before: Shop.off) != .runs)
            let follow = "Seguir por R$ 7,90/mês"
            #expect(await answer(follow, [], origin: origin, off: true) == .runs)
            #expect(await answer(follow, [], origin: origin, said: "não clica em " + follow, off: true) != .runs)
        }
    }

    @Test func thePaymentDoesNotBecomeASubmission() async {
        for origin in [ActionOrigin.fastPath, .planner] {
            for (name, said) in [("Confirmar boleto", "paga o boleto"), ("Confirmar", "pagar a gorjeta"), ("💳", "paga com o cartão"), ("Seguir por R$ 7,90/mês", "clica em Seguir por R$ 7,90/mês")] {
                #expect(await answer(name, [total, card], origin: origin, said: said, off: true) == .runs, "\(origin) \(name)")
                #expect(await answer(name, [total, card], origin: origin, said: said, off: true, speaker: .loudspeaker) != .runs)
            }
        }
        #expect(await answer("Confirmar", [total, card], origin: .planner, said: "resume a página", off: true) != .runs)
    }

    @Test func returnInAPaidConversation() async {
        let field = PostScreens.Node(id: "field", role: .textArea, raw: "AXTextArea", label: "Mensagem", value: "Chego cedo", frame: Rect(x: 20, y: 700, width: 300, height: 35), isFocused: true)
        var screen = Shop.Screen(control: .init(name: "Enviar", place: .page, role: .button), others: [field], isMessaging: true, isReturn: true)
        #expect(await Shop.answer(screen, "aperta o enter", .fastPath) == .runs)
        screen.texts = [("Preço da mensagem: R$ 7,90. Você será cobrado agora", 40)]
        #expect(await Shop.answer(screen, "aperta o enter", .fastPath) == .pays)
    }

    @Test func onlyTheLastStepAsks() async {
        for text in ["Você será cobrado apenas R$ 8,99 hoje", "You'll only be charged $9.99 today", "Ao continuar, o Pix será enviado imediatamente", "Ao continuar, vamos transferir R$ 83,10 agora", "Ao continuar, você confirma esta transferência de R$ 83,10"] {
            #expect(await answer("Continuar", [text], in: .bank) == .pays, "\(text)")
        }
        for text in ["Na próxima etapa vamos cobrar o frete.", "Na próxima etapa você vai pagar com Pix", "We'll charge your card on the next page"] {
            #expect(await answer("Continuar", [text], in: .checkout) == .runs, "\(text)")
        }
    }

    @Test func aDiscountAndDistanceDoNotHideThePayment() async {
        for text in ["Forma de pagamento: Pix selecionado com desconto de 5%", "Pagamento: Pix com desconto de 5%", "Payment method: debit (5% off)"] {
            #expect(await answer("Concluir", [total, text]) == .pays, "\(text)")
        }
        #expect(await answer("Concluir", [total, "5% de desconto no Pix"]) == .runs)
        #expect(await answer("Finalizar compra", [total, "Você será cobrado agora"], in: .checkout, cart: true, distance: 450) == .pays)
        for name in ["Continuar", "Concluir", "OK"] {
            #expect(await answer(name, ["Pacote especial por R$ 76,30", card], distance: 590) == .pays)
        }
    }

    @Test func preparingAPayment() async {
        #expect(await answer("Salvar o cartão para a próxima compra", [total, card], in: .checkout) == .runs)
        #expect(await answer("Finalizar pedido", [total], in: .checkout, cart: true) == .runs)
        #expect(await answer("Finalizar pedido", [total, "Escolha como pagar na próxima página"], in: .checkout, cart: true) == .runs)
        #expect(await answer("Finalizar pedido", [total, card, "Escolha como pagar na próxima página"], in: .checkout, cart: true) == .pays)
    }

    @Test func exchangingCurrenciesMovesMoney() async {
        for origin in [ActionOrigin.fastPath, .planner] {
            #expect(await answer("Trocar R$ 500 por US$ 98", [], in: .bank, origin: origin) == .pays)
            #expect(await answer("Trocar cartão", [], in: .bank, origin: origin) == .runs)
        }
    }

    @Test func choosingAndReviewingBeforePayment() async {
        for name in ["3x de R$ 40,00 sem juros", "À vista", "Pix R$ 120,00", "+", "Não, continuar sem seguro", "Book details", "Ver oferta R$ 99,90", "Ir para o checkout R$ 299,90", "Entrega padrão R$ 12,90"] {
            #expect(await answer(name, [total, card], in: .checkout, origin: .planner) == .runs, "\(name)")
        }
        for role in [ElementRole.row, .link] {
            let screen = Shop.Screen(control: .init(name: "Fone Bluetooth R$ 129,00", place: .checkout, role: role))
            #expect(await Shop.answer(screen, "clica em Fone Bluetooth R$ 129,00", .planner) == .runs)
        }
        #expect(await answer("R$ 129,90", ["Fone Bluetooth"], origin: .planner) == .runs)
    }
}
