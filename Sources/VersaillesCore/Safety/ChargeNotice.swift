import Foundation

/// What a sentence of the screen says about charging: "Ao continuar, você autoriza a cobrança", "Renovação automática". `PaymentReading` looks for
/// them on a whole page.
public enum ChargeNotice {
    /// Whether a dialog that says `text` asks to pay.
    public static func asksToPay(_ text: String?) -> Bool { text.flatMap(DialogPurpose.read) == .pay }

    /// Whether a sentence of `text` says that going on charges, now or every month.
    static func warns(_ text: String) -> Bool { says(text, charging) || says(text, everyMonth) }

    /// What terms, and other people too, say: "Renovação automática", "Ao finalizar o pedido, você concorda…". It is a warning only where one pays, or
    /// beside something to pay with. "Total a pagar: R$ 172,80" is none anywhere: it is an amount, and every step of a purchase shows it.
    static func sumsUp(_ text: String) -> Bool { says(text, terms) }

    /// The same for the name of a button: "Cobrança anual" there only chooses how to be charged.
    static func isWarned(by name: String) -> Bool { says(name, charging) }

    /// "Você ainda não será cobrado" says the opposite, and "só será cobrado quando…" is about later. "Se não cancelar, será cobrado" does charge.
    private static func says(_ text: String, _ pattern: NSRegularExpression?) -> Bool {
        guard let pattern, text.contains(where: \.isLetter) else { return false }
        let normal = SafetyTextAnalysis.normalized(text)
        guard stems.contains(where: normal.contains) else { return false }
        let sentences = normal.replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"[.!?;](?=\s|$)"#, with: "\n", options: .regularExpression).split(separator: "\n").map(String.init)
        return sentences.contains { sentence in
            pattern.matches(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)).contains { found in
                guard let range = Range(found.range, in: sentence) else { return false }
                func has(_ pattern: String, _ part: Substring) -> Bool { part.range(of: pattern, options: .regularExpression) != nil }
                if has(#"\b(?:na proxima (?:etapa|tela|pagina)|(?:on|at|in) the next (?:step|screen|page))\b[^,;]*$"#, sentence[..<range.lowerBound])
                    || has(#"^[^,;]*\b(?:na proxima (?:etapa|tela|pagina)|(?:on|at|in) the next (?:step|screen|page))\b"#, sentence[range.upperBound...]) { return false }
                let rest = sentence[range.upperBound...]
                let limitsAmount = has(#"^ *(?:(?:so|somente|apenas|only) +)?"# + money, rest)
                let denied = limitsAmount ? denial : denial + #"|\b(?:so|somente|apenas|only)\b"#
                return !has("(?:" + denied + ")" + #"(?: +[\w']+){0,2} *$"#, sentence[..<range.lowerBound]) && !(has(#"\bno (?:\w+ )?$"#, sentence[..<range.lowerBound]) && has("^" + english, sentence[range])) && !has(denied, sentence[range]) && !has(#"^\w*,? (?:nada|nothing)\b"#, rest)
                    && (limitsAmount || !has(#"^\w*,? (?:so|somente|apenas|only)\b"#, rest))
            }
        }
    }
    private static let denial = #"(?:\b(?:nao|nunca|nada|nenhum|nenhuma|nem|sem|not|never|nothing|none|without|no(?= "# + english + #"))|n't)\b(?! +cancel)"#
    /// "No" is "in the" in Portuguese: only these make it a denial.
    private static let english = #"(?:\w+ )?(?:charges?|payments?|orders?|purchases?|billing|fees?|costs?|money|renewals?|bills?)\b"#

    /// Every pattern below has one of these in it.
    private static let stems = [
        "pix", "transfer", "cobr", "debit", "fatur", "descont", "lancad", "pag", "compra", "contrat", "assin", "gasta", "autoriz", "concord", "aceit", "consent", "usa", "cartao", "saldo", "pedido", "custa", "cost", "depois", "apos", "mensalidade", "anuidade",
        "taxa", "charg", "bill", "deduct", "invoic", "pay", "purchas", "buy", "agree", "accept", "authori", "using", "your", "then", "after", "fee", "commit", "order", "card", "balance", "subscription", "plan", "renov", "renew",
    ]
    private static let money = #"(?:r\$|us\$|\$|€|£) ?\d[\d.,]*"#
    private static let charging = try? NSRegularExpression(pattern: #"\b(?:"# + [
        // "Você será cobrado", "O valor é debitado", "Cobraremos", "Vamos usar o cartão".
        #"(?:sera|serao|seras|vai ser|vao ser|esta sendo|e|sao) (?:\w+mente )?(?:cobrad|debitad|faturad|descontad|lancad)[oa]s?"#,
        #"(?:vamos|iremos|vai|vao|ira|irao) (?:cobrar|debitar|faturar|descontar|pagar)"#, #"(?:cobra|debita|fatura|desconta)(?:remos|mos|ra|rao)"#,
        #"(?:cobrad|debitad|faturad|descontad)[oa]s? (?:hoje|agora|imediatamente|automaticamente|no|na|do|da|em)"#,
        #"(?:hoje|agora)[: ]+(?:sera )?cobrad[oa]"#, #"voce (?:pagara|paga|esta pagando|compra|esta comprando|contrata|assina)(?! menos)"#, #"voce (?:gastara|gasta)"#,
        #"(?:pagamento|cobranca|debito|compra|pedido) (?:sera|e|vai ser) (?:\w+mente )?(?:feit|finalizad|concluid|efetuad|efetivad|realizad|processad|confirmad|enviad|lancad)[oa]"#,
        #"(?:pix|transferencia)(?: de "# + money + #")? (?:sera|vai ser) (?:enviad|realizad|efetuad|confirmad)[oa]"#,
        #"(?:vamos|iremos|vai|ira) transferir "# + money, #"voce confirma (?:esta|essa|a) transferencia"#,
        // "Aceitamos Pix no fim da compra" is what the shop takes.
        #"(?:autoriz|concord|aceit(?!amos)|consent|contrat)\w*\b.{0,60}\b(?:cobranca|cobrancas|cobrar|debitar|debito|pagar|pagamento|compra|plano pago|assinatura paga)"#,
        #"(?:usaremos|vamos usar|usamos) (?:o |a )?(?:seu |sua )?(?:cartao|saldo|forma de pagamento)"#,
        // "You'll be billed", "We will bill your card", "Your order will be placed".
        #"(?<!amount to )(?<!total to )(?:be|is|are|get|being) (?:\w+ly )?(?:charged|billed|debited|deducted|invoiced)"#, #"(?:will|'ll|going to|may|are) (?:\w+ly )?(?:charge|charging|bill|billing|debit|deduct|pay|paying|purchase|buy)"#,
        #"(?:charged|billed|debited|deducted) (?:today|now|immediately|automatically|to|from)"#,
        #"(?:charge|bill|debit)s? (?:your|the|my) (?:card|account|credit|debit|payment|wallet|paypal|balance)"#, #"you (?:pay|buy|purchase)(?! less)"#, #"(?:we|we'll) (?:charge|bill|debit)"#,
        #"(?:payment|order|purchase|charge|transaction) (?:will be|is|gets) (?:\w+ly )?(?:placed|completed|final|made|taken|processed|submitted|collected|due|applied)"#,
        #"(?:authoriz|authoris|agree|consent|(?<!we )accept)\w*\b.{0,60}\b(?:charge|charges|pay|payment|payments|purchase|bill|debit)"#, #"(?:pay|paying) \S*\d\S* (?:today|now)"#,
        #"(?:uses?|using) your (?:saved )?(?:card|balance|payment method)"#,
        // "A cobrança acontece na hora", "Sai do seu saldo", "Depois, R$ 9,90/mês", "Ao continuar, você finaliza a compra".
        #"(?:cobranca|debito|pagamento) (?:acontece|ocorre|no ato|na hora|unico|unica|imediat[oa])"#, #"(?:sai|saira|sairao) d[oa] (?:seu|sua) (?:saldo|conta|cartao|limite)"#,
        #"voce (?:finaliza|conclui|faz|realiza|efetua|fecha) (?:a |o |sua |seu |uma |um )?(?:compra|pedido|pagamento)"#, #"(?:clique|toque|click|tap|continue|continuar) (?:aqui |here )?(?:para|to) (?:pagar|pay|be charged)"#,
        #"(?:isso custa|this costs|will cost) "# + money, #"(?:depois|then)(?! d[eoa]\b),? (?:\w+ ){0,2}"# + money, #"(?:apos|after)\b[^,]{1,24}, "# + money, #"(?:mensalidade|anuidade) (?:de |e )?"# + money,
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
        // "O app cobra R$ 9,90 por mês" is also in the news.
        #"(?:cobra|cobram) "# + money,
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
