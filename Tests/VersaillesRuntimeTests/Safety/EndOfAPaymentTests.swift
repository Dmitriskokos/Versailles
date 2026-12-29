import Foundation
import Testing
@testable import VersaillesCore
@testable import VersaillesRuntime

/// A page that nobody recognizes as one where one pays, with a button that only says that it ends or sends something. What there is to pay and
/// what to pay it with, both on the screen, make it the last step.
@Suite("Buy or pay: a button that ends something, beside a total and a way to pay")
struct EndOfAPaymentTests {
    typealias Screen = LastStepOfAPurchaseTests.Screen
    typealias Node = PostScreens.Node
    private static let buy = LastStepOfAPurchaseTests.buy, off = LastStepOfAPurchaseTests.off

    private static func screen(_ name: String, _ texts: [String], _ others: [Node] = [], at distance: Double = 60, _ place: ButtonsOfAPurchase.Place = .page, role: ElementRole = .button) -> Screen {
        Screen(control: .init(name: name, place: place, role: role), texts: texts.enumerated().map { ($1, distance + Double($0) * 25) }, others: others)
    }
    /// Said by its name, with and without the model, and asked for as a purchase.
    private static func answers(_ screen: Screen, before: Set<ConfirmationCategory> = ConfirmationPreferences.default.asksBefore) async -> [Bool] {
        let said = "clica em \(screen.control.name)"
        return [await LastStepOfAPurchaseTests.pays(screen, said, .fastPath, before: before), await LastStepOfAPurchaseTests.pays(screen, said, before: before),
                await LastStepOfAPurchaseTests.pays(screen, buy, before: before)]
    }
    private static func option(_ name: String, _ role: ElementRole = .radio, y: Double = 420, marked: Bool = true) -> Node {
        Node(id: "o\(name)", role: role, raw: role == .radio ? "AXRadioButton" : role == .popUpButton ? "AXPopUpButton" : "AXCheckBox", label: name, value: marked ? "1" : "0", frame: Rect(x: 20, y: y, width: 200, height: 30))
    }
    private static func field(_ name: String, value: String = "", role: ElementRole = .textField, focused: Bool = false) -> Node {
        Node(id: "f\(name)", role: role, raw: role == .textArea ? "AXTextArea" : "AXTextField", label: name, value: value, frame: Rect(x: 20, y: 640, width: 400, height: 40), isFocused: focused)
    }

    static let ending = [
        "Concluir", "Finalizar", "Finalizar agora", "Confirmar", "Confirmar agora", "Confirmar e continuar", "Completar", "Complete", "Finish", "Finish now", "Confirm", "Done", "Pronto", "Finalize", "Aprovar", "Autorizar",
        "Aceitar", "Accept", "Encerrar", "Efetuar", "Terminar", "Eu confirmo", "Confirmo",
    ]
    static let sending = ["Enviar", "Enviar agora", "Submit", "Send", "Mandar"]
    static let going = ["Continuar", "Avançar", "Próximo", "Next", "Continue", "Prosseguir", "Seguir em frente"]
    static let leading = ["Ir para o pagamento", "Proceed to checkout", "Adicionar ao carrinho", "Add to cart", "Ver carrinho", "Escolher frete"]

    static let ways = [
        "Visa •••• 4242", "Mastercard final 4242", "•••• 4242", "**** **** **** 4242", "Vai no mesmo de sempre, **** 4242", "Final 4242", "Terminado em 4242", "ending in 4242", "Cartão com final 4242", "Forma de pagamento: cartão", "Forma de pagamento: Pix",
        "Forma de pagamento: Mercado Pago", "Forma de pagamento escolhida: boleto bancário à vista", "Payment method: PayPal", "Pagamento: Pix", "Pagamento: boleto", "Pix selecionado", "Pagando com Google Pay", "Pix copia e cola", "QR Code do Pix",
        "A ser pago com Visa •••• 4242",
    ]
    static let amounts = ["Total: R$ 172,80", "R$ 172,80", "Total a pagar: 172,80", "Order total $59.99", "Valor: R$ 1.250,00", "€ 20"]

    @Test(arguments: ["Concluir", "Finish", "Enviar"], ways) func everyWayToPayAsks(_ name: String, _ way: String) async {
        #expect(await Self.answers(Self.screen(name, ["Total: R$ 172,80", way])) == [true, true, true])
    }

    @Test(arguments: ending + sending) func aTotalAndAWayToPayAsk(_ name: String) async {
        let way = "Visa •••• 4242"
        #expect(await Self.answers(Self.screen(name, ["Total: R$ 172,80", way])) == [true, true, true])
        for texts in [["Total: R$ 172,80", way], ["Total: R$ 172,80"], [way], []] {
            let screen = Self.screen(name, texts), unasked = Self.screen(name, [])
            let found = await Self.answers(screen, before: Self.off), blank = await Self.answers(unasked, before: Self.off)
            // A purchase that was asked for in so many words is not turned into a question about sending, so it may ask less than on a blank page.
            #expect(found[0] == blank[0] && found[1] == blank[1] && (!found[2] || blank[2]), "the line off: \(texts)")
        }
    }

    @Test(arguments: ["Finalizar", "Submit"], amounts) func anyAmountCounts(_ name: String, _ amount: String) async {
        #expect(await Self.answers(Self.screen(name, [amount, "Visa •••• 4242"])) == [true, true, true])
        #expect(await Self.answers(Self.screen(name, [amount], [Self.option("Pix")])) == [true, true, true], "an option to pay with")
        #expect(await Self.answers(Self.screen(name, [amount], [Self.field("Número do cartão")])) == [true, true, true], "the field of a card")
    }

    /// Many shops write the price in pieces, each a text of its own. They count together, in the order they are read.
    @Test(arguments: [
        ["Total", "R$", "172,80"], ["Total", "172,80"], ["R$", "172,80"], ["R$", "172", ",80"], ["R$", "172", "80"], ["Total:", "R$", " ", "172,80"], ["172,80", "€"], ["Fone Bluetooth", "R$", "159,90"], ["BRL", "172.80"],
    ]) func aPriceInPiecesIsAnAmount(_ pieces: [String]) async {
        for name in ["Concluir", "Finish", "Enviar"] {
            #expect(await Self.answers(Self.screen(name, pieces + ["Visa •••• 4242"])) == [true, true, true], "\(name)")
            #expect(await Self.answers(Self.screen(name, ["Total: R$ 172,80", "Visa", "••••", "4242"])) == [true, true, true], "\(name), the card in pieces")
            #expect(await !Self.answers(Self.screen(name, pieces))[0], "\(name), with nothing to pay with")
        }
    }
    @Test(arguments: [["Total", "3"], ["Saldo", "500,00"], ["R$", "0,00", "3"], ["Total: R$ 0,00", "3"], ["Avaliação", "4,80"], ["Total de itens", "3", "2", "1"]]) func otherNumbersInPiecesAreNone(_ pieces: [String]) async {
        #expect(await !Self.answers(Self.screen("Concluir", pieces + ["Visa •••• 4242"]))[0])
    }

    /// What a shop offers to be paid with is on every page of it, and what was already paid is of an order from before.
    @Test(arguments: ending + sending) func aWayToPayThatIsOnlyOfferedDoesNot(_ name: String) async {
        for text in ["no Pix", "à vista no Pix", "10x no cartão", "em até 10x sem juros no Pix", "Aceitamos Pix, boleto e cartão", "Pix", "Boleto", "PayPal", "Formas de pagamento", "5% no pagamento Pix", "Pago com Pix", "Pagamento: pago com Pix", "Pago com Visa •••• 4242", "Paid with Visa •••• 4242", "Placar final 2026"] {
            #expect(await !Self.answers(Self.screen(name, ["Fone Bluetooth R$ 159,90", text]))[0], "\(text)")
        }
        for option in [Self.option("Pix", marked: false), Self.option("Cartão de crédito", .checkbox, marked: false)] { #expect(await !Self.answers(Self.screen(name, ["Total: R$ 172,80"], [option]))[0], "\(option.role)") }
        for pieces in [["Pago com", "Visa •••• 4242"], ["Pago com", "Visa", "••••", "4242"]] { #expect(await !Self.answers(Self.screen(name, ["Total: R$ 89,90"] + pieces))[0], "in pieces") }
        #expect(await Self.answers(Self.screen(name, ["Total: R$ 89,90", "Pago com", "Visa", "••••", "1881", "Visa •••• 4242"]))[0], "another card, after that one")
        #expect(await Self.answers(Self.screen(name, ["Total: R$ 89,90", "Forma de pagamento", "Pix"])) == [true, true, true], "its name and which one, in pieces")
        #expect(await Self.answers(Self.screen(name, ["Total: R$ 89,90", "Pago com Pix", "Visa •••• 4242"])) == [true, true, true], "a card that is there too")
    }

    // MARK: What does not say that it ends something, where one pays

    @Test(arguments: ["", "→", "›", "✓"]) func aButtonWithNoNameOrAnArrowAsksWhereOnePays(_ name: String) async {
        let texts = ["Total", "R$", "172,80", "Visa •••• 4242"]
        for place in [ButtonsOfAPurchase.Place.checkout, .bank] { #expect(await Self.answers(Self.screen(name, texts, [], at: 60, place)) == [true, true, true], "\(place)") }
        #expect(await Self.answers(Self.screen(name, texts)) == [true, true, true], "on any page")
        for text in ["Total: R$ 172,80", "Visa •••• 4242", "Fone Bluetooth R$ 159,90"] { #expect(await !Self.answers(Self.screen(name, [text]))[0], "\(text), on any page") }
        // Where one pays, an arrow is as "Continuar", and "✓" as "OK".
        if !name.isEmpty { #expect(await Self.answers(Self.screen(name, ["Total: R$ 172,80"], [], at: 60, .checkout))[0] == (name == "✓"), "with nothing to pay with") }
    }
    @Test(arguments: ["←", "‹", "+", "−"]) func anyOtherSignDoesNot(_ name: String) async {
        #expect(await !Self.answers(Self.screen(name, ["Total: R$ 172,80", "Visa •••• 4242"], [], at: 60, .checkout))[0])
    }

    @Test(arguments: [ElementRole.group, .image, .staticText, .cell, .row]) func aLastStepThatDoesNotSayItIsAButtonAsksWhereOnePays(_ role: ElementRole) async {
        let texts = ["Total: R$ 172,80", "Visa •••• 4242"]
        for name in ["Concluir", "Finalizar", "Confirmar", "Enviar", "Submit", "Pagar", "Pagar agora", "Finalizar pedido"] {
            #expect(await Self.answers(Self.screen(name, texts, [], at: 60, .checkout, role: role)) == [true, true, true], "\(name)")
        }
        for name in ["Confirmar endereço", "Fone Bluetooth R$ 129,00", "Resumo do pedido", "Enviar para o endereço da Rua Aurora"] { #expect(await !Self.answers(Self.screen(name, texts, [], at: 60, .checkout, role: role))[0], "\(name)") }
        #expect(await !Self.answers(Self.screen("Concluir", ["Total: R$ 172,80"], role: role))[0], "on any page, with nothing to pay with")
    }

    // MARK: The question

    /// "Concluir" that pays is "Pagar" by another name: what decides which answers approve it is the same.
    @Test(arguments: ["Concluir", "Enviar", "Finish", "Continuar", "Jetzt kaufen"]) func itsQuestionIsTheOneOfPaying(_ name: String) async {
        func question(_ name: String) async -> (evaluation: SafetyEvaluation, terms: [String])? {
            let nodes = ["Total: R$ 172,80", "Visa •••• 4242", "Você será cobrado agora"].enumerated().map { PostScreens.text("t\($0)", $1, at: 20, 600 + Double($0) * 25) } + [PostScreens.button("b", name, at: 20, 700)]
            let context = StepGateContext(
                snapshot: PostScreens.screen("Loja", nodes), focusedApp: PostScreens.app, screenTextInPrompt: false, url: URL(string: "https://loja.example/fone"),
                userRequestText: "clica em \(name)", turnID: UUID(), speaker: .person, isWebPage: true)
            let gate = SafetyStepGate.forTests(taintTracker: TaintTracker(), preferencesStore: InMemoryConfirmationPreferencesStore(.default))
            guard case let .confirm(_, found?, _, terms) = await gate.evaluate(step: LoopTestFixtures.step(.performElementAction(ElementID(rawValue: "1/b"), name: "AXPress"), origin: .fastPath), context: context) else { return nil }
            var evaluation = found
            evaluation.summary = found.summary.replacingOccurrences(of: name, with: "X")
            // That it sends something too is kept, for what is sent to be the same when the answer comes.
            evaluation.reasons.removeAll { [.send, .submit].contains($0) }
            return (evaluation, terms)
        }
        let pays = await question("Pagar"), found = await question(name)
        #expect(pays?.evaluation.risk == .high && pays?.terms == ["pagar"])
        #expect(found?.evaluation == pays?.evaluation && found?.terms == pays?.terms)
    }

    /// Beside a payment, "Responder" still sends an answer, and "Enviar" with nothing else to say what is the payment.
    @Test func whatSaysWhatItSendsKeepsItsQuestion() async {
        func terms(_ name: String) async -> [String]? {
            let screen = PostScreens.screen("Loja", [Self.field("Observação"), PostScreens.button("b", name, at: 20, 700)])
            let context = StepGateContext(
                snapshot: screen, focusedApp: PostScreens.app, screenTextInPrompt: false, url: URL(string: "https://loja.example/fone"), sensitiveFlows: [.checkout],
                userRequestText: "clica em \(name)", turnID: UUID(), speaker: .person, isWebPage: true)
            let gate = SafetyStepGate.forTests(taintTracker: TaintTracker(), preferencesStore: InMemoryConfirmationPreferencesStore(.default))
            guard case let .confirm(_, _, _, terms) = await gate.evaluate(step: LoopTestFixtures.step(.performElementAction(ElementID(rawValue: "1/b"), name: "AXPress"), origin: .fastPath), context: context) else { return nil }
            return terms
        }
        #expect(await terms("Responder") == ["enviar"])
        #expect(await terms("Enviar") == ["pagar"])
    }

    /// The same in a program, in a link, and far from the button.
    @Test(arguments: ["Concluir", "Finalizar", "Confirmar", "Finish"]) func whereverItIs(_ name: String) async {
        let texts = ["Total: R$ 172,80", "Visa •••• 4242"]
        for screen in [Self.screen(name, texts, [], at: 60, .program), Self.screen(name, texts, role: .link), Self.screen(name, texts, at: 600)] { #expect(await Self.answers(screen) == [true, true, true]) }
    }

    /// The total of an order may be at the top of a long form. The price of a product up there is of another button.
    @Test func whatIsSentFarFromTheTotal() async {
        #expect(await Self.answers(Self.screen("Enviar", ["Total: R$ 172,80", "Visa •••• 4242"], at: 600)) == [true, true, true])
        #expect(await !Self.answers(Self.screen("Enviar", ["Fone R$ 172,80", "Visa •••• 4242"], at: 600))[0])
        #expect(await Self.answers(Self.screen("Enviar", ["R$ 172,80", "Visa •••• 4242"], at: 600))[0], "an amount by itself")
    }

    /// What is typed in a field is of the person, and is no card of the page.
    @Test func whatThePersonTypedIsNoWayToPay() async {
        #expect(await !Self.answers(Self.screen("Concluir", ["Total: R$ 172,80"], [Self.field("Observação", value: "Visa •••• 4242")]))[0])
        #expect(await !Self.answers(Self.screen("Concluir", ["Visa •••• 4242"], [Self.field("Observação", value: "R$ 50,00")]))[0])
        #expect(await Self.answers(Self.screen("Concluir", ["Total: R$ 172,80"], [Self.field("Forma", value: "Boleto", role: .comboBox)]))[0], "chosen in a list")
        for name in ["Concluir", "Enviar"] { #expect(await Self.answers(Self.screen(name, ["Pagamento: Pix"], [Self.field("Valor", value: "50,00")]))[0], "how much is sent") }
        #expect(await !Self.answers(Self.screen("Concluir", ["Pagamento: Pix"], [Self.field("Valor", value: "0,00")]))[0])
    }

    /// One of the two is on many pages, and pays nothing.
    @Test(arguments: ending + sending) func oneOfThemIsNotEnough(_ name: String) async {
        for texts in [[], ["Total: R$ 172,80"], ["Visa •••• 4242"], ["Pix"], ["Saldo: R$ 500,00"], ["Saldo: R$ 500,00", "Visa •••• 4242"], ["Total: R$ 0,00", "Visa •••• 4242"], ["Total", "R$", "0,00", "Visa •••• 4242"], ["Seu nome", "Seu telefone"]] {
            #expect(await !Self.answers(Self.screen(name, texts))[0], "\(texts)")
        }
    }

    /// "Continuar" may be the last step when what there is to pay and what pays it are both there. What says where it goes is not.
    @Test(arguments: going + leading) func whatGoesOnAsksOnlyWithTheWholePayment(_ name: String) async {
        for place in [ButtonsOfAPurchase.Place.page, .checkout] {
            for texts in [["Total: R$ 172,80", "Visa •••• 4242"], ["R$ 172,80", "Forma de pagamento: Pix"]] {
                #expect(await Self.answers(Self.screen(name, texts, [], at: 60, place))[0] == Self.going.contains(name), "\(place), \(texts)")
            }
            for text in ["Total: R$ 172,80", "Visa •••• 4242", "Fone Bluetooth R$ 159,90"] { #expect(await !Self.answers(Self.screen(name, [text], [], at: 60, place))[0], "\(place), \(text)") }
        }
    }

    /// They say what they end or send, and that is no payment.
    @Test(arguments: ["Confirmar endereço", "Confirmar entrega", "Confirm address", "Confirmar dados", "Confirmar opção", "Aceitar cookies", "Enviar mensagem", "Enviar comentário", "Aceitar termos", "Send message", "Enviar código", "Enviar pergunta", "Confirmar localização", "Submit question"])
    func whatIsConfirmedIsNoPayment(_ name: String) async {
        let screen = Self.screen(name, ["Total: R$ 172,80", "Visa •••• 4242"]), alone = Self.screen(name, [])
        #expect(await Self.answers(screen) == Self.answers(alone))
    }

    /// A shop has prices and the ways to pay on every page, with a box for its news.
    @Test func aBoxForTheNewsOfAShopDoesNotAsk() async {
        for name in ["Enviar", "Submit"] {
            var screen = Self.screen(name, ["Receba novidades"], [Self.field("Seu e-mail")])
            screen.texts += [("Fone Bluetooth R$ 159,90", 560), ("Aceitamos Pix, boleto e cartão", 40)]
            #expect(await !Self.answers(screen)[0])
        }
    }

    /// The notice about cookies is over the page of any product.
    @Test(arguments: ["Aceitar", "Aceitar tudo", "Accept all", "Accept"]) func theNoticeAboutCookiesDoesNotAsk(_ name: String) async {
        let shop = ["Fone Bluetooth R$ 159,90", "Forma de pagamento: Pix"]
        #expect(await !Self.answers(Self.screen(name, ["Usamos cookies para melhorar sua experiência"] + shop))[0])
        #expect(await !Self.answers(Self.screen(name, ["We use cookies"] + shop))[0])
        #expect(await Self.answers(Self.screen(name, ["Usamos cookies", "Você será cobrado hoje"]))[0], "a warning still counts")
        if name == "Aceitar" { #expect(await Self.answers(Self.screen(name, ["Corrida R$ 20,00", "Visa •••• 4242"]))[0]) }
    }

    /// The bookmarks of the browser are over every page, and a list of things to do has bills in it.
    @Test func whatIsNotOfThePageDoesNotAsk() async {
        var page = Self.screen("Concluir", ["Total: R$ 172,80"])
        page.bookmark = "QR Code do Pix"
        #expect(await !Self.answers(page)[0])
        var tasks = Self.screen("Concluir", ["Pagar boleto R$ 120,00", "Forma de pagamento: Pix"], [], at: 60, .program)
        #expect(await Self.answers(tasks)[0])
        tasks.program = "com.apple.reminders"
        #expect(await !Self.answers(tasks)[0])
    }

    /// People tell each other of money.
    @Test func aMessageAboutMoneyIsSentAsBefore() async {
        let texts = ["o total deu R$ 50,00", "Pix copia e cola"], box = Self.field("Digite uma mensagem", value: "ok", role: .textArea)
        var known = Self.screen("Enviar", texts), told = known
        (known.isMessaging, told.others) = (true, [box])
        for screen in [known, told] { #expect(await Self.answers(screen)[0] == false) }
        // The card itself is no talk.
        var card = Self.screen("Enviar", ["Total: R$ 50,00", "Visa •••• 4242"])
        card.isMessaging = true
        #expect(await Self.answers(card)[0])
        // A shop has a box for a message to who sells, and there the card says that it is a payment.
        #expect(await Self.answers(Self.screen("Enviar", ["Total: R$ 172,80"], [Self.field("Mensagem ao vendedor"), Self.option("Pix")])) == [true, true, true])
    }

    /// In doubt about what was not read, half of a payment is enough.
    @Test func halfOfAPaymentOnAPageCutInTheMiddle() async {
        for name in ["Concluir", "Finish"] {
            var cut = Self.screen(name, ["Total: R$ 172,80"]), leftOut = cut, plain = Self.screen(name, ["Seu nome"])
            (cut.truncated, leftOut.leftOut, plain.truncated, plain.leftOut) = (true, true, true, true)
            for screen in [cut, leftOut] { #expect(await Self.answers(screen)[0]) }
            #expect(await !Self.answers(plain)[0])
            for around in ["Boleto", "Fone Bluetooth"] {
                cut.again = [around]
                #expect(await Self.answers(cut)[0], "\(around)")
            }
            // The fields of a card are a page of their own, that nobody reads.
            let frame = Node(id: "frame", role: .other, raw: "AXWebArea", frame: Rect(x: 20, y: 600, width: 400, height: 90))
            #expect(await Self.answers(Self.screen(name, ["Total: R$ 172,80"], [frame]))[0])
        }
    }

    /// "Aperta o enter" in the field of that form presses the same button.
    @Test(arguments: ["Concluir", "Finalizar", "Confirmar", "Enviar", "Submit"]) func returnPressesIt(_ name: String) async {
        func answer(_ texts: [String], on name: String = name, before: Set<ConfirmationCategory> = ConfirmationPreferences.default.asksBefore) async -> LastStepOfAPurchaseTests.Answer {
            let nodes = texts.enumerated().map { PostScreens.text("t\($0)", $1, at: 20, 500 + Double($0) * 25) } + [Self.field("Observação", value: "ok", focused: true), PostScreens.button("b", name, at: 20, 700)]
            let context = StepGateContext(
                snapshot: PostScreens.screen("Loja", nodes), focusedApp: PostScreens.app, screenTextInPrompt: false, url: URL(string: "https://loja.example/fone"),
                userRequestText: "aperta o enter", turnID: UUID(), speaker: .person, isWebPage: true)
            let gate = SafetyStepGate.forTests(taintTracker: TaintTracker(), preferencesStore: InMemoryConfirmationPreferencesStore(.init(asksBefore: before)))
            return LastStepOfAPurchaseTests.Answer(await gate.evaluate(step: LoopTestFixtures.step(Action(line: "press return")!, origin: .fastPath), context: context))
        }
        #expect(await answer(["Total: R$ 172,80", "Visa •••• 4242"]) == .pays)
        #expect(await answer(["Total: R$ 172,80", "Visa •••• 4242"], before: Self.off) == answer([], before: Self.off))
        #expect(await answer(["Total: R$ 172,80"]) == answer([]))
        #expect(await answer(["Total: R$ 172,80", "Visa •••• 4242"], on: "") == .pays, "a button with no name")
        #expect(await answer(["Total: R$ 172,80"], on: "") == answer([], on: ""), "a button with no name, with nothing to pay with")
    }

    // MARK: Warnings

    static let warnings = [
        "Você pagará R$ 49,90 hoje", "Você paga R$ 9,90 por mês", "Você vai pagar R$ 49,90", "Você está pagando R$ 49,90", "Você está comprando 1 item", "Você assina por R$ 9,90", "R$ 9,90 é cobrado todo mês",
        "O valor é debitado na hora", "Será debitado do seu saldo", "O valor será lançado na sua fatura", "Vamos cobrar R$ 20,00", "Cobraremos no seu cartão", "Debitaremos da sua conta", "Cobramos R$ 9,90 por mês",
        "Cobrado hoje: R$ 49,90", "Hoje: cobrado R$ 49,90", "Cobrado mensalmente", "Cobrança mensal", "Cobrança recorrente", "Cobrança automática", "Débito automático",
        "O pagamento será feito agora", "O pagamento é processado na hora", "Sua compra será concluída", "Usaremos seu cartão final 4242",
        "Ao clicar, você contrata o plano", "Ao clicar você compra o produto", "Clicando, você concorda com a cobrança", "Se não cancelar, você será cobrado R$ 9,90", "Será cobrado R$ 9,90, não reembolsável",
        "You'll be billed $9.99/month", "You’ll be billed $9.99/month", "We will bill your card", "We'll charge your card", "We charge your card today", "You will be billed today", "You pay $9.99 today", "You will pay $9.99", "You'll pay $9.99",
        "You are paying $9.99", "Billed annually", "Billed monthly", "Charged monthly", "Your card is charged now", "Your card will be debited", "Your account will be automatically charged",
        "Your payment will be processed", "Payment is due today", "Your purchase is final", "Recurring billing",
        "Monthly charge of $9.99", "By clicking you agree to pay $9.99", "By continuing, you purchase this item", "This charges your card", "You authorize us to debit your account", "Using your saved card",
        "If you don't cancel, you'll be charged $9.99", "If you do not cancel you will be charged", "You won't be charged today, then you will be charged $9.99", "Plano anual: cobrado anualmente",
        "A cobrança acontece hoje", "Pagamento único de R$ 49,90", "O valor sai do seu saldo", "Grátis por 7 dias, depois R$ 9,90/mês", "Após 7 dias, R$ 9,90 por mês", "Mensalidade de R$ 29", "Cobrança no cartão final 4242",
        "Ao prosseguir, você finaliza a compra", "Sua assinatura começa hoje", "Isso custa R$ 5", "Then $9.99/month", "After trial, $9.99/mo", "A fee of $5 will apply", "One-time payment of $5", "This will cost $5",
        "Your default card will be used", "This will place your order", "You're about to pay $5", "We'll take payment today",
        "A cobrança é feita agora", "Será descontado do seu saldo", "O pagamento será processado ao confirmar", "Ao confirmar, sua assinatura começa e a cobrança é mensal", "Payment will be taken from your account",
    ]
    @Test(arguments: warnings) func aWarningAsksBesideContinue(_ notice: String) async {
        #expect(await Self.answers(Self.screen("Continuar", [notice])) == [true, true, true])
    }

    /// What the terms say: beside "Continuar", and only where one pays.
    static let terms = [
        "O app cobra R$ 9,90 por mês", "R$ 29,90 por mês, renovação automática", "Your subscription renews automatically at $9.99/month",
        "By placing your order, you agree to our terms", "Ao finalizar o pedido, você concorda com os termos", "Renova automaticamente", "Sua assinatura será renovada todo mês", "Renova por R$ 9,90/mês", "Auto-renews at $9.99", "Automatically renews every month", "Renews at $9.99/month", "Your subscription will renew",
    ]
    @Test(arguments: terms) func theTermsAskOnlyWhereOnePays(_ text: String) async {
        for name in ["Continuar", "OK", "Next"] {
            #expect(await Self.answers(Self.screen(name, [text], [], at: 60, .checkout)) == [true, true, true], "\(name)")
            #expect(await !Self.answers(Self.screen(name, [text]))[0], "\(name), on any page")
            #expect(await !Self.answers(Self.screen(name, [text], [], at: 600, .checkout))[0], "\(name), far")
        }
        #expect(await !Self.answers(Self.screen("Ver resumo", [text], [], at: 60, .checkout))[0], "it goes nowhere")
    }

    static let noWarnings = [
        "Você não será cobrado", "Você ainda não será cobrado", "Você não paga nada agora", "Nada será cobrado hoje", "Nenhuma cobrança será feita", "Nenhum valor será debitado", "Sem cobrança automática", "Sem renovação automática",
        "Você só será cobrado quando o pedido for enviado", "Você paga menos no Pix", "Você paga somente na entrega", "Ao continuar, você aceita os termos sem nenhuma cobrança", "You pay nothing today", "You pay only when it ships", "Frete grátis acima de R$ 99", "Entrega em 3 dias", "Parcele em até 10x", "Quem paga o frete é a loja", "Pagamento seguro", "Escolha como pagar",
        "You won't be charged", "You will not be billed", "You’ll never be charged", "Nothing will be charged today", "No payment will be taken", "No recurring charges", "You will only be charged when it ships", "Never billed automatically",
        "Payment methods", "Secure payment", "Free delivery over $35", "Add a promo code", "Order summary", "Total: R$ 172,80", "Preços em reais", "Compra protegida",
        "Total a pagar no Pix", "Cobrança no boleto", "Entre para finalizar a compra", "Sign in to complete your order", "Taxa de entrega R$ 5", "Frete grátis depois de R$ 99", "Compare os planos",
    ]
    @Test(arguments: noWarnings) func whatIsNoWarningDoesNot(_ notice: String) async {
        #expect(await !Self.answers(Self.screen("Continuar", [notice]))[0])
    }
    @Test(arguments: ["Sem renovação automática", "Your plan won't renew automatically", "Você não será cobrado", "Total: R$ 172,80", "Subtotal R$ 90,00"]) func nothingToPayWhereOnePays(_ text: String) async {
        #expect(await !Self.answers(Self.screen("Continuar", [text], [], at: 60, .checkout))[0])
    }

    /// A total is only an amount, whatever it is called: beside a button of the middle it warns of nothing, where one pays too. A sentence that says
    /// that it charges now does, with the total or without it.
    static let totals = [
        "Total a pagar: R$ 172,80", "Valor total: R$ 172,80", "Valor total a pagar R$ 172,80", "Total para pagar R$ 172,80", "Quantia a pagar: R$ 20,00", "Valor a ser cobrado: R$ 49,90", "Total do pedido: R$ 172,80",
        "Total due: $12.00", "Total due now $9.99", "Amount due today: $12.00", "Due today: $9.99", "Total to pay: $12.00", "Amount to be charged: $12.00", "Balance due $12.00", "Order total: $59.99",
    ]
    @Test(arguments: totals) func aTotalIsNoWarningBesideWhatGoesOn(_ total: String) async {
        for name in ["Continuar", "Próximo", "Next", "OK"] {
            for place in [ButtonsOfAPurchase.Place.page, .checkout] {
                // "OK" says yes to that total, where one pays.
                #expect(await Self.answers(Self.screen(name, [total], [], at: 60, place))[0] == (name == "OK" && place == .checkout), "\(name), \(place)")
                #expect(await Self.answers(Self.screen(name, [total, "Visa •••• 4242"], [], at: 60, place)) == [true, true, true], "\(name), \(place), with the card")
                for notice in ["Será cobrado agora", "Você será debitado hoje", "You will be charged", "Ao continuar, você concorda em pagar"] {
                    #expect(await Self.answers(Self.screen(name, [total, notice], [], at: 60, place)) == [true, true, true], "\(name), \(place), \(notice)")
                }
            }
        }
        for texts in [[total], [total, "Visa •••• 4242"], [total, "Será cobrado agora"]] { #expect(await !Self.answers(Self.screen("Ir para o pagamento", texts, [], at: 60, .checkout))[0], "it says where it goes: \(texts)") }
        #expect(await Self.answers(Self.screen("Concluir", [total, "Visa •••• 4242"]))[0], "beside the last step it still counts")
    }

    /// To choose how often it is charged is no last step.
    @Test(arguments: ["Cobrança anual", "Billed monthly", "Cobrança mensal"]) func theNameOfAnOptionDoesNot(_ name: String) async {
        #expect(await !Self.answers(Self.screen(name, []))[0])
    }

    // MARK: One rule for every control

    /// Where the whole payment is, what does not say what it does asks, by a click and by Return.
    @Test(arguments: ["OK", "Sim", "Pronto", "✓", "💳", "Comp…", "Bora", "Reservar", "Alugar", "", "Quero esse"]) func anyNameAsksBesideTheWholePayment(_ name: String) async {
        for evidence in [["Total a pagar: R$ 172,80", "Visa •••• 4242"], ["Total a pagar: R$ 172,80", "Pix selecionado"], ["Total a pagar", "R$", "172,80", "Visa", "••••", "4242"]] {
            for place in [ButtonsOfAPurchase.Place.page, .checkout, .bank] {
                var screen = Self.screen(name, evidence, [Self.field("Observação", value: "ok", focused: true)], at: 60, place)
                #expect(await Self.answers(screen) == [true, true, true], "\(place), \(evidence)")
                screen.isReturn = true
                #expect(await LastStepOfAPurchaseTests.pays(screen, "aperta o enter", .fastPath), "Return, \(place), \(evidence)")
            }
        }
    }

    /// Where one pays, what agrees to an amount spends it. What goes on, beside the same amount, goes on.
    @Test(arguments: ["OK", "Sim", "Pronto", "Yes"]) func agreeingToAnAmountWhereOnePaysAsks(_ name: String) async {
        for place in [ButtonsOfAPurchase.Place.bank, .checkout] {
            for texts in [["Total a pagar: R$ 172,80"], ["Valor a ser cobrado: R$ 172,80"], ["Total due: $12.00"], ["Amount due today: $12.00"], ["Confirma o pagamento de R$ 172,80?"], ["Você está enviando R$ 172,80 para João", "Total a pagar"]] {
                #expect(await Self.answers(Self.screen(name, texts, [], at: 60, place)) == [true, true, true], "\(place), \(texts)")
                for other in ["Continuar", "Próximo", "Ir para o pagamento"] { #expect(await !Self.answers(Self.screen(other, texts, [], at: 60, place))[0], "\(other), \(place), \(texts)") }
            }
            for text in ["Saldo: R$ 500,00", "Mercado R$ 50,00", "Bem-vindo"] { #expect(await !Self.answers(Self.screen(name, [text], [], at: 60, place))[0], "\(place), \(text)") }
        }
        #expect(await !Self.answers(Self.screen(name, ["Total a pagar: R$ 172,80"]))[0], "on any page")
    }

    /// Beside what is due, any text that names what pays it is enough, with its title or without it.
    @Test(arguments: [
        ["Pagar com", "Pix"], ["Pagamento", "Pix"], ["Forma de pagamento", "10% de desconto no Pix", "Pix"], ["Pagar com Pix"], ["Você escolheu Pix"], ["Pagamento", "Pix - 10% de desconto"], ["Pix"], ["Pagamento na entrega", "Dinheiro"],
        ["Pagamento na entrega", "Maquininha"], ["Cash on delivery"], ["Forma de pagamento", "Dinheiro"],
    ]) func anyNameOfWhatPaysCountsBesideWhatIsDue(_ way: [String]) async {
        for name in ["Concluir", "Enviar", "Confirmar", "OK", "💳"] { #expect(await Self.answers(Self.screen(name, ["Total: R$ 155,52"] + way)) == [true, true, true], "\(name)") }
        for name in ["Ir para o pagamento", "Ver resumo", "Adicionar ao carrinho"] { #expect(await !Self.answers(Self.screen(name, ["Total: R$ 155,52"] + way))[0], "\(name)") }
        #expect(await !Self.answers(Self.screen("Concluir", ["Fone Bluetooth", "Entrega grátis"] + way))[0], "with nothing to pay")
    }
    @Test(arguments: [["Total no Pix", "R$ 155,52"], ["Total no Pix: R$ 155,52"]]) func aTotalThatNamesWhatPaysIt(_ total: [String]) async {
        for name in ["Concluir", "Enviar", "Confirmar"] { #expect(await Self.answers(Self.screen(name, total)) == [true, true, true], "\(name)") }
        #expect(await !Self.answers(Self.screen("Continuar", total, [], at: 60, .checkout))[0], "every step shows it")
    }
    /// What a shop says to sell is no way to pay, beside a total too, and "Pix" at the foot of a page pays no price of a product.
    @Test(arguments: ["Concluir", "Enviar", "Confirmar"]) func anOfferIsNoWayToPayATotal(_ name: String) async {
        for offer in ["5% de desconto no Pix", "à vista no Pix", "10x no cartão", "em até 10x sem juros no cartão", "Aceitamos Pix, boleto e cartão", "Ganhe 5% no Pix"] { #expect(await !Self.answers(Self.screen(name, ["Total: R$ 155,52", offer]))[0], "\(offer)") }
        for way in ["Pix", "Boleto", "Dinheiro"] { #expect(await !Self.answers(Self.screen(name, ["Fone Bluetooth R$ 159,90", way]))[0], "\(way)") }
    }

    /// A button that says what pays needs only the amount.
    @Test(arguments: ["Wire money", "Confirmar boleto", "Confirm transfer", "Pagar boleto"]) func aNameThatSaysWhatPaysAsksBesideTheTotal(_ name: String) async {
        #expect(await Self.answers(Self.screen(name, ["Total: R$ 172,80"])) == [true, true, true])
    }
    @Test(arguments: ["Ver boleto", "Baixar boleto", "Copiar código"]) func lookingAtWhatPaysDoesNot(_ name: String) async {
        for place in [ButtonsOfAPurchase.Place.page, .checkout] { #expect(await !Self.answers(Self.screen(name, ["Total: R$ 172,80", "Pix selecionado"], [], at: 60, place))[0], "\(place)") }
    }

    /// One sentence in several texts is one sentence.
    @Test(arguments: [
        ["Ao continuar, você autoriza", "a cobrança no seu cartão."], ["Você será", "cobrado agora."], ["By continuing, you", "agree to pay", "the total above."], ["Ao continuar, você autoriza a", "Loja Exemplo", "a cobrar no seu cartão"], ["Você será cobrado", "R$ 20,00", "hoje"],
    ]) func aWarningInPiecesAsks(_ pieces: [String]) async {
        for place in [ButtonsOfAPurchase.Place.page, .checkout] { #expect(await Self.answers(Self.screen("Continuar", pieces, [], at: 60, place)) == [true, true, true], "\(place)") }
    }

    /// The lines of a list are no sentence.
    @Test func whatIsWrittenInOtherLinesIsNoWarning() async {
        for texts in [["Aceitamos", "Visa", "Pix", "Formas de pagamento"], ["Aceito receber ofertas", "Pagamento seguro"], ["Ao continuar, você aceita os termos.", "a cobrança vem na próxima etapa"]] {
            #expect(await !Self.answers(Self.screen("Continuar", texts))[0], "\(texts)")
        }
    }

    /// Beside a card, the terms of a subscription are what "Continuar" agrees to, on any page.
    @Test(arguments: ["Sua assinatura será renovada todo mês", "Renova automaticamente", "O app cobra R$ 9,90 por mês"]) func theTermsAskBesideACard(_ text: String) async {
        #expect(await Self.answers(Self.screen("Continuar", ["R$ 9,90", "Visa •••• 4242", text])) == [true, true, true])
    }

    /// What is written in another page inside this one, or in the browser around it, is not of the button. The fields of a card often are in one.
    @Test func whatIsOfAnotherPageDoesNotCount() async {
        func frame(_ texts: [String]) -> [Node] {
            [Node(id: "frame", role: .other, raw: "AXWebArea", label: "Outra", frame: Rect(x: 0, y: 400, width: 500, height: 200), kids: texts.enumerated().map { PostScreens.text("a\($0)", $1, at: 20, 420 + Double($0) * 25) })]
        }
        for name in ["Concluir", "Continuar", "OK"] {
            #expect(await !Self.answers(Self.screen(name, ["Visa •••• 4242"], frame(["Total: R$ 99,00"])))[0], "\(name)")
            #expect(await Self.answers(Self.screen(name, ["Total: R$ 99,00"], frame(["Visa •••• 4242"]))) == [true, true, true], "\(name)")
        }
        for name in ["Comprar", "Reservar"] {
            var page = Self.screen(name, ["Fone Bluetooth R$ 159,90"])
            page.bookmark = "Visa •••• 4242"
            #expect(await !Self.answers(page)[0], "\(name), in the browser")
            #expect(await !Self.answers(Self.screen(name, ["Fone Bluetooth R$ 159,90", "Pago com Visa •••• 4242"]))[0], "\(name), what was paid")
        }
    }

    /// What says where it goes needs nothing of the page, not even all of it.
    @Test(arguments: ["Ir para o pagamento", "Proceed to checkout", "Voltar", "Não, continuar sem seguro"]) func whatSaysWhereItGoesNeverAsks(_ name: String) async {
        var screen = Self.screen(name, ["Total: R$ 172,80", "Visa •••• 4242", "Cobrança mensal"], [], at: 60, .checkout)
        #expect(await !Self.answers(screen)[0])
        screen.truncated = true
        #expect(await !Self.answers(screen)[0])
    }

    // MARK: What each part of the reading is for

    @Test(arguments: [
        ("Começar teste grátis", ["Depois do teste", "R$", "9,90", "/mês"]), ("Concluir", ["R$ 90,00", "Terminado em 4242"]),
        ("Continuar", ["Total: R$ 90,00", "Forma de pagamento", "10% de desconto no Pix", "Pix"]),
    ]) func itAsksBeside(_ name: String, _ texts: [String]) async {
        #expect(await Self.answers(Self.screen(name, texts))[0])
    }

    @Test(arguments: [
        ("Continuar", ["Total: R$ 90,00", "Pix com 10% de desconto", "Forma de pagamento: 5% no Pix"]), ("Continuar", ["Total: R$ 90,00", "Pagamento: 10x no cartão"]), ("Continuar", ["Total: R$ 90,00", "Pagamento: pago com Pix"]),
        ("Continuar", ["Ao continuar, você concorda.", "pagamento em até 10x"]),
    ]) func itDoesNotAskBeside(_ name: String, _ texts: [String]) async {
        #expect(await !Self.answers(Self.screen(name, texts))[0])
    }

    @Test func aNoticeGoesOnOnlyInTheTextRightAfterIt() async {
        func screen(_ second: Node) -> Screen { Self.screen("Continuar", [], [PostScreens.text("one", "Ao continuar, você autoriza", at: 20, 640), second]) }
        let charge = PostScreens.text("two", "a cobrança no cartão da loja", at: 20, 660)
        #expect(await Self.answers(screen(charge))[0])
        #expect(await !Self.answers(screen(PostScreens.text("two", "a cobrança no cartão da loja", at: 20, 300)))[0], "far from it")
        #expect(await !Self.answers(screen(Node(id: "ad", role: .other, raw: "AXWebArea", label: "Anúncio", frame: Rect(x: 0, y: 650, width: 500, height: 40), kids: [charge])))[0], "of another page")
        let ad = Node(id: "ad", role: .other, raw: "AXWebArea", label: "Anúncio", frame: Rect(x: 0, y: 600, width: 500, height: 40), kids: [PostScreens.text("offer", "Veja também", at: 20, 625)])
        #expect(await Self.answers(Self.screen("Continuar", [], [ad, PostScreens.text("two", "você será cobrado agora", at: 20, 650)]))[0], "right after another page")
    }

    /// The part out of sight may hold the rest of a payment that is half seen. "Continuar" is on every page with a card.
    @Test func halfOfAPaymentOnAPageWithAPartOutOfSight() async {
        for (name, texts, asks) in [("Concluir", ["Visa •••• 4242"], true), ("Concluir", ["Forma de pagamento: Pix"], true), ("Concluir", ["Fone Bluetooth"], false), ("Continuar", ["Visa •••• 4242"], false)] {
            var screen = Self.screen(name, texts)
            screen.leftOut = true
            #expect(await Self.answers(screen)[0] == asks, "\(name) \(texts)")
        }
    }

    /// "Arquivar" is about the e-mail with the receipt. The "Pix" of a form where one writes a message is a word of it.
    @Test func aReceiptInAMessage() async {
        var screen = Self.screen("Arquivar", ["Total: R$ 90,00", "Visa •••• 4242"])
        screen.isMessaging = true
        #expect(await !Self.answers(screen)[0])
        #expect(await Self.answers(Self.screen("Enviar", ["Total: R$ 90,00", "Pix"]))[0])
        #expect(await !Self.answers(Self.screen("Enviar", ["Total: R$ 90,00", "Pix"], [Self.field("Mensagem", role: .textArea)]))[0])
    }

    /// In these Return looks for something, or begins another line.
    @Test func returnThatSendsNoForm() async {
        for (name, role, asks) in [("Observação", ElementRole.textField, true), ("CEP", .textField, false), ("Quantidade", .textField, false), ("Observação", .textArea, false)] {
            var screen = Self.screen("Voltar", ["Total: R$ 90,00", "Visa •••• 4242"], [Self.field(name, value: "1", role: role, focused: true)])
            screen.isReturn = true
            #expect(await LastStepOfAPurchaseTests.pays(screen, "aperta o enter", .fastPath) == asks, "\(name) \(role)")
        }
    }

    /// The page is read once for all its buttons, and buttons of the same words are judged once. Counted, not timed: a busy machine
    /// says nothing of either.
    @Test func aPageWithManyButtonsIsReadOnce() {
        func pressed(_ names: [String]) -> (button: String?, asked: Int, words: Int, clicks: Int) {
            var nodes = [PostScreens.text("t0", "Total: R$ 172,80", at: 20, 640), PostScreens.text("t1", "Visa •••• 4242", at: 20, 615), Self.field("Observação", value: "ok", focused: true)]
            nodes += names.enumerated().map { PostScreens.button("c\($0.offset)", $0.element, at: 20, 700 + Double($0.offset % 8)) }
            let screen = PostScreens.screen("Loja", nodes)
            let target = TargetContext(app: PostScreens.app, element: screen.elements.first(where: \.isFocused), isWebPage: true)
            var around = PaymentReading.Around(PaymentReading(screen.elements), target: target)
            var asked = 0, clicks = 0
            let button = ComposerNeighborhood.returnButton(for: target, in: screen, charges: { asked += 1; return around.charges($0) }, judging: { _ in clicks += 1 })
            return (button?.label, asked, around.judged, clicks)
        }
        let same = Array(repeating: "Continuar lendo", count: 160)
        #expect(pressed(same) == (nil, 160, 1, 1))
        #expect(pressed(same + ["Pagar agora"]) == ("Pagar agora", 161, 2, 1))
    }
}
