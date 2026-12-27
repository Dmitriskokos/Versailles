import Foundation

/// The cart of a shop. "Finalizar compra" there goes to where one pays, and asking at both would ask twice for one purchase. Only a cart that is
/// proven to be one counts: its address or its title says so, and nothing on it is there to pay with. With the card already on it, that
/// button may be the last step.
public enum CartPage {
    /// Whether the name of `button` is of one that leaves a cart. Only then is the page worth reading.
    public static func matters(for button: ScreenElement) -> Bool { PurchaseClick.leavesACart(button) || PurchaseClick.endsAnOrder(button) }

    /// Whether `button` only leaves the cart that `elements`, all there is on the page, show.
    public static func isLeft(by button: ScreenElement, url: URL?, title: String?, elements: [ScreenElement], reading: PaymentReading) -> Bool {
        guard matters(for: button), isACart(url: url, title: title), reading.hasRead(button), reading.answer(for: button, saying: .goesOn) != .charges, !reading.hasWhatPays(around: button), !reading.warnsOfPayment(around: button) else { return false }
        if PurchaseClick.endsAnOrder(button) {
            guard elements.enumerated().contains(where: { index, element in
                guard element.role == .staticText, reading.isOnAPage(index) else { return false }
                return [element.value, element.label, element.title].compactMap { $0 }.contains {
                    SafetyTextAnalysis.normalized($0).range(of: #"\b(?:escolha|selecione) (?:como pagar|a forma de pagamento) na proxima (?:pagina|etapa|tela)\b"#, options: .regularExpression) != nil
                }
            }) else { return false }
        }
        // The bookmarks of the browser are over every page.
        return !elements.enumerated().contains { index, element in element.id != button.id && reading.isOnAPage(index) && isToPayWith(element) }
    }

    // MARK: The page

    /// "/carrinho", "/checkout/cart", "/checkout/#/cart", "Meu carrinho (3) | Loja". Not "/cart/payment", "Pagamento | Loja" nor "Carrinho de bebê".
    private static func isACart(url: URL?, title: String?) -> Bool {
        let titled = (title ?? "").replacingOccurrences(of: #"\s[-–—/·•:»]+\s|\s*\|\s*"#, with: "\n", options: .regularExpression).split(separator: "\n").map { words(String($0)) }
        guard titled.allSatisfy(paying.isDisjoint) else { return false }
        guard let url else { return titled.contains(where: names) }
        // "#/cart" is a page of its own, and "#resumo" a place in this one.
        let fragment = url.fragment ?? "", isAPath = fragment.hasPrefix("/") || fragment.hasPrefix("!/")
        let around = words(url.host ?? "") + words(url.query ?? "") + (isAPath ? [] : words(fragment))
        guard paying.isDisjoint(with: around), !words(url.query ?? "").contains("checkout") else { return false }
        let path = (url.path.split(separator: "/") + (isAPath ? fragment.split(separator: "/") : [])).filter { !$0.hasPrefix("ref=") }.map { words(String($0)) }.filter { !$0.isEmpty }
        // What comes after the cart may be a step past it.
        if let cart = path.lastIndex(where: names) { return path[(cart + 1)...].allSatisfy(files.isSuperset) }
        return titled.contains(where: names) && path.allSatisfy(paying.union(past).isDisjoint)
    }

    /// With no number: they count what is in it.
    private static func words(_ text: String) -> [String] {
        SafetyTextAnalysis.normalized(text).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !$0.contains(where: \.isNumber) }
    }
    private static func names(_ words: [String]) -> Bool { !carts.isDisjoint(with: words) && carts.union(beside).union(files).isSuperset(of: words) }

    private static let carts: Set<String> = ["carrinho", "sacola", "cesta", "cart", "basket", "bag", "shoppingcart"]
    private static let beside: Set<String> = ["meu", "minha", "seu", "sua", "my", "your", "de", "do", "da", "compra", "compras", "shopping", "item", "itens", "items", "produtos", "ver"]
    private static let files: Set<String> = ["view", "index", "html", "htm", "php", "aspx", "jsp"]
    private static let paying: Set<String> = [
        "pagamento", "pagamentos", "payment", "payments", "pay", "pagar", "billing", "cobranca", "step", "etapa", "review", "revisao", "revisar", "confirm", "confirmar", "confirmacao", "confirmation",
    ]
    /// With one of these in the address, the title may be left from the page before.
    private static let past: Set<String> = [
        "checkout", "finalizar", "purchase", "compra", "order", "pedido", "entrega", "frete", "endereco", "shipping", "delivery", "address",
    ]

    // MARK: What there is to pay with

    /// The end of a card, its field, a wallet, and Pix or a boleto already chosen or there to choose. "5% de desconto no Pix" is of any product.
    private static func isToPayWith(_ element: ScreenElement) -> Bool {
        let texts = [element.title, element.label, element.value, element.placeholder, element.help].compactMap { $0 }
        if texts.contains(where: { SubscriptionButton.showsACard($0) || SubscriptionButton.isACard($0) || SubscriptionButton.namesACard($0) || PaymentReading.namesAWallet($0) }) { return true }
        switch element.role {
        case .textField, .textArea: return PaymentAndIdentityData.isBlockedField(element, flows: [.checkout]) || ConfirmationCategoryPolicy.isPaymentDetail(element)
        case .radio, .checkbox, .popUpButton, .comboBox, .tab: return texts.contains(where: PaymentReading.isAWayToPay)
        case .button: return texts.contains(where: SubscriptionButton.isOnlyAWayToPay)
        default: return texts.contains(where: PaymentReading.saysWhatPays)
        }
    }
}
