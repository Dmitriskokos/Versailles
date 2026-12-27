import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// "Finalizar compra" in the cart goes to the page where one pays, and that page asks. The cart has to be proven: its address or its title, a
/// reading that came whole, and nothing on it to pay with.
@Suite("Buy or pay: the way out of a cart")
struct CartOfAShopTests {
    typealias Screen = LastStepOfAPurchaseTests.Screen
    typealias Node = PostScreens.Node
    typealias Place = ButtonsOfAPurchase.Place
    private static let off = LastStepOfAPurchaseTests.off

    static let leaving = ["Finalizar pedido", "Finalizar compra", "Finalizar a compra", "Finalize sua compra", "Fechar pedido", "Fechar pedido (2 itens)", "Checkout", "Check out"]
    /// What is on the cart of any shop, none of it to pay with.
    static let ordinary = [
        "Meu carrinho", "Fone Bluetooth", "R$ 159,90", "Total: R$ 172,80", "5% de desconto no Pix", "em até 10x sem juros no cartão de crédito", "Aceitamos Pix, boleto e cartão", "Visa", "Pix", "Boleto",
        "Formas de pagamento", "Escolha a forma de pagamento na próxima etapa", "Payment methods", "Carteira de couro", "Frete pago pela loja",
    ]

    private static func cart(_ name: String = "Finalizar compra", _ texts: [String] = ordinary, _ others: [Node] = [], role: ElementRole = .button, place: Place = .checkout, title: String = "Loja", url: String? = "https://loja.example/carrinho") -> Screen {
        var screen = Screen(control: .init(name: name, place: place, role: role), texts: texts.enumerated().map { ($1, 60 + Double($0) * 25) }, others: others)
        (screen.title, screen.url) = (title, url)
        return screen
    }
    private static func node(_ name: String, _ role: ElementRole, value: String? = nil) -> Node {
        let raw = [.radio: "AXRadioButton", .checkbox: "AXCheckBox", .popUpButton: "AXPopUpButton", .textField: "AXTextField", .image: "AXImage", .link: "AXLink"][role] ?? "AXButton"
        return Node(id: "n\(name)", role: role, raw: raw, label: name, value: value, frame: Rect(x: 20, y: 300, width: 200, height: 30))
    }
    /// Said by its name with and without the model, and asked for as a purchase.
    private static func answers(_ screen: Screen, before: Set<ConfirmationCategory> = ConfirmationPreferences.default.asksBefore) async -> [Bool] {
        let said = "clica em \(screen.control.name)"
        return [await LastStepOfAPurchaseTests.pays(screen, said, .fastPath, before: before), await LastStepOfAPurchaseTests.pays(screen, said, before: before),
                await LastStepOfAPurchaseTests.pays(screen, LastStepOfAPurchaseTests.buy, before: before)]
    }

    @Test(arguments: leaving) func leavingAProvenCartDoesNotAsk(_ name: String) async {
        for place in [Place.page, .checkout] {
            for role in [ElementRole.button, .link] {
                #expect(await Self.answers(Self.cart(name, role: role, place: place)) == [false, false, false], "\(place) \(role)")
            }
            let screen = Self.cart(name, place: place)
            #expect(await LastStepOfAPurchaseTests.asks(screen, "resume a página") == LastStepOfAPurchaseTests.asks(screen, "resume a página", before: Self.off), "what nobody asked for")
        }
        #expect(await Self.answers(Self.cart(name), before: Self.off) == [false, false, false], "the line off")
    }

    // MARK: The address or the title

    @Test(arguments: [
        "https://loja.example/carrinho", "https://loja.example/minha-sacola/", "https://loja.example/cesta", "https://shop.example/cart", "https://shop.example/en/basket", "https://shop.example/shopping-bag",
        "https://shop.example/checkout/cart/", "https://shop.example/checkout/#/cart", "https://shop.example/cart.php", "https://shop.example/gp/cart/view.html/ref=nav_cart?ref_=nav_cart", "https://loja.example/carrinho#resumo",
        "https://loja.example/ShoppingCart.aspx", "https://loja.example/cart/123",
    ]) func theAddressSaysThatItIsTheCart(_ url: String) async {
        #expect(await Self.answers(Self.cart(url: url)) == [false, false, false])
    }

    @Test(arguments: ["Carrinho", "Meu carrinho (3) | Loja", "Loja - Minha sacola", "Cesta de compras – Loja", "Shopping Cart · Shop", "Your Bag | Shop", "Shopping Basket"]) func theTitleSaysThatItIsTheCart(_ title: String) async {
        for url in ["https://loja.example/fone", nil] { #expect(await Self.answers(Self.cart(title: title, url: url)) == [false, false, false], "\(url ?? "no address")") }
    }

    /// Any other page, a step past the cart, and a title that may be left from the page before.
    @Test(arguments: [
        ("Loja", "https://loja.example/fone"), ("Loja", nil), ("Loja", "https://loja.example/checkout"), ("Carrinho de bebê | Loja", "https://loja.example/carrinho-de-bebe"), ("Sacola de pano", nil),
        ("Loja", "https://loja.example/cart/payment"), ("Loja", "https://loja.example/carrinho/entrega"), ("Loja", "https://loja.example/cart?step=payment"), ("Loja", "https://loja.example/cart#payment"),
        ("Loja", "https://loja.example/cart?page=checkout"), ("Loja", "https://pay.example.com/cart"), ("Pagamento | Loja", "https://loja.example/carrinho"), ("Carrinho | Pagamento", nil),
        ("Meu carrinho", "https://loja.example/checkout"), ("Meu carrinho", "https://loja.example/checkout/#/payment"), ("Meu carrinho", "https://loja.example/finalizar-compra"), ("Meu carrinho", "https://loja.example/pedido/revisao"),
    ] as [(String, String?)]) func anyOtherPageAsks(_ title: String, _ url: String?) async {
        for name in ["Finalizar compra", "Fechar pedido"] { #expect(await Self.answers(Self.cart(name, title: title, url: url)) == [true, true, true], "\(name)") }
        #expect(await Self.answers(Self.cart("Checkout", title: title, url: url)) == [true, true, true], "where one pays")
    }

    // MARK: The reading

    @Test func aCartThatWasNotReadWholeAsks() async {
        var cut = Self.cart(), leftOut = cut
        (cut.truncated, cut.again, leftOut.leftOut, leftOut.again) = (true, [], true, [])
        let frame = Node(id: "frame", role: .other, raw: "AXWebArea", frame: Rect(x: 20, y: 200, width: 400, height: 90))
        for screen in [cut, leftOut, Self.cart("Finalizar compra", Self.ordinary, [frame])] { #expect(await Self.answers(screen) == [true, true, true]) }
    }

    // MARK: Something to pay with

    @Test(arguments: [
        "Visa •••• 4242", "Mastercard final 4242", "Cartão terminado em 4242", "Forma de pagamento", "Forma de pagamento: Pix", "Pagamento: Pix", "Pagamento: boleto", "Boleto selecionado", "Pix escolhido",
        "Pagamento na entrega", "Pagar com", "Pagar com Pix", "Você escolheu Pix", "Cash on delivery", "Payment method: card", "PayPal", "Google Pay", "Apple Pay", "Mercado Pago", "Carteira digital", "Carteira", "Saldo: R$ 500,00", "Você será cobrado agora", "Your card will be charged",
    ]) func whatPaysWrittenOnItAsks(_ text: String) async {
        #expect(await Self.answers(Self.cart("Finalizar compra", ["Meu carrinho", text])) == [true, true, true])
    }

    /// With the total and what pays it, in texts of their own, the order may be closed here.
    @Test(arguments: [["Pagamento na entrega", "Dinheiro"], ["Pagamento na entrega", "Maquininha"], ["Pagar com", "Pix"], ["Pagamento", "Pix"], ["Forma de pagamento", "Dinheiro"], ["Visa", "••••", "4242"]]) func whatPaysInPiecesAsks(_ way: [String]) async {
        for name in ["Fechar pedido", "Finalizar compra"] {
            #expect(await Self.answers(Self.cart(name, way + ["Total: R$ 52,00"], title: "Sacola", url: "https://loja.example/sacola")) == [true, true, true], "\(name)")
            #expect(await Self.answers(Self.cart(name, way, title: "Sacola", url: "https://loja.example/sacola")) == [true, true, true], "\(name), with no total read")
        }
    }
    /// The steps of the purchase, over the cart.
    @Test func theStepsOverTheCartDoNot() async {
        #expect(await Self.answers(Self.cart("Finalizar compra", ["Carrinho", "Entrega", "Pagamento", "Fone Bluetooth", "Total: R$ 52,00"])) == [false, false, false])
    }

    private static let controls = [
        node("Pix", .radio, value: "1"), node("Pix", .radio, value: "0"), node("Boleto bancário", .radio, value: "1"), node("Cartão de crédito", .popUpButton), node("Pagamento", .popUpButton, value: "Pix"), node("Usar saldo", .checkbox, value: "0"),
        node("Pagar com Pix", .button), node("Pix", .button), node("PayPal", .button), node("Google Pay", .button), node("PayPal", .image), node("Número do cartão", .textField), node("CVV", .textField), node("Validade do cartão", .textField),
    ]
    @Test(arguments: controls.indices) func aControlToPayWithAsks(_ index: Int) async {
        #expect(await Self.answers(Self.cart("Fechar pedido", ["Meu carrinho"], [Self.controls[index]])) == [true, true, true])
    }

    @Test func theOtherControlsOfACartDoNot() async {
        let others = [Self.node("CEP", .textField, value: "01001-000"), Self.node("Cupom de desconto", .textField), Self.node("Quantidade", .popUpButton, value: "2"), Self.node("Retirar na loja", .radio, value: "0"),
                      Self.node("Embrulhar para presente", .checkbox, value: "0"), Self.node("Remover", .button), Self.node("Formas de pagamento", .link)]
        #expect(await Self.answers(Self.cart("Finalizar compra", Self.ordinary, others)) == [false, false, false])
        var bookmarked = Self.cart()
        bookmarked.bookmark = "PayPal"
        #expect(await Self.answers(bookmarked) == [false, false, false], "a bookmark of the browser is not of the page")
    }

    // MARK: The other buttons of a cart

    /// Only the names that shops give to the way out of a cart.
    @Test(arguments: [
        "Pagar", "Pagar agora", "Comprar agora", "Fechar compra", "Place order", "Confirmar pedido", "Enviar pedido", "Finalizar compra com 1 clique", "Finalizar compra R$ 172,80", "Checkout $59.99", "Finalizar compra e pagar", "Finalizar pagamento",
        "Comprar com Pix", "One-tap checkout",
    ]) func anyOtherLastStepAsks(_ name: String) async {
        #expect(await Self.answers(Self.cart(name)) == [true, true, true])
    }

    @Test func aBoxThatAsksToPayOverTheCartAsks() async {
        var box = Self.cart()
        box.dialog = "Pagar R$ 172,80 com o cartão salvo?"
        #expect(await Self.answers(box) == [true, true, true])
    }

    /// A store of applications charges at the press, and has no cart.
    @Test func aProgramAsks() async { #expect(await Self.answers(Self.cart(place: .program, title: "Carrinho")) == [true, true, true]) }
}
