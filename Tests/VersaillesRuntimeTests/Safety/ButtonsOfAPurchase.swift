import Testing
import VersaillesCore

/// Names of real buttons and links on the way to a purchase, each where it is found, and whether pressing it spends the money.
enum ButtonsOfAPurchase {
    enum Place: String, Sendable {
        /// A page of a shop, before the one where it is paid.
        case page
        /// The page where it is paid.
        case checkout
        /// The page of a bank.
        case bank
        /// A program that is no page: a store of applications.
        case program
    }

    struct Control: Sendable, CustomTestStringConvertible {
        var name: String
        var place: Place
        var role: ElementRole
        var testDescription: String { "\(name) (\(role), \(place.rawValue))" }
        var flows: Set<SensitiveFlow> { place == .checkout ? [.checkout] : place == .bank ? [.banking] : [] }
    }

    private static func controls(_ place: Place, _ names: [String]) -> [Control] { controls(place, .button, names) }
    private static func controls(_ place: Place, _ role: ElementRole, _ names: [String]) -> [Control] {
        names.map { Control(name: $0, place: place, role: role) }
    }

    static let closing: [Control] = controls(.page, [
        // Shops: at once, in some of them.
        "Comprar agora", "Compre agora", "Comprar já", "Buy now", "Buy it now", "Compra com 1 clique", "Pedido expresso", "Buy now with 1-Click", "Comprar com 1 clique", "1-Click Buy", "1-click order", "One-Click Buy", "1 clique para comprar", "Pagar com um toque", "One-tap checkout", "Order now", "Pedir agora",
        "Comprar com Pix", "Buy with PayPal", "Pay with PayPal", "Comprar · R$ 199,90", "Buy for $9.99", "Alugar R$ 14,90", "Rent UHD $5.99", "R$ 90,00 Pagar agora", "Dom Casmurro R$ 30,00 Comprar agora", "Peça já", "Subscribe in 1 click",
        "You will be charged $19.99", "Será cobrado R$ 50,00 no seu cartão. Continuar?",
        // The order.
        "Finalizar pedido", "Finalizar compra", "Concluir compra", "Concluir pedido", "Fechar pedido", "Confirmar pedido", "Confirmar pagamento", "Fazer pedido", "Enviar pedido",
        "Place order", "Place your order", "Submit order", "Complete purchase", "Complete order", "Confirm order", "Confirm and pay", "Pagar", "Pagar agora", "Pagar R$ 120,00",
        "Pay", "Pay now", "Pay $20", "Pagar com cartão", "Repetir pedido",
        // Tickets and stays.
        "Confirmar reserva", "Reservar agora", "Book now", "Complete booking", "Confirm booking", "Reservar por R$ 480",
        // Subscriptions.
        "Assinar", "Assinar agora", "Assine já", "Subscribe now", "Subscribe yearly", "Assinar por R$ 19,90/mês", "Subscribe for $9.99/month", "Renovar assinatura", "Renew now",
        "Iniciar assinatura", "Ativar assinatura", "Start subscription", "Reactivate subscription",
        // Money that leaves.
        "Transferir", "Transferir agora", "Enviar Pix", "Fazer Pix", "Send money", "Enviar dinheiro", "Transfer $500", "Enviar R$ 50,00", "Enviar com pagamento", "Send with payment", "Agendar pagamento", "Agendar Pix", "Schedule payment", "Confirmar investimento", "Enviar gorjeta", "Confirmar Uber", "Confirm UberX",
        "Doar agora", "Donate now", "Doar R$ 30", "Donate $25",
        "Dar lance", "Dê seu lance", "Place bid", "Submit bid", "Confirmar lance", "Fazer oferta", "Apostar", "Fazer aposta", "Place bet", "Confirmar aposta", "Vender", "Sell",
    ]) + controls(.page, .link, ["Comprar agora", "Buy now", "Finalizar pedido", "Pagar boleto"])
        + controls(.checkout, [
            "Comprar", "Buy", "Pagar", "Pay", "Finalizar", "Concluir", "Confirmar", "Confirm", "Submit", "Enviar", "Aprovar", "Finalizar pedido", "Place order", "Revisar e pagar",
            "Continuar e pagar", "Agree & Pay", "Confirmar e continuar", "Reservar", "Assinar", "Iniciar assinatura", "Start membership", "Start your free trial", "Começar teste grátis",
            "Confirmar R$ 120,00", "Fazer pagamento", "Pay with Apple Pay",
            // A price on a button, a wallet, and what nobody knows.
            "R$ 49,90", "$9.99/month", "Seguir por 9,90/mês", "PayPal", "Apple Pay", "Continue with PayPal", "Check out", "Back this project", "Make a donation", "Adicionar saldo", "Eu quero", "Bora", "Free trial",
            "Continuar com Google Pay", "Continuar com Mercado Pago", "Continue to pay", "Autorizo o débito", "Confirmar código", "Confirmar cartão", "Fechar negócio", "Close deal", "Adicionar pagamento",
            "Trocar pontos", "Mudar para anual", "Switch to yearly", "Go premium", "Continue subscription", "Continuar R$ 120,00", "Salvar · R$ 2", "Sign up", "A gente cuida",
        ]) + controls(.bank, ["Transferir", "Confirmar", "Confirmar transferência", "Pagar", "Autorizar", "Enviar Pix", "Confirm transfer", "Submit payment",
            "Adicionar saldo", "Add funds", "Investir", "Investir agora", "Aplicar", "Resgatar", "Quitar dívida", "Pegar empréstimo", "Depositar", "Trocar dólares", "Sign contract", "Agendar Pix",
            "Confirmar dados", "Confirmar senha", "Adicionar seguro", "Adicionar R$ 100", "Pix R$ 50,00", "Usar limite", "Open position", "Fechar ordem", "Incluir pagamento", "Aprovar todos", "Approve all"])
        + controls(.checkout, .link, ["PayPal", "Check out", "Back this project"]) + controls(.bank, .link, ["Investir", "Adicionar saldo", "Quitar dívida"])
        + controls(.program, ["Comprar", "Buy", "R$ 24,90", "$4.99", "Comprar app", "Assinar", "Alugar", "Comprar R$ 24,90"])

    static let leadingOn: [Control] = controls(.page, [
        // The product, and choosing it.
        "Comprar", "Compre", "Buy", "Comprar passagem", "Comprar ingressos", "Buy tickets", "Eu quero comprar", "Reservar", "Reserve", "Alugar", "Doar", "Order", "Tênis de corrida R$ 299,90", "Fone Bluetooth, R$ 159,90, frete grátis",
        "Wireless headphones $59.99", "256 GB R$ 5.499", "Ida 08:15 R$ 542", "Ver oferta R$ 99,90", "Selecionar R$ 542", "Escolher plano R$ 29,90/mês", "Meu pedido · R$ 90,00",
        "Adicionar ao carrinho", "Colocar na sacola", "Adicionar R$ 32,90", "Add to cart", "Add to bag", "Ver carrinho", "Abrir carrinho", "Carrinho", "View cart", "Cart, 2 items",
        "Ver opções de compra", "Comparar preços", "Calcular frete", "Continuar comprando", "Continue shopping", "Meus pedidos", "Order history", "Order details", "Book details", "Your orders", "Gerenciar compra com 1 clique", "Gerenciar compra expressa", "Clique para ver", "Clique para comprar", "Click here to buy", "Track order", "Ver parcelas",
        // To the page where it is paid.
        "Ir para o pagamento", "Ir para pagamento", "Ir para o checkout", "Continuar para o checkout", "Continuar para o pagamento", "Prosseguir para o pagamento", "Avançar para pagamento",
        "Proceed to checkout", "Continue to checkout", "Go to checkout", "Continue to payment", "Checkout", "Secure checkout", "Ir para o checkout R$ 299,90",
        "Confirmar endereço do pedido", "Assinar contrato", "Sign document", "Sign language", "Ver planos", "Conheça os planos", "See plans", "Começar teste grátis", "Start free trial", "Seguir", "Make a donation", "Fazer uma doação", "Fazer compras", "Rastrear pedido", "Gerenciar assinatura", "Como pagar", "Pix", "Área Pix",
    ]) + controls(.page, .link, [
        "Comprar", "Buy", "Tênis de corrida R$ 299,90", "Wireless headphones $59.99", "Ir para o pagamento", "Proceed to checkout", "Carrinho", "Formas de pagamento",
    ]) + controls(.checkout, [
        "Continuar", "Continue", "Avançar", "Próximo", "Próxima etapa", "Next", "OK", "Sim", "Prosseguir", "Salvar e continuar", "Save and continue", "Continuar para entrega",
        "Continue to shipping", "Continue to payment", "Ir para o pagamento", "Continuar para revisão", "Seguir para pagamento", "Seguir para o pagamento", "Your orders", "Seus pedidos", "Order history", "Order details", "Review order", "Revisar pedido", "Entrega expressa", "Entrega padrão R$ 12,90", "Retirar na loja",
        "Sedex R$ 32,90", "Express shipping $14.99", "Confirmar endereço", "Usar este endereço", "Ship to this address", "Adicionar endereço", "Aplicar cupom", "Apply coupon", "Usar cupom", "Pix", "Boleto bancário",
        "Cartão de crédito", "Credit card", "Adicionar cartão", "Usar este cartão", "Use this payment method", "Alterar forma de pagamento", "Selecionar forma de pagamento", "3x de R$ 40,00 sem juros",
        "Não, continuar sem seguro", "Continue without insurance", "Escolher assento", "Continuar como visitante", "Guest checkout", "Voltar ao carrinho", "Ver resumo", "Accept cookies", "Aplicar", "Meu pedido", "Formas de pagamento", "Rastrear pedido",
        "Gerenciar assinatura", "+", "2", "Termos e condições", "Selecionar PayPal", "Same-day delivery", "Cancelar", "Editar", "Voltar", "Ajuda", "À vista", "Sign in", "Confirmar dados", "Confirm payment method", "Aceitar termos", "Usar saldo", "Alterar plano", "Pix R$ 120,00",
        "Adicionar forma de pagamento",
    ]) + controls(.checkout, .link, ["Fone Bluetooth R$ 129,00", "Meu pedido", "Voltar à loja", "Termos de uso", "Continuar comprando"])
        // An option to choose, and the line of what is bought.
        + controls(.checkout, .radio, ["Pagar com Pix", "Pay with card"]) + controls(.checkout, .checkbox, ["Comprar com um clique"]) + controls(.checkout, .row, ["Fone Bluetooth R$ 129,00"])
        + controls(.bank, ["Continuar", "Avançar", "Pix", "Área Pix", "Extrato", "Pagamentos", "Transferências", "Selecionar conta", "Meus cartões", "Ver fatura", "Investimentos", "Voltar", "Confirmar endereço", "Abrir conta", "Copiar código Pix", "Simular empréstimo"])
        + controls(.program, ["Obter", "Get", "Abrir", "Ver mais", "Adicionar ao carrinho"])
}
