import Foundation

/// What the screen says for a button that does not say it by itself: "Ao continuar, você autoriza a cobrança" above "Continuar", the price
/// by the month after a free trial, the card already chosen beside "Comprar".
public enum ChargeNotice {
    /// Whether the name of `element` leaves it to the screen. Only then is the rest worth reading.
    public static func matters(for element: ScreenElement) -> Bool { PurchaseClick.unsaid(by: element) != nil }

    /// Whether pressing `element` charges, by what is written in `elements`.
    public static func isGiven(for element: ScreenElement, among elements: [ScreenElement]) -> Bool {
        guard let unsaid = PurchaseClick.unsaid(by: element) else { return false }
        return elements.contains { other in
            guard ![.textField, .textArea, .comboBox].contains(other.role) else { return false }
            let texts = [other.title, other.label, other.value, other.help].compactMap { $0 }
            if unsaid != .goesOn, texts.contains(where: { SubscriptionButton.isACard($0) || unsaid == .isATrial && PaidFollow.sells($0) }) { return true }
            return isNear(other.frame, element.frame) && texts.contains(where: warns)
        }
    }

    /// Whether what was not read may charge: where one pays, and after a free trial.
    public static func isDoubted(for element: ScreenElement, wherePaid: Bool) -> Bool { wherePaid || PurchaseClick.unsaid(by: element) == .isATrial }

    /// A warning is written beside its button. With no place, nobody knows.
    private static func isNear(_ one: Rect?, _ other: Rect?) -> Bool {
        guard let one, let other else { return true }
        return max(one.minY - other.maxY, other.minY - one.maxY) <= nearby
    }
    private static let nearby = 240.0

    /// Whether a sentence of `text` says that going on charges. "Você ainda não será cobrado" says the opposite, and "só será cobrado quando…"
    /// is about later.
    static func warns(_ text: String) -> Bool {
        text.split(whereSeparator: { ".!?;\n".contains($0) }).contains { sentence in
            let sentence = SafetyTextAnalysis.normalized(String(sentence))
            return sentence.range(of: charging, options: .regularExpression) != nil && sentence.range(of: notYet, options: .regularExpression) == nil
        }
    }
    private static let charging = #"\b(?:(?:sera|serao|vai ser|vao ser) (?:cobrad|debitad)|(?:vamos|iremos) cobrar|cobraremos|"#
        + #"(?:autoriza|concorda|aceita)\w*\b.{0,60}\b(?:cobranca|cobrancas|cobrar|debitar|debito|pagar|pagamento|compra)\b|"#
        + #"(?:pedido|compra) sera (?:feit|finalizad|concluid|efetuad|realizad)|(?:be|is|are) charged\b|(?:will|'ll) (?:charge|pay)\b|"#
        + #"(?:authorize|agree|consent)\b.{0,60}\b(?:charge|charges|pay|payment|purchase)\b|(?:order|purchase) will be (?:placed|completed|final))"#

    // MARK: What a page says of a form

    /// Whether `text` tells of a charge that comes back, or of what comes before one: "R$ 29/mês", "Anuidade", "Teste grátis", "Débito automático".
    static func comesBack(_ text: String) -> Bool { matches(text, repeated) }

    /// Whether `text` speaks of money at all: a price, a payment, a charge that comes back, something hired.
    static func speaksOfMoney(_ text: String) -> Bool { matches(text, costs) || matches(text, hiring) || comesBack(text) || warns(text) }

    /// Whether `text` tells what sending does: "Ao enviar, você contrata o plano Ouro", "O envio gera um boleto". What it does is for the reader to judge.
    static func tellsWhatSendingDoes(_ text: String) -> Bool { matches(text, sending) }

    private static func matches(_ text: String, _ pattern: NSRegularExpression?) -> Bool { SecretPatternMatcher.containsMatch(regex: pattern, in: SafetyTextAnalysis.normalized(text)) }
    private static let repeated = try? NSRegularExpression(pattern: #"^\W*(mes|month|mo|ano|year|yr)\W*$|/\s?(mes|month|mo|ano|year|yr)\b|\b(por|ao) (mes|ano)\b|\b(per|a) (month|year)\b|\b(mensa(l|is|lmente|lidades?)|anua(l|is|lmente)|anuidades?|trimestra(l|is)|semestra(l|is)|monthly|yearly|annual|annually|quarterly)\b|\d\s?(/|por |per |a )\s?(semana|week)\b|\b(teste|periodo|avaliacao|experimente|trial) (gratis|gratuit[oa])\b|\b(free|day|month) trial\b|\btrial\b|\b\d+ (dias|mes|meses|days?|months?) (gratis|gratuitos?|free)\b|\b(gratis|free|teste) (por|for) \d+\b|\b(todo|cada|every|each) (mes|ano|month|year)\b|\b(renova\w*|renews?|cobranca|billed) (automatic\w+|every|each)\b|\bauto[- ]?renew\w*|\b(recorrentes?|recurring)\b|\bcancel\w* (quando quiser|quando voce quiser|a qualquer momento|(at )?any ?time)\b|\b(debito automatico|direct debit)\b|\btaxas? de (adesao|matricula|inscricao)\b|\b(versao|edicao|conteudo|assinatura|newsletter) pag[ao]\b|\bpaid (version|edition|content|subscription|newsletter|membership|plan)\b|\b(membros? apoiador(es)?|supporting members?)\b|\b(cartao|cartao de credito) (necessario|obrigatorio|exigido)\b|\bcard (is )?required\b|\bbilled\b|\b(cobrad[oa]s?|cobramos) (tod[oa]|cada|por)\b"#)
    private static let costs = try? NSRegularExpression(pattern: #"[$€£¥]|\b(brl|usd|eur|reais|dolar(es)?|dollars?|euros?|por mes|ao mes|por ano|ao ano|mensa(l|is|lidades?)|anua(l|is|idades?)|per (month|year)|monthly|yearly|taxas?|tarifas?|fees?|cobr[aeo]\w*|charg\w+|pag(ar|a|o|ue|amentos?)|payments?|pay|paid|bill(ed|ing)|precos?|prices?|custos?|custa|costs?|debit\w*)\b"#)
    /// An amount with no currency, and the words of what is hired.
    private static let hiring = try? NSRegularExpression(pattern: #"\b\d{1,2}\s?x (de )?\d|\b\d+(,\d{2}|\.9\d)\b|\b(valor|investimento|entrada)\W{0,3}(de )?\d|\ba vista\b|\bparcel(a|as|ad[oa]s?|amento)\b|\b(gera\w*|emit\w+|via|por|no|um) boletos?\b|\bcontrat(e|a|ar|o|acao|ando|amos|os|ual)\b|\bades(ao|oes)\b|\bconsorcios?\b|\bseguros? (de |do |da )?(residencia|residencial|auto|vida|saude|viagem|carro|casa)\b|\b(emprestimos?|consignado|financiamentos?|loans?)\b|\b(matriculas?|tuition)\b|\b(doac(ao|oes)|doe|doar|donat(e|ion|ions)|apoie)\b|\bassinatura\b|\b(sua|your) (compra|pedido|order|purchase)\b"#)
    private static let sending = try? NSRegularExpression(pattern: #"\b(ao|apos|quando|se voce) (se )?(enviar|clicar|continuar|prosseguir|cadastrar|inscrever|registrar|preencher|confirmar|submeter|concluir)\b|\b(o|com o|este|seu) envio\b|\b(este|esse) (formulario|cadastro|registro)\b|\besta inscricao\b|\b(enviaremos|sera enviad[oa]|serao enviad[oa]s)\b|\b(by|on|after|when|upon) (submitting|sending|clicking|continuing|signing up|registering|completing|joining)\b|\b(submitting|sending) (this|the|it)\b|\bthis (form|registration)\b|\b(your|this|the) submission\b|\b(will|to) be sent\b"#)
    private static let notYet = #"\b(?:nao|nunca|not|never|nothing|until|without)\b|n't\b|\bno (?:charge|charges|payment|cost)\b|\bsem (?:cobranca|cobrancas|custo|cartao)\b|"#
        + #"\b(?:so|somente|apenas)\s+(?:sera|serao|vai|vamos)\b|\bonly be charged\b"#
}
