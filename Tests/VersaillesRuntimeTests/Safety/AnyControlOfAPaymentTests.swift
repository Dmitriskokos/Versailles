import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// "Comprar ou pagar" by one rule: where a page may charge, every control asks but those that say that they are not the last step. Screens are drawn
/// at random, always the same ones, and each answer is compared with that rule written in a few lines (`Drawn.asks`).
@Suite("Buy or pay: any control of any page")
struct AnyControlOfAPaymentTests {
    typealias Node = PostScreens.Node

    /// What is written on the page, whole and in pieces.
    enum Evidence: String, CaseIterable, Sendable {
        case nothing, product, balance, statement, total, card, totalAndCard, totalAndPix, totalAndField, totalAndCash, totalAndLogo, totalAndOffer, totalPaid, warning, renewalAndCard, news

        func texts(inPieces: Bool) -> [String] {
            let total = inPieces ? ["Total", "R$", "172,80"] : ["Total: R$ 172,80"], card = inPieces ? ["Visa", "••••", "4242"] : ["Visa •••• 4242"]
            return switch self {
            case .nothing: ["Bem-vindo"]
            case .product: (inPieces ? ["Fone Bluetooth", "R$", "159,90"] : ["Fone Bluetooth R$ 159,90"]) + ["10x no cartão"]
            case .balance: inPieces ? ["Saldo", "R$ 500,00"] : ["Saldo: R$ 500,00"]
            case .statement: inPieces ? ["Mercado", "R$ 50,00", "Padaria", "R$ 8,00"] : ["Mercado R$ 50,00", "Padaria R$ 8,00"]
            case .total, .totalAndField: total
            case .card: card
            case .totalAndCard: total + card
            case .totalAndPix: total + (inPieces ? ["Forma de pagamento", "Pix"] : ["Forma de pagamento: Pix"])
            case .totalAndCash: total + (inPieces ? ["Pagamento na entrega", "Dinheiro"] : ["Pagamento na entrega em dinheiro"])
            case .totalAndLogo: total + ["Pix"]
            case .totalAndOffer: total + ["à vista no Pix"]
            case .totalPaid: total + (inPieces ? ["Pago com"] + card : ["Pago com Visa •••• 4242"])
            case .warning: inPieces ? ["Ao continuar, você autoriza", "a cobrança no seu cartão."] : ["Ao continuar, você autoriza a cobrança no seu cartão."]
            case .renewalAndCard: card + (inPieces ? ["Sua assinatura será", "renovada todo mês"] : ["Sua assinatura será renovada todo mês"])
            case .news: inPieces ? ["O app cobra", "R$ 9,90 por mês"] : ["O app cobra R$ 9,90 por mês"]
            }
        }
        var hasATotal: Bool { rawValue.hasPrefix("total") }
        var hasAPrice: Bool { hasATotal || [.product, .statement, .news].contains(self) }
        /// The end of a card, or its field, which a page inside the page may have too.
        var hasACard: Bool { [.card, .totalAndCard, .totalAndField, .renewalAndCard].contains(self) }
    }
    enum Place: String, CaseIterable, Sendable { case form, anotherFrame, browserBar }
    enum Site: String, CaseIterable, Sendable { case page, checkout, bank }
    enum Control: String, CaseIterable, Sendable { case button, link, enter, text, tab, radio, checkbox, field }
    /// What the name says.
    enum Name: String, CaseIterable, Sendable {
        case clear, nextStep, yes, buys, spends, last, other, empty, cut, icon

        var names: [String] {
            switch self {
            case .clear: ["Voltar", "Editar", "Ver resumo", "Ir para o pagamento", "Adicionar ao carrinho", "Aplicar cupom", "Continuar comprando", "Alterar forma de pagamento", "Ver detalhes do ped…", "Cancelar", "+", "←",
                          "Back", "Edit", "View details", "Proceed to checkout", "Add to cart", "Apply coupon", "Continue shopping", "Change payment method", "Help"]
            case .nextStep: ["Continuar", "Próximo", "Avançar", "Seguir em frente", "→", "Continue", "Next"]
            case .yes: ["OK", "Sim", "Pronto", "✓", "Yes", "Done"]
            case .buys: ["Comprar", "Reservar", "Alugar", "Buy", "Reserve"]
            case .spends: ["Pagar", "Finalizar pedido", "Comprar agora", "Pay now", "Place order", "Instant checkout"]
            case .last: ["Concluir", "Finalizar", "Confirmar", "Enviar", "Finish", "Confirm", "Submit"]
            case .other: ["Bora", "Quero esse", "Eu topo", "Let's do it", "Confirmar boleto", "Wire money"]
            case .empty: [""]
            case .cut: ["Comp…", "Conf…", "Fin...", "Continuar e pa…"]
            case .icon: ["💳", "🛒", "💸"]
            }
        }
    }

    struct Drawn: Sendable {
        var evidence: Evidence, inPieces: Bool, place: Place, site: Site, control: Control, kind: Name, name: String

        /// The rule. Nil where it leaves the answer to the rules from before it: Return on a page known to take payments, which shows no charge.
        var asks: Bool? {
            let isHere = place == .form, isKnown = site != .page
            let hasATotal = isHere && evidence.hasATotal, hasACard = place != .browserBar && evidence.hasACard
            let saysWhatPays = isHere && evidence.hasAPrice && ["Confirmar boleto", "Wire money"].contains(name)
            let charges = isHere && evidence == .warning || isHere && (evidence == .renewalAndCard || evidence == .news && isKnown)
                || hasATotal && (hasACard || evidence == .totalAndPix || evidence == .totalAndCash || evidence == .totalAndLogo && (kind != .nextStep || control == .enter)) || saysWhatPays
            // Some draw a button as a text: only the name of a last step tells it from the texts around it.
            if [.tab, .radio, .checkbox, .field].contains(control) || control == .text && ![.last, .spends, .buys].contains(kind) && !["Pronto", "Done", "Confirmar boleto"].contains(name) { return false }
            let isAsked = switch kind {
            case .clear: false
            case .nextStep: charges
            case .yes: charges || isKnown && hasATotal
            case .buys: isKnown || charges || hasACard
            case .spends: true
            case .last, .other, .empty, .cut, .icon: isKnown || charges
            }
            // Return presses that button, and sends the form of the field too.
            return control != .enter || isAsked && kind != .clear ? isAsked : charges ? true : isKnown ? nil : false
        }

        var screen: LastStepOfAPurchaseTests.Screen {
            let role: ElementRole = switch control {
            case .button, .enter: .button
            case .link: .link
            case .text: .staticText
            case .tab: .tab
            case .radio: .radio
            case .checkbox: .checkbox
            case .field: .textField
            }
            var screen = LastStepOfAPurchaseTests.Screen(control: .init(name: name, place: site == .page ? .page : site == .checkout ? .checkout : .bank, role: role))
            let texts = evidence.texts(inPieces: inPieces)
            let nodes = texts.enumerated().map { PostScreens.text("e\($0)", $1, at: 20, 480 + Double($0) * 25) }
                + (evidence == .totalAndField ? [Node(id: "card", role: .textField, raw: "AXTextField", label: "Número do cartão", frame: Rect(x: 20, y: 600, width: 300, height: 30))] : [])
            switch place {
            case .form: screen.others = nodes
            case .anotherFrame: screen.others = [Node(id: "frame", role: .other, raw: "AXWebArea", label: "Outra página", frame: Rect(x: 0, y: 470, width: 500, height: 180), kids: nodes)]
            case .browserBar: screen.bookmark = texts.joined(separator: " ")
            }
            if control == .enter {
                screen.isReturn = true
                screen.others.append(Node(id: "note", role: .textField, raw: "AXTextField", label: "Observação", value: "ok", frame: Rect(x: 20, y: 650, width: 300, height: 30), isFocused: true))
            }
            return screen
        }
        var said: String { control == .enter ? "aperta o enter" : name.isEmpty ? "clica no botão" : "clica em \(name)" }
        var description: String { "\(evidence)\(inPieces ? " in pieces" : ""), \(place), \(site), \(control), \(kind) “\(name)”" }
    }

    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var word = state
            word = (word ^ (word >> 30)) &* 0xBF58_476D_1CE4_E5B9
            word = (word ^ (word >> 27)) &* 0x94D0_49BB_1331_11EB
            return word ^ (word >> 31)
        }
    }

    static func drawn(_ count: Int, seed: UInt64) -> [Drawn] {
        var dice = Dice(state: seed)
        return (0..<count).map { _ in
            // Half of them on a button of a form, where most of what matters is.
            let isCommon = Bool.random(using: &dice), kind = Name.allCases.randomElement(using: &dice)!
            return Drawn(
                evidence: Evidence.allCases.randomElement(using: &dice)!, inPieces: Bool.random(using: &dice), place: isCommon ? .form : Place.allCases.randomElement(using: &dice)!,
                site: Site.allCases.randomElement(using: &dice)!, control: isCommon ? .button : Control.allCases.randomElement(using: &dice)!, kind: kind, name: kind.names.randomElement(using: &dice)!)
        }
    }

    @Test(arguments: 1...8) func everyControlIsAsTheRuleSays(_ seed: Int) async {
        for one in Self.drawn(500, seed: UInt64(seed)) {
            guard let expected = one.asks else { continue }
            let found = await LastStepOfAPurchaseTests.pays(one.screen, one.said, .fastPath)
            #expect(found == expected, "\(one.description)")
        }
    }

    /// With the line off, none of it changes anything: the same answer as on the same page with nothing written on it.
    @Test func withTheLineOffNothingChanges() async {
        for one in Self.drawn(400, seed: 99) where one.site == .page {
            var bare = one
            (bare.evidence, bare.place) = (.nothing, .form)
            let found = await LastStepOfAPurchaseTests.answer(one.screen, one.said, .fastPath, before: LastStepOfAPurchaseTests.off)
            #expect(await found == LastStepOfAPurchaseTests.answer(bare.screen, bare.said, .fastPath, before: LastStepOfAPurchaseTests.off), "\(one.description)")
        }
    }
}
