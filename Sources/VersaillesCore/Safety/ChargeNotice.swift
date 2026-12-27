import Foundation

/// What the screen says for a button that does not say it by itself: "Ao continuar, você autoriza a cobrança" above "Continuar", the total
/// and the card beside "Concluir", the price by the month after a free trial, the card already chosen beside "Comprar".
public enum ChargeNotice {
    /// Whether the name of `element` leaves it to the screen. Only then is the rest worth reading.
    public static func matters(for element: ScreenElement, wherePaid: Bool) -> Bool {
        PurchaseClick.unsaid(by: element).map { $0 != .mayEnd || wherePaid } == true
    }

    /// Whether its name is of a last step: "Concluir", "Enviar".
    public static func endsSomething(_ element: ScreenElement) -> Bool { PurchaseClick.unsaid(by: element)?.ends == true }

    /// Whether a dialog that says `text` asks to pay.
    public static func asksToPay(_ text: String?) -> Bool { text.flatMap(DialogPurpose.read) == .pay }

    /// Whether it is about buying: "Comprar".
    public static func buys(_ element: ScreenElement) -> Bool { PurchaseClick.unsaid(by: element) == .buys }

    /// Whether pressing `element` charges, by what is written in `elements`. `isMessaging`: whether people write to each other there.
    /// `wherePaid`: whether it is a page where one pays.
    public static func isGiven(for element: ScreenElement, among elements: [ScreenElement], isMessaging: Bool = false, wherePaid: Bool = false) -> Bool {
        guard let unsaid = PurchaseClick.unsaid(by: element), unsaid != .mayEnd || wherePaid else { return false }
        if unsaid.ends || unsaid == .mayEnd, evidence(for: element, unsaid, among: elements, isMessaging: isMessaging) == .whole { return true }
        let pieced = pieced(elements)
        return elements.indices.contains { index in
            let other = elements[index]
            guard !isAField(other) else { return false }
            let texts = [other.title, other.label, other.value, other.help, pieced[index]].compactMap { $0 }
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
        let pieced = pieced(elements)
        var amount = false, way = false, isCertain = false, page: Int?, before = ""
        for (index, other) in elements.enumerated() where other.id != button.id {
            if let depth = page, other.depth <= depth { page = nil }
            if page == nil, other.rawRole == "AXWebArea" { page = other.depth }
            // A bookmark called "PayPal", in the browser's own bar, pays nothing.
            if isPage, page == nil { continue }
            let named = [other.title, other.label, other.placeholder].compactMap { $0 }
            // What is typed in a field is of the person: its name says what it is for. In a list, the value is what was chosen.
            let texts = ([.textField, .textArea].contains(other.role) ? named : named + (other.value.map { [$0] } ?? [])) + (pieced[index].map { [$0] } ?? [])
            // Every shop has prices, and a box for its news: there the amount is the total, or is beside the button.
            amount = amount || texts.contains { isToPay($0) && (unsaid != .sends || isNear(other, button) || isATotal($0)) }
            // "Valor", with "50,00" typed in it.
            amount = amount || isAField(other) && named.contains(where: isATotal) && other.value?.contains { $0.isNumber && $0 != "0" } == true
            // "Pago com Visa •••• 4242" is of an order from before.
            if !texts.contains(where: isPaid), !endsBeforeWhatPaid(before), texts.contains(where: showsACard) || isChosenToPay(other) { (way, isCertain) = (true, true) }
            if !isTold, !way { way = texts.contains { namesWhatPays($0) || isAPixToPay($0) || isTheNameOfWhatPays(before) && isNamed($0) && RequestIntent.words($0).count <= 4 } }
            if amount, way { return .whole }
            if other.role == .staticText, let said = texts.first(where: { $0.contains { $0.isLetter || $0.isNumber } }) { before = said }
        }
        return amount && !isTold || isCertain ? .half : .none
    }

    /// Many shops write a price in pieces: "Total", "R$" and "172,80", each a text of its own, and the card too ("Visa", "••••", "4242"). For each
    /// element that goes on from the ones right before it, in the order they are read, what they say together.
    private static func pieced(_ elements: [ScreenElement]) -> [Int: String] {
        var found: [Int: String] = [:], run: [String] = []
        func has(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        for (index, element) in elements.enumerated() {
            guard !isAField(element) else { run = []; continue }
            guard let text = [element.value, element.label, element.title].compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) else { continue }
            let isAPiece = text.count <= 24 && has(piece, SafetyTextAnalysis.normalized(text)), isANumber = text.contains(where: \.isNumber)
            // A second number is only the cents of the first: "R$", "172", "80".
            let goesOn = isAPiece && !run.isEmpty && run.count < 7
                && (!isANumber || !run.contains { $0.contains(where: \.isNumber) } || !run.contains { has(#"[.,]\d{2}$"#, $0) } && has(#"^[.,]?\d{2}$"#, text))
            if goesOn {
                run.append(text)
                found[index] = run.joined(separator: " ")
            } else { run = isANumber && !isAPiece ? [] : [text] }
        }
        return found
    }
    private static let piece = #"^(?:r\$|us\$|[$€£/]|brl|usd|eur|reais|[\d.,:]+|[•●∙·*]+|por|per|a|mes|month|mo|ano|year|\s)+$"#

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

    static func isAWayToPay(_ text: String) -> Bool { isNamed(text) || saysPayment(text) }
    private static func isNamed(_ text: String) -> Bool {
        let words = RequestIntent.words(SafetyTextAnalysis.normalized(text))
        return !ways.isDisjoint(with: words) || showsACard(text) || zip(words, words.dropFirst()).contains { payNamed.contains($0) && ["pay", "pago"].contains($1) }
    }
    private static func saysPayment(_ text: String) -> Bool {
        let text = " \(RequestIntent.words(SafetyTextAnalysis.normalized(text)).joined(separator: " ")) "
        return ["forma de pagamento", "metodo de pagamento", "meio de pagamento", "payment method", "paying with", "pagando com"].contains { text.contains(" \($0) ") }
    }

    /// "Visa •••• 4242", "**** 4242", "Terminado em 4242". "Final 2026" is of a match.
    private static func showsACard(_ text: String) -> Bool {
        SubscriptionButton.showsACard(text) || text.range(of: #"\*{2,}[-\s]*\d{4}(?!\d)"#, options: .regularExpression) != nil
            || SubscriptionButton.isACard(text) && RequestIntent.words(text).count <= 4 && !text.contains("…") && !text.contains("..")
    }

    /// The field of a card, an option that is marked, what a list shows as chosen. One whose mark was not read may have it.
    private static func isChosenToPay(_ element: ScreenElement) -> Bool {
        let named = [element.title, element.label, element.placeholder].compactMap { $0 }, value = element.value ?? "", isEmpty = value.isEmpty
        return switch element.role {
        case .textField, .textArea: named.contains(where: isAWayToPay)
        case .comboBox, .popUpButton: isEmpty ? named.contains(where: isNamed) : isNamed(value)
        case .radio, .checkbox: !["0", "false", "off"].contains(value.lowercased()) && named.contains(where: isNamed)
        case .button, .tab: ["1", "true", "on"].contains(value.lowercased()) && named.contains(where: isNamed)
        default: false
        }
    }

    /// "Forma de pagamento: Pix", "Pagamento: boleto", "Boleto selecionado". "À vista no Pix" and "10x no cartão" sell, and choose nothing.
    private static func namesWhatPays(_ text: String) -> Bool {
        guard isNamed(text), !isPaid(text), !text.contains("%") else { return false }
        let words = RequestIntent.words(SafetyTextAnalysis.normalized(text))
        return saysPayment(text) || !chosen.isDisjoint(with: words) || words.count <= 4 && !["pagamento", "payment"].allSatisfy { !words.contains($0) }
    }
    private static let chosen: Set<String> = ["selecionado", "selecionada", "escolhido", "escolhida", "selected", "chosen"]

    /// "Forma de pagamento", over the text that says which.
    private static func isTheNameOfWhatPays(_ text: String) -> Bool { RequestIntent.words(text).count <= 4 && saysPayment(text) && !isNamed(text) }

    /// The code to pay with is on the screen: "Pix copia e cola", "QR Code do Pix".
    private static func isAPixToPay(_ text: String) -> Bool {
        let words = RequestIntent.words(SafetyTextAnalysis.normalized(text))
        return words.count <= 8 && (words.contains("qr") || words.contains("pix") && !["copia", "cola", "codigo", "code"].allSatisfy { !words.contains($0) }) || text.lowercased().contains("br.gov.bcb.pix")
    }

    private static func isPaid(_ text: String) -> Bool { SafetyTextAnalysis.normalized(text).range(of: paid + #"\b"#, options: .regularExpression) != nil }
    private static func endsBeforeWhatPaid(_ text: String) -> Bool { SafetyTextAnalysis.normalized(text).range(of: paid + #":? *$"#, options: .regularExpression) != nil }
    /// Not "Mercado Pago com…", "a ser pago com…" nor "to be paid with…".
    private static let paid = #"(?<!mercado )(?<!ser )(?<!sera )(?<!be )\b(?:pago|paid) (?:com|via|por|pelo|no|na|em|with|by|using|on)"#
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
        namesWhatPays(text) || isTheNameOfWhatPays(text) || isAPixToPay(text)
    }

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

    // MARK: What a page says of a form

    /// Whether `text` tells of a charge that comes back, or of what comes before one: "R$ 29/mês", "Anuidade", "Teste grátis", "Débito automático".
    static func comesBack(_ text: String) -> Bool { matches(text, repeated) || says(text, everyMonth) || sumsUp(text) }

    /// Whether `text` speaks of money at all: a price, a payment, a charge that comes back, something hired.
    static func speaksOfMoney(_ text: String) -> Bool { matches(text, costs) || matches(text, hiring) || comesBack(text) || warns(text) }

    /// Whether `text` tells what sending does: "Ao enviar, você contrata o plano Ouro", "O envio gera um boleto". What it does is for the reader to judge.
    static func tellsWhatSendingDoes(_ text: String) -> Bool { matches(text, sending) }

    private static func matches(_ text: String, _ pattern: NSRegularExpression?) -> Bool { SecretPatternMatcher.containsMatch(regex: pattern, in: SafetyTextAnalysis.normalized(text)) }
    private static let repeated = try? NSRegularExpression(pattern: #"^\W*(mes|month|mo|ano|year|yr)\W*$|/\s?(mes|month|mo|ano|year|yr)\b|\b(por|ao) (mes|ano)\b|\b(per|a) (month|year)\b|\b(mensa(l|is|lmente|lidades?)|anua(l|is|lmente)|anuidades?|trimestra(l|is)|semestra(l|is)|monthly|yearly|annual|annually|quarterly)\b|\d\s?(/|por |per |a )\s?(semana|week)\b|\b(teste|periodo|avaliacao|experimente|trial) (gratis|gratuit[oa])\b|\b(free|day|month) trial\b|\btrial\b|\b\d+ (dias|mes|meses|days?|months?) (gratis|gratuitos?|free)\b|\b(gratis|free|teste) (por|for) \d+\b|\b(todo|cada|every|each) (mes|ano|month|year)\b|\b(recorrentes?|recurring)\b|\bcancel\w* (quando quiser|quando voce quiser|a qualquer momento|(at )?any ?time)\b|\bdirect debit\b|\btaxas? de (adesao|matricula|inscricao)\b|\b(versao|edicao|conteudo|assinatura|newsletter) pag[ao]\b|\bpaid (version|edition|content|subscription|newsletter|membership|plan)\b|\b(membros? apoiador(es)?|supporting members?)\b|\b(cartao|cartao de credito) (necessario|obrigatorio|exigido)\b|\bcard (is )?required\b|\bbilled\b"#)
    private static let costs = try? NSRegularExpression(pattern: #"[$€£¥]|\b(brl|usd|eur|reais|dolar(es)?|dollars?|euros?|por mes|ao mes|por ano|ao ano|mensa(l|is|lidades?)|anua(l|is|idades?)|per (month|year)|monthly|yearly|taxas?|tarifas?|fees?|cobr[aeo]\w*|charg\w+|pag(ar|a|o|ue|amentos?)|payments?|pay|paid|bill(ed|ing)|precos?|prices?|custos?|custa|costs?|debit\w*)\b"#)
    /// An amount with no currency, and the words of what is hired.
    private static let hiring = try? NSRegularExpression(pattern: #"\b\d{1,2}\s?x (de )?\d|\b\d+(,\d{2}|\.9\d)\b|\b(valor|investimento|entrada)\W{0,3}(de )?\d|\ba vista\b|\bparcel(a|as|ad[oa]s?|amento)\b|\b(gera\w*|emit\w+|via|por|no|um) boletos?\b|\bcontrat(e|a|ar|o|acao|ando|amos|os|ual)\b|\bades(ao|oes)\b|\bconsorcios?\b|\bseguros? (de |do |da )?(residencia|residencial|auto|vida|saude|viagem|carro|casa)\b|\b(emprestimos?|consignado|financiamentos?|loans?)\b|\b(matriculas?|tuition)\b|\b(doac(ao|oes)|doe|doar|donat(e|ion|ions)|apoie)\b|\bassinatura\b|\b(sua|your) (compra|pedido|order|purchase)\b"#)
    private static let sending = try? NSRegularExpression(pattern: #"\b(ao|apos|quando|se voce) (se )?(enviar|clicar|continuar|prosseguir|cadastrar|inscrever|registrar|preencher|confirmar|submeter|concluir)\b|\b(o|com o|este|seu) envio\b|\b(este|esse) (formulario|cadastro|registro)\b|\besta inscricao\b|\b(enviaremos|sera enviad[oa]|serao enviad[oa]s)\b|\b(by|on|after|when|upon) (submitting|sending|clicking|continuing|signing up|registering|completing|joining)\b|\b(submitting|sending) (this|the|it)\b|\bthis (form|registration)\b|\b(your|this|the) submission\b|\b(will|to) be sent\b"#)
}
