import Foundation
import Testing
import VersaillesCore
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
        return [await LastStepOfAPurchaseTests.asks(screen, said, .fastPath, before: before), await LastStepOfAPurchaseTests.asks(screen, said, before: before),
                await LastStepOfAPurchaseTests.asks(screen, buy, before: before)]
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
    static let going = ["Continuar", "Avançar", "Próximo", "Next", "Continue", "Prosseguir", "Seguir em frente", "Ir para o pagamento", "Proceed to checkout", "Adicionar ao carrinho", "Add to cart", "Ver carrinho", "Escolher frete"]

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
            #expect(await Self.answers(screen, before: Self.off) == Self.answers(unasked, before: Self.off), "the line off: \(texts)")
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
        #expect(await !Self.answers(Self.screen(name, ["Total: R$ 89,90", "Pago com", "Visa •••• 4242"]))[0], "in pieces")
        #expect(await Self.answers(Self.screen(name, ["Total: R$ 89,90", "Forma de pagamento", "Pix"])) == [true, true, true], "its name and which one, in pieces")
        #expect(await Self.answers(Self.screen(name, ["Total: R$ 89,90", "Pago com Pix", "Visa •••• 4242"])) == [true, true, true], "a card that is there too")
    }

    // MARK: What does not say that it ends something, where one pays

    @Test(arguments: ["", "→", "›", "✓"]) func aButtonWithNoNameOrAnArrowAsksWhereOnePays(_ name: String) async {
        let texts = ["Total", "R$", "172,80", "Visa •••• 4242"]
        for place in [ButtonsOfAPurchase.Place.checkout, .bank] { #expect(await Self.answers(Self.screen(name, texts, [], at: 60, place)) == [true, true, true], "\(place)") }
        #expect(await !Self.answers(Self.screen(name, texts))[0], "on any page")
        if !name.isEmpty { #expect(await !Self.answers(Self.screen(name, ["Total: R$ 172,80", "Renovação automática"], [], at: 60, .checkout))[0], "with nothing to pay with") }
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
        #expect(await !Self.answers(Self.screen("Concluir", ["Total: R$ 172,80"], [], at: 60, .checkout, role: role))[0], "with nothing to pay with")
    }

    // MARK: The question

    /// "Concluir" that pays is "Pagar" by another name: what decides which answers approve it is the same.
    @Test(arguments: ["Concluir", "Enviar", "Finish", "Continuar", "Jetzt kaufen"]) func itsQuestionIsTheOneOfPaying(_ name: String) async {
        func question(_ name: String) async -> (evaluation: SafetyEvaluation, terms: [String])? {
            let nodes = ["Total: R$ 172,80", "Visa •••• 4242", "Você será cobrado agora"].enumerated().map { PostScreens.text("t\($0)", $1, at: 20, 600 + Double($0) * 25) } + [PostScreens.button("b", name, at: 20, 700)]
            let context = StepGateContext(
                snapshot: PostScreens.screen("Loja", nodes), focusedApp: PostScreens.app, screenTextInPrompt: false, url: URL(string: "https://loja.example/fone"),
                userRequestText: "clica em \(name)", turnID: UUID(), speaker: .person, isWebPage: true)
            let gate = SafetyStepGate(taintTracker: TaintTracker(), preferencesStore: InMemoryConfirmationPreferencesStore(.default))
            guard case let .confirm(_, found?, _, terms) = await gate.evaluate(step: LoopTestFixtures.step(.performElementAction(ElementID(rawValue: "1/b"), name: "AXPress"), origin: .fastPath), context: context) else { return nil }
            var evaluation = found
            evaluation.summary = found.summary.replacingOccurrences(of: name, with: "X")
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
            let gate = SafetyStepGate(taintTracker: TaintTracker(), preferencesStore: InMemoryConfirmationPreferencesStore(.default))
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

    @Test(arguments: going) func whatGoesOnDoesNot(_ name: String) async {
        for texts in [["Total: R$ 172,80", "Visa •••• 4242"], ["R$ 172,80", "Forma de pagamento: Pix"]] { #expect(await !Self.answers(Self.screen(name, texts))[0], "\(texts)") }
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
            cut.again = ["Boleto"]
            #expect(await Self.answers(cut)[0])
            // The fields of a card are a page of their own, that nobody reads.
            let frame = Node(id: "frame", role: .other, raw: "AXWebArea", frame: Rect(x: 20, y: 600, width: 400, height: 90))
            #expect(await Self.answers(Self.screen(name, ["Total: R$ 172,80"], [frame]))[0])
        }
    }

    /// "Aperta o enter" in the field of that form presses the same button.
    @Test(arguments: ["Concluir", "Finalizar", "Confirmar", "Enviar", "Submit"]) func returnPressesIt(_ name: String) async {
        func asks(_ texts: [String], on name: String = name, before: Set<ConfirmationCategory> = ConfirmationPreferences.default.asksBefore) async -> Bool {
            let nodes = texts.enumerated().map { PostScreens.text("t\($0)", $1, at: 20, 500 + Double($0) * 25) } + [Self.field("Observação", value: "ok", focused: true), PostScreens.button("b", name, at: 20, 700)]
            let context = StepGateContext(
                snapshot: PostScreens.screen("Loja", nodes), focusedApp: PostScreens.app, screenTextInPrompt: false, url: URL(string: "https://loja.example/fone"),
                userRequestText: "aperta o enter", turnID: UUID(), speaker: .person, isWebPage: true)
            let gate = SafetyStepGate(taintTracker: TaintTracker(), preferencesStore: InMemoryConfirmationPreferencesStore(.init(asksBefore: before)))
            return await gate.evaluate(step: LoopTestFixtures.step(Action(line: "press return")!, origin: .fastPath), context: context) != StepGateDecision.allow
        }
        #expect(await asks(["Total: R$ 172,80", "Visa •••• 4242"]))
        #expect(await asks(["Total: R$ 172,80", "Visa •••• 4242"], before: Self.off) == asks([], before: Self.off))
        #expect(await asks(["Total: R$ 172,80"]) == asks([]))
        #expect(await asks(["Total: R$ 172,80", "Visa •••• 4242"], on: "") == asks([], on: ""), "a button with no name, on any page")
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
        "A cobrança acontece hoje", "Pagamento único de R$ 49,90", "O valor sai do seu saldo", "Grátis por 7 dias, depois R$ 9,90/mês", "Após 7 dias, R$ 9,90 por mês", "Mensalidade de R$ 29", "O app cobra R$ 9,90 por mês",
        "Ao prosseguir, você finaliza a compra", "Sua assinatura começa hoje", "Isso custa R$ 5", "Then $9.99/month", "After trial, $9.99/mo", "A fee of $5 will apply", "One-time payment of $5", "This will cost $5",
        "Your default card will be used", "This will place your order", "You're about to pay $5", "We'll take payment today",
        "A cobrança é feita agora", "Será descontado do seu saldo", "O pagamento será processado ao confirmar", "Ao confirmar, sua assinatura começa e a cobrança é mensal", "Payment will be taken from your account",
    ]
    @Test(arguments: warnings) func aWarningAsksBesideContinue(_ notice: String) async {
        #expect(await Self.answers(Self.screen("Continuar", [notice])) == [true, true, true])
    }

    /// What the terms say: beside "Continuar", and only where one pays.
    static let terms = [
        "Cobrança no cartão final 4242", "R$ 29,90 por mês, renovação automática", "Your subscription renews automatically at $9.99/month",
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
        for name in ["Continuar", "Próximo", "Next", "OK", "Ir para o pagamento"] {
            for place in [ButtonsOfAPurchase.Place.page, .checkout] {
                for texts in [[total], [total, "Visa •••• 4242"]] { #expect(await !Self.answers(Self.screen(name, texts, [], at: 60, place))[0], "\(name), \(place), \(texts)") }
                for notice in ["Será cobrado agora", "Você será debitado hoje", "You will be charged", "Ao continuar, você concorda em pagar"] {
                    #expect(await Self.answers(Self.screen(name, [total, notice], [], at: 60, place)) == [true, true, true], "\(name), \(place), \(notice)")
                }
            }
        }
        #expect(await Self.answers(Self.screen("Concluir", [total, "Visa •••• 4242"]))[0], "beside the last step it still counts")
    }

    /// To choose how often it is charged is no last step.
    @Test(arguments: ["Cobrança anual", "Billed monthly", "Cobrança mensal"]) func theNameOfAnOptionDoesNot(_ name: String) async {
        #expect(await !Self.answers(Self.screen(name, []))[0])
    }
}
