import Foundation

/// What the screen says for a button that does not say it by itself: "Ao continuar, você autoriza a cobrança" above "Continuar", the total
/// and the card beside "Concluir", the price by the month after a free trial, the card already chosen beside "Comprar".
public enum ChargeNotice {
    /// Whether the name of `element` leaves it to the screen. Only then is the rest worth reading.
    public static func matters(for element: ScreenElement) -> Bool { PurchaseClick.unsaid(by: element) != nil }

    /// Whether its name is of a last step: "Concluir", "Enviar".
    public static func endsSomething(_ element: ScreenElement) -> Bool { PurchaseClick.unsaid(by: element)?.ends == true }

    /// Whether a dialog that says `text` asks to pay.
    public static func asksToPay(_ text: String?) -> Bool { text.flatMap(DialogPurpose.read) == .pay }

    /// Whether it is about buying: "Comprar".
    public static func buys(_ element: ScreenElement) -> Bool { PurchaseClick.unsaid(by: element) == .buys }

    /// Whether pressing `element` charges, by what is written in `elements`. `isMessaging`: whether people write to each other there.
    /// `wherePaid`: whether it is a page where one pays.
    public static func isGiven(for element: ScreenElement, among elements: [ScreenElement], isMessaging: Bool = false, wherePaid: Bool = false) -> Bool {
        guard let unsaid = PurchaseClick.unsaid(by: element) else { return false }
        if unsaid.ends, evidence(for: element, unsaid, among: elements, isMessaging: isMessaging) == .whole { return true }
        return elements.contains { other in
            guard !isAField(other) else { return false }
            let texts = [other.title, other.label, other.value, other.help].compactMap { $0 }
            if [.isATrial, .buys].contains(unsaid), texts.contains(where: { SubscriptionButton.isACard($0) || unsaid == .isATrial && PaidFollow.sells($0) }) { return true }
            return isNear(other, element) && texts.contains { warns($0) || wherePaid && unsaid == .goesOn && sumsUp($0) }
        }
    }

    /// Whether what was not read may charge: where one pays, after a free trial, and beside a button that ends something, when what was read
    /// already has half of a payment.
    public static func isDoubted(for element: ScreenElement, wherePaid: Bool, among elements: [ScreenElement] = [], isMessaging: Bool = false) -> Bool {
        guard !wherePaid, let unsaid = PurchaseClick.unsaid(by: element) else { return wherePaid }
        return unsaid == .isATrial || unsaid.ends && evidence(for: element, unsaid, among: elements, isMessaging: isMessaging) != .none
    }

    // MARK: What there is to pay, and with what

    private enum Evidence { case none, half, whole }

    /// "Concluir" pays where there is an amount to pay and a way to pay it. One of the two is on the page of any product, and in any account.
    private static func evidence(for button: ScreenElement, _ unsaid: PurchaseClick.Unsaid, among elements: [ScreenElement], isMessaging: Bool) -> Evidence {
        let isPage = elements.contains { $0.rawRole == "AXWebArea" }
        // "Concluir" ticks "Pagar boleto R$ 120,00" off the list of the person.
        guard isPage || !ItemName.keepsTheirThings(button.app) else { return .none }
        // "Aceitar" under "Usamos cookies", over the page of a product.
        if isAnAcceptance(button), elements.contains(where: { isNear($0, button) && [$0.title, $0.label, $0.value].contains { $0?.lowercased().contains("cookie") == true } }) { return .none }
        // People tell each other of money, and "Enviar" sends that too: there only what one pays with counts, not the word for it.
        let isTold = isMessaging || unsaid == .sends && elements.contains(where: isForAMessage)
        var amount = false, way = false, isCertain = false, page: Int?
        for other in elements where other.id != button.id {
            if let depth = page, other.depth <= depth { page = nil }
            if page == nil, other.rawRole == "AXWebArea" { page = other.depth }
            // A bookmark called "PayPal", in the browser's own bar, pays nothing.
            if isPage, page == nil { continue }
            let named = [other.title, other.label, other.placeholder].compactMap { $0 }
            // What is typed in a field is of the person: its name says what it is for. In a list, the value is what was chosen.
            let texts = [.textField, .textArea].contains(other.role) ? named : named + (other.value.map { [$0] } ?? [])
            // Every shop has prices, and a box for its news: there the amount is the total, or is beside the button.
            amount = amount || texts.contains { isToPay($0) && (unsaid != .sends || isNear(other, button) || isATotal($0)) }
            // "Valor", with "50,00" typed in it.
            amount = amount || isAField(other) && named.contains(where: isATotal) && other.value?.contains { $0.isNumber && $0 != "0" } == true
            let isChosen = isAField(other) || [.radio, .checkbox, .popUpButton].contains(other.role)
            if texts.contains(where: { SubscriptionButton.showsACard($0) || isChosen && isAWayToPay($0) }) { (way, isCertain) = (true, true) }
            if !isTold, !way { way = texts.contains(where: isAWayToPay) }
            if amount, way { return .whole }
        }
        return amount && !isTold || isCertain ? .half : .none
    }

    /// "Mensagem", "Escreva um comentário".
    private static func isForAMessage(_ field: ScreenElement) -> Bool {
        guard isAField(field) else { return false }
        return [field.title, field.label, field.placeholder].contains { !messages.isDisjoint(with: RequestIntent.words(SafetyTextAnalysis.normalized($0 ?? ""))) }
    }
    private static let messages: Set<String> = ["mensagem", "message", "imessage", "comentario", "comment", "resposta", "reply", "responder"]

    /// "Total: R$ 172,80". Not "R$ 0,00", nor "Saldo: R$ 500,00", which is there to be spent.
    private static func isToPay(_ text: String) -> Bool {
        let text = SafetyTextAnalysis.normalized(text)
        let words = RequestIntent.words(text)
        // "Balance due" is what is owed.
        guard text.contains(where: { $0.isNumber && $0 != "0" }), balances.isDisjoint(with: words) || words.contains("due") else { return false }
        return RiskClassifier.namesAnAmount(text) || isATotal(text) && text.range(of: #"\d[.,]\d{2}\b"#, options: .regularExpression) != nil
    }
    private static func isATotal(_ text: String) -> Bool {
        let words = RequestIntent.words(SafetyTextAnalysis.normalized(text))
        return words.count <= 12 && !totals.isDisjoint(with: words)
    }
    private static let balances: Set<String> = ["saldo", "balance"]
    private static let totals: Set<String> = ["total", "subtotal", "valor", "pagar", "pay", "due", "amount", "quantia"]

    static func isAWayToPay(_ text: String) -> Bool {
        let words = RequestIntent.words(SafetyTextAnalysis.normalized(text))
        return !ways.isDisjoint(with: words) || SubscriptionButton.showsACard(text) || zip(words, words.dropFirst()).contains { payNamed.contains($0) && ["pay", "pago"].contains($1) }
            || ["forma de pagamento", "metodo de pagamento", "meio de pagamento", "payment method", "paying with", "pagando com"].contains(where: words.joined(separator: " ").contains)
    }
    private static let ways = SubscriptionButton.waysToPay.union(SubscriptionButton.cards).union(balances)
        .union(["boletos", "cartoes", "cards", "carteira", "wallet", "gpay", "picpay", "mercadopago", "venmo", "klarna", "affirm", "afterpay", "mastercard", "creditos", "credits", "transferencia", "parcelas"])
    private static let payNamed: Set<String> = ["google", "apple", "samsung", "shop", "amazon", "mercado"]

    /// "PayPal", "Google Pay", "Carteira digital". "Carteira de couro" and "Frete pago" are none.
    static func namesAWallet(_ text: String) -> Bool {
        let words = RequestIntent.words(SafetyTextAnalysis.normalized(text))
        return !PurchaseClick.wallets.subtracting(["pago"]).isDisjoint(with: words) || zip(words, words.dropFirst()).contains { payNamed.contains($0) && ["pay", "pago"].contains($1) }
            || words.contains("saldo") || !["carteira", "wallet"].allSatisfy { !words.contains($0) } && (words.count == 1 || words.contains("digital"))
    }

    /// "Forma de pagamento", "Pagamento: Pix", "Boleto selecionado": what pays is already chosen, or is chosen there. "10% de desconto no Pix" is not that.
    static func saysWhatPays(_ text: String) -> Bool {
        let words = RequestIntent.words(SafetyTextAnalysis.normalized(text)), isNamed = !SubscriptionButton.waysToPay.union(SubscriptionButton.cards).isDisjoint(with: words)
        if ["forma de pagamento", "metodo de pagamento", "meio de pagamento", "payment method", "paying with", "pagando com"].contains(where: { " \(words.joined(separator: " ")) ".contains(" \($0) ") }) { return isNamed || words.count <= 4 }
        return isNamed && (!chosen.isDisjoint(with: words) || words.count <= 4 && !["pagamento", "payment"].allSatisfy { !words.contains($0) })
    }
    private static let chosen: Set<String> = ["selecionado", "selecionada", "escolhido", "escolhida", "selected", "chosen"]

    private static func isAnAcceptance(_ button: ScreenElement) -> Bool {
        [button.title, button.label].contains { ["aceit", "accept"].contains(where: SafetyTextAnalysis.normalized($0 ?? "").hasPrefix) }
    }

    private static func isAField(_ element: ScreenElement) -> Bool { [.textField, .textArea, .comboBox].contains(element.role) }

    /// A warning is written beside its button. With no place, nobody knows.
    private static func isNear(_ one: ScreenElement, _ other: ScreenElement) -> Bool {
        guard let one = one.frame, let other = other.frame else { return true }
        return max(one.minY - other.maxY, other.minY - one.maxY) <= nearby
    }
    private static let nearby = 240.0

    // MARK: A warning

    static func isAWarning(_ other: ScreenElement, beside button: ScreenElement) -> Bool {
        !isAField(other) && isNear(other, button) && [other.title, other.label, other.value, other.help].contains { $0.map(warns) == true }
    }

    /// Whether a sentence of `text` says that going on charges, now or every month.
    static func warns(_ text: String) -> Bool { says(text, charging) || says(text, everyMonth) }

    /// What only the terms say: "Renovação automática", "Ao finalizar o pedido, você concorda…". It is a warning only beside "Continuar" where one
    /// pays. "Total a pagar: R$ 172,80" is none anywhere: it is an amount, and every step of a purchase shows it.
    static func sumsUp(_ text: String) -> Bool { says(text, terms) }

    /// The same for the name of a button: "Cobrança anual" there only chooses how to be charged.
    static func isWarned(by name: String) -> Bool { says(name, charging) }

    /// "Você ainda não será cobrado" says the opposite, and "só será cobrado quando…" is about later. "Se não cancelar, será cobrado" does charge.
    private static func says(_ text: String, _ pattern: NSRegularExpression?) -> Bool {
        guard let pattern, text.contains(where: \.isLetter) else { return false }
        let sentences = SafetyTextAnalysis.normalized(text).replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"[.!?;](?=\s|$)"#, with: "\n", options: .regularExpression).split(separator: "\n").map(String.init)
        return sentences.contains { sentence in
            pattern.matches(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)).contains { found in
                guard let range = Range(found.range, in: sentence) else { return false }
                func has(_ pattern: String, _ part: Substring) -> Bool { part.range(of: pattern, options: .regularExpression) != nil }
                return !has(denied + #"(?: +[\w']+){0,2} *$"#, sentence[..<range.lowerBound]) && !(has(#"\bno (?:\w+ )?$"#, sentence[..<range.lowerBound]) && has("^" + english, sentence[range])) && !has(denied, sentence[range]) && !has(#"^\w*,? (?:nada|nothing|so|somente|apenas|only)\b"#, sentence[range.upperBound...])
            }
        }
    }
    private static let denied = #"(?:\b(?:nao|nunca|nada|nenhum|nenhuma|nem|sem|so|somente|apenas|not|never|nothing|none|without|only|no(?= "# + english + #"))|n't)\b(?! +cancel)"#
    /// "No" is "in the" in Portuguese: only these make it a denial.
    private static let english = #"(?:\w+ )?(?:charges?|payments?|orders?|purchases?|billing|fees?|costs?|money|renewals?|bills?)\b"#

    private static let money = #"(?:r\$|us\$|\$|€|£) ?\d[\d.,]*"#
    private static let charging = try? NSRegularExpression(pattern: #"\b(?:"# + [
        // "Você será cobrado", "O valor é debitado", "Cobraremos", "Vamos usar o cartão".
        #"(?:sera|serao|seras|vai ser|vao ser|esta sendo|e|sao) (?:\w+mente )?(?:cobrad|debitad|faturad|descontad|lancad)[oa]s?"#,
        #"(?:vamos|iremos|vai|vao|ira|irao) (?:cobrar|debitar|faturar|descontar|pagar)"#, #"(?:cobra|debita|fatura|desconta)(?:remos|mos|ra|rao)"#,
        #"(?:cobrad|debitad|faturad|descontad)[oa]s? (?:hoje|agora|imediatamente|automaticamente|no|na|do|da|em)"#,
        #"(?:hoje|agora)[: ]+(?:sera )?cobrad[oa]"#, #"voce (?:pagara|paga|esta pagando|compra|esta comprando|contrata|assina)(?! menos)"#, #"voce (?:gastara|gasta)"#,
        #"(?:pagamento|cobranca|debito|compra|pedido) (?:sera|e|vai ser) (?:\w+mente )?(?:feit|finalizad|concluid|efetuad|efetivad|realizad|processad|confirmad|enviad|lancad)[oa]"#,
        #"(?:autoriz|concord|aceit|consent|contrat)\w*\b.{0,60}\b(?:cobranca|cobrancas|cobrar|debitar|debito|pagar|pagamento|compra|plano pago|assinatura paga)"#,
        #"(?:usaremos|vamos usar|usamos) (?:o |a )?(?:seu |sua )?(?:cartao|saldo|forma de pagamento)"#,
        // "You'll be billed", "We will bill your card", "Your order will be placed".
        #"(?<!amount to )(?<!total to )(?:be|is|are|get|being) (?:\w+ly )?(?:charged|billed|debited|deducted|invoiced)"#, #"(?:will|'ll|going to|may|are) (?:\w+ly )?(?:charge|charging|bill|billing|debit|deduct|pay|paying|purchase|buy)"#,
        #"(?:charged|billed|debited|deducted) (?:today|now|immediately|automatically|to|from)"#,
        #"(?:charge|bill|debit)s? (?:your|the|my) (?:card|account|credit|debit|payment|wallet|paypal|balance)"#, #"you (?:pay|buy|purchase)(?! less)"#, #"(?:we|we'll) (?:charge|bill|debit)"#,
        #"(?:payment|order|purchase|charge|transaction) (?:will be|is|gets) (?:\w+ly )?(?:placed|completed|final|made|taken|processed|submitted|collected|due|applied)"#,
        #"(?:authoriz|authoris|agree|consent|accept)\w*\b.{0,60}\b(?:charge|charges|pay|payment|payments|purchase|bill|debit)"#, #"(?:pay|paying) \S*\d\S* (?:today|now)"#,
        #"(?:uses?|using) your (?:saved )?(?:card|balance|payment method)"#,
        // "A cobrança acontece na hora", "Sai do seu saldo", "Depois, R$ 9,90/mês", "Ao continuar, você finaliza a compra".
        #"(?:cobranca|debito|pagamento) (?:acontece|ocorre|no ato|na hora|unico|unica|imediat[oa])"#, #"(?:sai|saira|sairao) d[oa] (?:seu|sua) (?:saldo|conta|cartao|limite)"#,
        #"voce (?:finaliza|conclui|faz|realiza|efetua|fecha) (?:a |o |sua |seu |uma |um )?(?:compra|pedido|pagamento)"#, #"(?:clique|toque|click|tap|continue|continuar) (?:aqui |here )?(?:para|to) (?:pagar|pay|be charged)"#,
        #"(?:cobra|cobram|isso custa|this costs|will cost) "# + money, #"(?:depois|then)(?! d[eoa]\b),? (?:\w+ ){0,2}"# + money, #"(?:apos|after)\b[^,]{1,24}, "# + money, #"(?:mensalidade|anuidade) (?:de |e )?"# + money,
        #"taxa de "# + money + #"\S* (?:sera|e|vai)"#, #"(?:charge|fee) (?:of \S+ )?(?:will|applies|apply)"#, #"charges (?:may |will )?apply"#, #"you(?:'re| are) (?:about to |going to |now )?(?:pay|buy|purchas)\w*"#, #"you commit to"#,
        #"one-time (?:payment|charge|purchase)"#, #"take (?:your |the )?payment"#, #"(?:card|balance|cartao|saldo) (?:will be|is|sera|e) (?:used|usad[oa]|utilizad[oa])"#,
        #"(?:will|this|that|continue|button) (?:places?|completes?|finish(?:es)?|submits?) (?:your|the|this) (?:order|purchase|payment)"#, #"(?:subscription|plan|assinatura|plano) (?:starts?|begins?|will start|comeca) (?:today|now|hoje|agora)"#,
    ].joined(separator: "|") + #")\b"#)
    private static let everyMonth = try? NSRegularExpression(pattern: #"\b(?:"# + [
        #"cobrancas? (?:mensal|anual|semanal|recorrente|automatica|imediata)s?"#, #"debito automatico"#, #"(?:cobrad|debitad|faturad)[oa]s? (?:mensalmente|anualmente|semanalmente|todo|toda|por|a cada)"#,
        #"(?:charged|billed|debited) (?:monthly|annually|yearly|weekly|every|each|per|at)"#, #"(?:cobranca|debito) (?:e|sera) (?:mensal|anual|semanal|recorrente|automatic[oa]|imediat[oa])"#,
        #"(?:auto|automatically|automatic)[- ]?(?:billing|payments?)"#,
        #"recurring (?:charge|charges|payment|payments|billing|subscription)"#, #"(?:monthly|annual|yearly|weekly) (?:charge|billing|payment)"#,
    ].joined(separator: "|") + #")\b"#)
    private static let terms = try? NSRegularExpression(pattern: #"\b(?:"# + [
        #"cobrancas? (?:no|na|em)"#, #"(?:subscription|plan) (?:will )?renews?"#, #"(?:renova|renovado|renovada|renovacao)(?:-se| se)? (?:\w+mente |e )?automatic(?:a|amente)"#, #"(?:sera|e) renovad[oa]"#, #"renova(?:-se)? (?:por|a cada|todo|toda|em)"#,
        #"(?:auto|automatically|automatic)[- ]?(?:renews?|renewal|renewing)"#, #"renews? (?:automatically|monthly|annually|yearly|weekly|every|at|for|on)"#,
        #"by (?:placing|submitting|completing) (?:your|this|the) (?:order|purchase)"#, #"ao (?:fazer|finalizar|concluir|realizar|enviar|confirmar) (?:o |a |seu |sua |este |esta )?(?:pedido|compra)"#,
    ].joined(separator: "|") + #")\b"#)
}
