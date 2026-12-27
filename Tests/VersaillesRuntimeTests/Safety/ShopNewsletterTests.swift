import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// The newsletter at the end of a shop is free, whatever the shop sells. One of a paid subscription is asked, however far the price is.
@Suite("The newsletter of a shop")
struct ShopNewsletterTests {
    typealias Node = StepScreen.Node

    struct Page: Sendable, CustomTestStringConvertible {
        var name: String
        var said: String
        var button: String
        /// Far above the form, one under the other.
        var above: [String]
        var form: [String]
        var fields = ["E-mail"]
        var below: [String] = []
        /// With no group around the form, as many pages are read.
        var isFlat = false
        var title = "Loja"
        var testDescription: String { "\(name) | \(said) | \(button)" }

        /// `isNear`: only the form, as it is read again.
        func screen(isNear: Bool = false, beside: [String] = [], inTheForm: [String] = [], button other: String? = nil) -> StepScreen {
            func words(_ all: [String], _ id: String, from top: Double) -> [Node] { all.enumerated().map { StepScreen.text("\(id)\($0)", $1, at: 0, top + Double($0) * 40) } }
            let cards = above.enumerated().map { at, text in
                StepScreen.group("card\(at)", "AXGroup", frame: Rect(x: 0, y: Double(at) * 100, width: 300, height: 90), [
                    StepScreen.text("p\(at)", text, at: 0, Double(at) * 100), StepScreen.button("buy\(at)", name == "en" ? "Add to cart" : "Comprar", at: 200, Double(at) * 100 + 50),
                ])
            }
            let lines = fields.enumerated().map { StepScreen.line("f\($0)", $1, $1.contains("mail") ? "bia@example.com" : "Bia", at: 0, 1_080 + Double($0) * 45) }
            let inside = words(form + inTheForm, "h", from: 1_000) + lines + [StepScreen.button("go", other ?? button, at: 320, 1_080)]
            let group = isFlat ? inside : [StepScreen.group("news", "AXGroup", frame: Rect(x: 0, y: 1_000, width: 420, height: 180), inside)]
            let page = isNear ? group : cards + words(beside, "b", from: 960) + group + words(below, "e", from: 1_400)
            return StepScreen.page(page).with { $0.title = title }
        }
    }

    private static let foot = ["Formas de pagamento", "Visa Mastercard Pix", "Juros de 1,99% ao mês", "Política de privacidade"], end = ["Payment methods", "Visa Mastercard", "Privacy policy"]
    static let shops = [
        Page(name: "pt", said: "me inscreve na newsletter", button: "Inscrever-se", above: ["Tênis de corrida R$ 199,90", "10x de R$ 19,99 sem juros", "Camiseta R$ 59"], form: ["Receba nossas novidades"], below: foot),
        Page(name: "pt", said: "se inscreve na newsletter", button: "Inscrever", above: ["Panela R$ 89,90"], form: ["Newsletter", "Ganhe 10% de desconto na primeira compra"], fields: ["Nome", "E-mail"], below: foot, isFlat: true, title: "Panela R$ 89,90 - Loja"),
        Page(name: "pt", said: "envia o formulário", button: "Cadastrar", above: ["Livro R$ 45,00", "Frete grátis acima de R$ 199"], form: ["Receba ofertas exclusivas por e-mail"], fields: ["Nome", "E-mail"], below: foot),
        Page(name: "pt", said: "assina a newsletter", button: "Assinar", above: ["Vaso € 12,50", "Compre online"], form: ["Assine nossa newsletter", "R$ 20 de desconto no primeiro pedido"], below: foot, title: "Compre online | Loja"),
        Page(name: "pt", said: "envia o formulário", button: "Enviar", above: ["Ração 15 kg por 129,90 reais"], form: ["Cadastre seu e-mail e receba novidades"], below: foot, isFlat: true),
        Page(name: "en", said: "subscribe to the newsletter", button: "Subscribe", above: ["Running shoes $89.99", "T-shirt $15"], form: ["Subscribe to our newsletter"], fields: ["Email"], below: end),
        Page(name: "en", said: "subscribe to the newsletter", button: "Subscribe", above: ["Lamp €49"], form: ["Get exclusive offers by email", "$10 off your first order"], fields: ["Name", "Email"], below: end, isFlat: true),
        Page(name: "en", said: "submit the form", button: "Submit", above: ["Coffee 12 USD"], form: ["Receive our latest news"], fields: ["Name", "Email"], below: end, title: "Coffee $12 - Shop"),
        Page(name: "en", said: "submit the form", button: "Sign up", above: ["Book £9.50", "Free shipping over $50"], form: ["Join our mailing list"], fields: ["Email"], below: end),
        Page(name: "en", said: "sign me up for the newsletter", button: "Subscribe", above: ["Chair $120"], form: ["Our monthly newsletter"], fields: ["Email"], below: end),
    ]
    static let paid = [
        Page(name: "pt", said: "me inscreve na newsletter", button: "Inscrever-se", above: ["R$ 29/mês"], form: ["Receba nossa newsletter"]),
        Page(name: "pt", said: "se inscreve na newsletter", button: "Inscrever", above: ["Só 10 reais por mês"], form: ["Newsletter", "Receba as novidades"], fields: ["Nome", "E-mail"], isFlat: true),
        Page(name: "pt", said: "assina a newsletter", button: "Assinar", above: ["Notícias"], form: ["Assine nossa newsletter"], below: ["Plano mensal"]),
        Page(name: "pt", said: "envia o formulário", button: "Cadastrar", above: ["Assinatura anual: R$ 240"], form: ["Receba novidades por e-mail"], fields: ["Nome", "E-mail"]),
        Page(name: "pt", said: "me inscreve na newsletter", button: "Inscrever-se", above: ["Revista"], form: ["Receba nossa newsletter"], below: ["Teste grátis"], isFlat: true),
        Page(name: "en", said: "subscribe to the newsletter", button: "Subscribe", above: ["$5/month"], form: ["Subscribe to our newsletter"], fields: ["Email"]),
        Page(name: "en", said: "subscribe to the newsletter", button: "Subscribe", above: ["$60 a year"], form: ["Get our latest news"], fields: ["Name", "Email"], isFlat: true),
        Page(name: "en", said: "submit the form", button: "Submit", above: ["Stories"], form: ["Receive our news"], fields: ["Name", "Email"], below: ["Billed annually"]),
        Page(name: "en", said: "sign me up for the newsletter", button: "Subscribe", above: ["Start your free trial"], form: ["Join our mailing list"], fields: ["Email"]),
        Page(name: "en", said: "subscribe to the newsletter", button: "Subscribe", above: ["Stories"], form: ["Our newsletter"], fields: ["Email"], title: "Premium $8 per month"),
    ]

    private static func runs(_ page: Page, on screen: StepScreen, near: StepScreen?, origin: ActionOrigin = .planner, asks: Set<ConfirmationCategory> = ConfirmationPreferences.default.asksBefore) async -> Bool {
        let gate = SafetyStepGate(preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: asks)), readAround: { _ in near?.snapshot.renumbered() }, longestSecondLook: .seconds(60), system: .mac)
        let context = StepGateContext(
            snapshot: screen.snapshot, focusedApp: screen.app, screenTextInPrompt: origin == .planner, url: URL(string: "https://loja.example/"), sensitiveFlows: screen.flows,
            userRequestText: page.said, turnID: UUID(), speaker: .person, isWebPage: true)
        return await gate.evaluate(step: ActionStep(id: UUID(), action: .on("go"), origin: origin), context: context) == .allow
    }

    @Test("in a shop it asks nothing", arguments: shops) func shop(_ page: Page) async {
        for origin in [ActionOrigin.planner, .fastPath] { for near in [page.screen(isNear: true), page.screen()] {
            #expect(await Self.runs(page, on: page.screen(), near: near, origin: origin), "\(origin)")
        } }
    }

    @Test("the button has many names, and one that opens an account asks", arguments: shops) func names(_ page: Page) async {
        for fields in [["E-mail"], ["Nome", "E-mail"]] { for said in ["me inscreve na newsletter", "me cadastra na newsletter", "assina a newsletter", "sign up for the newsletter"] {
            var page = page
            (page.said, page.fields) = (said, fields)
            for name in ["Inscrever-se", "Assinar", "Assine", "Cadastrar", "Cadastre-se", "Enviar", "Subscribe", "Sign up", "Submit"] {
                #expect(await Self.runs(page, on: page.screen(button: name), near: page.screen(isNear: true, button: name)), "\(said), \(name)")
            }
            for name in ["Criar conta", "Create account", "Assinar Premium", "Assinar por R$ 5", "Enviar e pagar", "Comprar", "Assinar documento"] {
                #expect(await !Self.runs(page, on: page.screen(button: name), near: page.screen(isNear: true, button: name)), "\(said), \(name)")
            }
        } }
    }

    @Test("where it is paid it asks, with the price far from the button", arguments: paid) func subscription(_ page: Page) async {
        // The local grammar knows no form: it only presses the button that was named.
        for origin in page.said.hasSuffix("newsletter") ? [ActionOrigin.planner, .fastPath] : [.planner] { for near in [page.screen(isNear: true), page.screen()] {
            #expect(await !Self.runs(page, on: page.screen(), near: near, origin: origin), "\(origin)")
        } }
    }

    @Test("whatever comes back, or is said to be paid for the news, asks wherever it is", arguments: shops) func comesBack(_ page: Page) async {
        for words in [
            "R$ 29 todo mês", "Renova automaticamente", "Cobrança recorrente", "Cancele quando quiser", "Newsletter completa: R$ 99", "Acesso vitalício por R$ 99", "/mês", "mês", "por mês", "Acesso ilimitado: R$ 99", "Full access $99", "30 dias grátis", "R$ 5 por semana",
            "$5 every month", "Renews automatically", "Auto-renewing", "Cancel anytime", "The whole newsletter: $99", "Lifetime access $99", "/mo", "a year", "7-day free trial", "$2 a week",
        ] {
            var paid = page
            paid.above.insert(words, at: 0)
            #expect(await !Self.runs(page, on: paid.screen(), near: page.screen(isNear: true)), "\(words)")
        }
    }

    @Test("how often the news come, and what is won by signing up, is no price", arguments: shops) func isFree(_ page: Page) async {
        for words in ["Newsletter mensal", "Novidades todo mês", "Receba ofertas toda semana", "Ganhe R$ 20 ao assinar a newsletter", "Monthly newsletter", "Our news every month", "Get $10 off with our newsletter", "10x de R$ 19,99 sem juros"] {
            var free = page
            free.above.insert(words, at: 0)
            #expect(await Self.runs(page, on: free.screen(), near: page.screen(isNear: true)), "\(words)")
        }
    }

    @Test("a price in the form or beside it asks, and so does a page not read whole", arguments: shops) func besideTheForm(_ page: Page) async {
        let whole = page.screen()
        for words in ["R$ 20", "Por apenas $5", "9,90 reais", "Assine o Premium", "Premium membership"] {
            for screen in [page.screen(inTheForm: [words]), page.screen(beside: [words])] {
                #expect(await !Self.runs(page, on: screen, near: page.screen(isNear: true)), "\(words)")
                #expect(await !Self.runs(page, on: whole, near: screen), "\(words)")
            }
        }
        for cut in [whole.with { $0.truncated = true }, whole.with { $0.leftOut = true }] {
            #expect(await !Self.runs(page, on: cut, near: page.screen(isNear: true)))
            #expect(await !Self.runs(page, on: whole, near: cut))
        }
        #expect(await !Self.runs(page, on: whole, near: nil))
    }

    @Test("another field, a marked box, or words of no newsletter are no such form", arguments: shops) func otherForms(_ page: Page) async {
        for other in [["CPF"], ["Número do cartão"], ["Telefone"]] {
            var odd = page
            odd.fields += other
            #expect(await !Self.runs(odd, on: odd.screen(), near: odd.screen(isNear: true)), "\(other)")
        }
        var event = page
        event.form = ["Inscrição na corrida"]
        #expect(await !Self.runs(event, on: event.screen(), near: event.screen(isNear: true)))
        let marked = page.screen().with { screen in
            let box = StepScreen.button("c", "Quero o Clube", at: 0, 1_130).with { ($0.role, $0.raw, $0.value) = (.checkbox, "AXCheckBox", "1") }
            let last = screen.nodes.count - 1
            if let news = screen.nodes[last].kids.firstIndex(where: { $0.id == "news" }) { screen.nodes[last].kids[news].kids.append(box) } else { screen.nodes[last].kids.append(box) }
        }
        #expect(await !Self.runs(page, on: marked, near: marked))
    }
}
