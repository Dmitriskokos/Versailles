import Foundation

/// A form of a page with nothing in it but a few common fields, which "envia o formulário" sends without a question when "Enviar ou publicar"
/// is off (the owner's decision, 26/12/2026).
///
/// Everything here is a short list of what is known: a field, a button, a sentence or an order that is not in it leaves the question.
public enum PlainForm: Sendable, Hashable {
    case form
    /// One field, for an e-mail, and "Inscrever".
    case newsletter

    // MARK: The step

    /// Whether the last sentence of the person asks for exactly this click, on such a form.
    static func releases(_ step: ActionStep, reasons: [SafetyReason], context: SafetyContext, requestText: String?) -> Bool {
        let target = context.target
        guard let form = target.plainForm, isASubmission(step, reasons: reasons, button: target.element), asked(in: requestText) == form else { return false }
        return target.sensitiveFlows.isSubset(of: [.messaging]) && DialogPurpose.of(step.action, target: target) == nil && target.isWebPage
            && !target.isShellSurface && !target.isSystemSettingsSurface && !target.isPasswordManagerSurface && !target.isSystemSecurityDialog && !target.isOwnConfirmationUI
    }

    /// Whether what is around `step` may let it run, so it is worth reading again.
    public static func mayRelease(_ step: ActionStep, reasons: [SafetyReason], button: ScreenElement?, requestText: String?) -> Bool {
        isASubmission(step, reasons: reasons, button: button) && asked(in: requestText) != nil
    }

    private static func isASubmission(_ step: ActionStep, reasons: [SafetyReason], button: ScreenElement?) -> Bool {
        guard step.origin != .untrusted, ConfirmationCategoryPolicy.isClickLike(step.action), let button, button.role == .button else { return false }
        let own = Set(reasons).subtracting([.contaminatedSession])
        // "Inscrever-se" is also the button of a paid plan, and is taken for one.
        return own == [.send] || own == [.submit] || own == [.payment, .purchase] && isNamed(button, in: enrolling)
    }

    // MARK: The order

    /// What the last line asks for, when it is that order and not one word more.
    static func asked(in requestText: String?) -> PlainForm? {
        let order = lastOrder(in: requestText).filter { !articles.contains($0) }.joined(separator: " ")
        return formOrders.contains(order) ? .form : newsletterOrders.contains(order) ? .newsletter : nil
    }

    /// The words of the last line, without the courtesies around them. None when it asks a question or quotes somebody.
    static func lastOrder(in requestText: String?, isPlain: (Character) -> Bool = \.isLetter) -> [String] {
        guard let line = requestText?.split(whereSeparator: \.isNewline).last(where: { $0.contains(where: \.isLetter) }) else { return [] }
        let text = SafetyTextAnalysis.normalized(String(line))
        guard text.allSatisfy({ isPlain($0) || " ,.!-".contains($0) }) else { return [] }
        var said = RequestIntent.words(text)[...]
        while let first = said.first, courtesy.contains(first) || first == "pode" { said.removeFirst() }
        while let last = said.last, courtesy.contains(last) { said.removeLast() }
        return Array(said)
    }

    // MARK: The page

    /// What `button` sends, when all of the page is known. `near`: what is around it, read now; `page`: the whole reading the step was made on.
    public static func around(_ button: ScreenElement, near: [ScreenElement], page: [ScreenElement]) -> PlainForm? {
        guard let near = insideThePage(near), let page = insideThePage(page), let place = near.first(where: { $0.id == button.id }), place.role == .button,
              names(of: place) == names(of: button), isPlain(near, besides: button, isNear: true), isPlain(page, besides: button, isNear: false) else { return nil }
        let fields = near.filter { RiskClassifier.isTextInput($0) || $0.role == .popUpButton }
        if isNamed(button, in: enrolling), fields.count == 1, fields[0].role == .textField, isNamed(fields[0], in: emails) { return .newsletter }
        // A form asks who the person is. A conversation and an e-mail do not.
        return isNamed(button, in: enrolling.union(sending)) && fields.contains { $0.role == .textField && isNamed($0, in: people) } ? .form : nil
    }

    private static func isPlain(_ elements: [ScreenElement], besides button: ScreenElement, isNear: Bool) -> Bool {
        var field: Int?
        return elements.allSatisfy { element in
            // What is written inside a field is not what the page says.
            if let depth = field, element.depth > depth { return [.staticText, .menu, .menuItem].contains(element.role) }
            field = RiskClassifier.isTextInput(element) || element.role == .popUpButton ? element.depth : nil
            if [element.rawRole, element.subrole].contains("AXSecureTextField") || element.subrole == "AXApplicationLog" { return false }
            switch element.role {
            case .textField, .textArea, .comboBox:
                return isAnEmptySearch(element) && !isNear || isNamed(element, in: fieldNames) && isOrdinary(element.value ?? "")
            case .popUpButton: return isNamed(element, in: choices)
            case .checkbox, .radio: return ["0", "false", "off"].contains(element.value?.lowercased())
            case .slider: return false
            case .row where isNear && element.isSelected, .cell where isNear && element.isSelected: return false
            case .button, .menuItem, .menu, .tab: if isNear, element.id != button.id { return isNamed(element, in: harmless) }
            default: break
            }
            return element.id == button.id || [element.title, element.label, element.value, element.help].allSatisfy { saysNothingMore($0 ?? "", isNear: isNear) }
        }
    }

    /// The page itself is out, with its title, and so are the bars of the browser.
    private static func insideThePage(_ elements: [ScreenElement]) -> [ScreenElement]? {
        guard let page = elements.firstIndex(where: { $0.rawRole == "AXWebArea" }) else { return nil }
        return Array(elements[(page + 1)...].prefix { $0.depth > elements[page].depth })
    }

    private static func isAnEmptySearch(_ field: ScreenElement) -> Bool { field.subrole == "AXSearchField" && (field.value ?? "").isEmpty }

    private static func isOrdinary(_ value: String) -> Bool {
        !PaymentAndIdentityData.containsBlockedValue(value) && value.count(where: { "•●∙◦⦁*".contains($0) }) < 3
    }

    /// Whether all that names `element` is in `known`. One with no name is not.
    private static func isNamed(_ element: ScreenElement, in known: Set<String>) -> Bool {
        let all = names(of: element)
        guard !all.isEmpty, all.allSatisfy(known.contains) else { return false }
        return !RiskClassifier.isTextInput(element) || [element.placeholder, element.help].allSatisfy { text in
            guard let text, !text.isEmpty else { return true }
            return known.contains(name(text)) || all.allSatisfy(emails.contains) && text.wholeMatch(of: /[\w.]+@[\w.]+/) != nil
        }
    }

    static func names(of element: ScreenElement) -> [String] {
        let own = [element.title, element.label].compactMap { $0 }.filter { !$0.isEmpty }
        // Many a field is named only by the words that go away when somebody writes in it.
        return (own.isEmpty && RiskClassifier.isTextInput(element) ? [element.placeholder ?? ""] : own).map(name)
    }

    static func name(_ text: String) -> String {
        RequestIntent.words(SafetyTextAnalysis.normalized(text)).filter { !articles.contains($0) && !filling.contains($0) }.joined(separator: " ")
    }

    /// A short title may name anything but money, an agreement or an account. A sentence tells what sending does, so all its words are known.
    private static func saysNothingMore(_ text: String, isNear: Bool) -> Bool {
        let text = SafetyTextAnalysis.normalized(text), words = RequestIntent.words(text)
        guard !words.isEmpty || !text.contains(where: { "$€£¥".contains($0) }) else { return false }
        if SecretPatternMatcher.containsMatch(regex: costs, in: text) || SecretPatternMatcher.containsMatch(regex: recipients, in: text) { return false }
        guard isNear else { return true }
        if SecretPatternMatcher.containsMatch(regex: consequences, in: text) || SecretPatternMatcher.containsMatch(regex: joined, in: text) { return false }
        return words.count <= 4 && text.last.map(".!?:".contains) != true || words.allSatisfy(sentence.contains)
    }

    // MARK: Words

    private static let courtesy: Set<String> = ["ok", "okay", "sim", "yes", "versailles", "hey", "ei", "agora", "ja", "now", "por", "favor", "please", "obrigado", "obrigada", "thanks"]
    static let articles: Set<String> = ["o", "a", "os", "as", "um", "uma", "esse", "essa", "este", "esta", "the", "this", "de", "do", "da", "dos", "das", "of", "se"]
    /// Beside the name of a field.
    private static let filling: Set<String> = [
        "seu", "sua", "your", "digite", "informe", "escreva", "insira", "preencha", "enter", "type", "aqui", "here", "obrigatorio", "obrigatoria", "required", "opcional", "optional",
    ]

    private static func all(_ verbs: [String], _ things: [String]) -> Set<String> { Set(verbs.flatMap { verb in things.map { "\(verb) \($0)" } }) }

    private static let formOrders = all(["envia", "envie", "enviar", "manda", "mande", "mandar", "submete", "submeta", "submeter", "submit", "send"],
                                        ["formulario", "form", "formulario contato", "contact form", "formulario inscricao", "formulario pagina", "formulario site"])
        .union(all(["faz", "faca", "fazer"], ["inscricao", "cadastro", "minha inscricao", "meu cadastro"])).union(["sign me up", "sign up"])
    private static let newsletterOrders = all(["inscreve", "me inscreve", "inscreva", "me inscreva", "assina", "assine", "me cadastra", "me cadastre"], ["na newsletter", "newsletter", "nessa newsletter"])
        .union(["subscribe to newsletter", "subscribe me to newsletter", "sign me up for newsletter", "sign up for newsletter"])

    private static let sending: Set<String> = [
        "enviar", "enviar formulario", "enviar inscricao", "enviar cadastro", "enviar mensagem", "cadastrar", "registrar", "fazer inscricao", "fazer cadastro",
        "submit", "submit form", "send", "send form", "send message", "register", "sign up", "sign me up",
    ]
    private static let enrolling: Set<String> = ["inscrever", "inscreva", "me inscrever", "subscribe"]
    private static let harmless: Set<String> = ["cancelar", "limpar", "limpar formulario", "voltar", "cancel", "reset", "clear", "clear form", "back"]

    private static let emails: Set<String> = ["email", "e mail", "endereco email", "endereco e mail", "email address", "e mail address"]
    private static let people: Set<String> = ["nome", "nome completo", "nome sobrenome", "nome e sobrenome", "primeiro nome", "name", "full name", "first name"]
    /// Where a menu may be: what it shows chosen is of no consequence.
    private static let choices: Set<String> = [
        "cidade", "estado", "uf", "pais", "city", "state", "country", "quantidade pessoas", "numero pessoas", "number people", "number guests",
    ]
    private static let fieldNames = emails.union(people).union(choices).union([
        "sobrenome", "ultimo nome", "last name", "surname", "telefone", "celular", "phone", "phone number", "telephone", "empresa", "company", "cargo", "job title",
        "mensagem", "message", "comentario", "comentarios", "comment", "comments", "assunto", "subject", "data evento", "event date", "date event",
    ])
    /// All that a sentence beside the button may be made of.
    private static let sentence = articles.union(filling).union(courtesy).union([
        "campo", "campos", "sao", "com", "marcados", "asterisco", "formulario", "abaixo", "acima", "e", "ou", "para", "em", "no", "na", "nos", "nas", "nossa", "nosso", "nossas", "nossos",
        "entre", "entraremos", "entrar", "contato", "fale", "conosco", "gente", "equipe", "responderemos", "retornaremos", "respondemos", "breve", "logo", "voce", "receba", "receber",
        "novidades", "newsletter", "email", "mail", "tem", "alguma", "duvida", "duvidas", "sugestao", "sugestoes", "mande", "envie", "mensagem", "nome", "telefone", "faca", "inscricao",
        "field", "fields", "are", "is", "marked", "with", "asterisk", "form", "below", "above", "and", "or", "to", "in", "on", "our", "us", "we", "will", "get", "touch", "back", "you", "soon",
        "contact", "team", "reply", "send", "fill", "out", "message", "question", "questions", "have", "any", "receive", "news", "name", "phone", "for", "up", "sign",
    ])

    private static func pattern(_ text: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: text) }
    private static let costs = pattern(#"[$€£¥]|\b(brl|usd|eur|reais|dolar(es)?|dollars?|euros?|por mes|ao mes|por ano|ao ano|mensa(l|is|lidades?)|anua(l|is|idades?)|per (month|year)|monthly|yearly|taxas?|tarifas?|fees?|cobr[aeo]\w*|charg\w+|pag(ar|a|o|ue|amentos?)|payments?|pay|paid|bill(ed|ing)|precos?|prices?|custos?|custa|costs?|debit\w*)\b"#)
    private static let recipients = pattern(#"^(para|to|cc|cco|bcc|destinatarios?|recipients?)\s*(:|$)"#)
    private static let consequences = pattern(#"\b(termos?|terms?|regulamentos?|condicoes|conditions?|contratos?|contracts?|politicas?|polic(y|ies)|conc?ord\w+|aceit\w+|autoriz\w+|agree\w*|accept\w*|authori[sz]\w+|consent\w*|contas?|accounts?|cancel\w+|encerr\w+|exclu\w+|apag\w+|delet\w+|clos(e|es|ing)|compartilh\w+|shar(e|es|ed|ing)|credit\w*|cartao|cartoes|cards?|senhas?|passwords?|acessos?|access|convi\w+|invit\w+)\b"#)
    /// An address, a file, a time or a value: "cv.pdf", "ana@example.com", "29,90". A year is part of the name of an event.
    private static let joined = pattern(#"\w[.@/,:]\w|@|\b(?!20\d\d\b)\w*\d"#)
}
