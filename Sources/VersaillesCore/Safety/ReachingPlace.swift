import Foundation

/// What is around a step that submits a form, shares, attaches or clears, read at the moment of the press. Whatever it shows besides what
/// was said asks. Text of the screen is in it, so it is not encoded.
public struct ReachingPlace: Sendable, Hashable {
    private var dialog: String
    /// The dialog, the form or what is beside the button.
    private var near: [ScreenElement]
    /// Sending there pays, erases or accepts something.
    private var doesMore: Bool
    private var takesASecret: Bool
    /// The same, beside the button.
    private var asksForASecret: Bool
    private var isUnread: Bool
    private var letsSomebodyIn: Bool

    /// - Parameters:
    ///   - dialog: what the dialog around the button says; nil when there is none.
    ///   - near: what is around the button, in reading order.
    ///   - page: the whole screen.
    ///   - fields: the text fields of the page, when some of it was left out.
    ///   - takesASecret: a field of the screen is known to be a protected one.
    ///   - isUnread: something beside the button was not read.
    ///   - letsSomebodyIn: the dialog gives access to somebody.
    public init(
        dialog: String? = nil, near: [ScreenElement] = [], page: [ScreenElement] = [], fields: [ScreenElement] = [], takesASecret: Bool = false, isUnread: Bool = false, letsSomebodyIn: Bool = false
    ) {
        self.dialog = SafetyTextAnalysis.normalized(dialog ?? "")
        self.near = near
        self.isUnread = isUnread
        self.letsSomebodyIn = letsSomebodyIn
        asksForASecret = Self.hasASecret(near)
        self.takesASecret = takesASecret || asksForASecret || Self.hasASecret(page) || Self.hasASecret(fields)
        let readings = page.isEmpty ? [near] : [near, page]
        doesMore = readings.contains { SendingPlace.doesMoreThanSend(dialog: dialog, elements: $0) }
            || (Self.texts(near) + [self.dialog]).contains(where: Self.speaksOfTerms)
            || Self.texts(page.filter { $0.role == .staticText }).contains { Self.speaksOfTerms($0) && SafetyTextAnalysis.containsAnyTerm($0, Self.binding) }
    }

    /// Whether what is there is what `order` says and nothing more, for the button pressed.
    func holdsOnly(_ order: ReachingOrder, button: ScreenElement?) -> Bool {
        guard !asksForASecret, !isUnread else { return false }
        let shown = Self.texts(near.filter { $0.role == .staticText || Self.isAChoiceMade($0) }) + [dialog]
        if case .clear = order { return !shown.contains { SecretPatternMatcher.containsMatch(regex: Self.signingOut, in: $0) } }
        let isForAnyone = shown.contains { Self.namesAnyone($0) }
        guard !doesMore, !takesASecret else { return false }
        if case let .share(thing, person) = order { return shares(thing, with: person, isForAnyone: isForAnyone, shown: shown, button: button) }
        guard !letsSomebodyIn, !isForAnyone else { return false }
        let fields = inThePage(of: button).filter { RiskClassifier.isTextInput($0) && !SafetyTextAnalysis.isSearchField($0) }
        // In a conversation there is only the message, and who gets it.
        let isAForm = fields.contains { field in field.role != .textArea && Self.recipients.isDisjoint(with: RequestIntent.words(Self.texts([field]).joined(separator: " "))) }
        switch order {
        case .submit, .press: return isAForm
        case .enroll:
            let words = Set(Self.texts(near).flatMap(RequestIntent.words))
            return isAForm && !fields.contains { $0.role == .textArea } && !words.isDisjoint(with: ReachingOrder.newsletters) && words.isDisjoint(with: ["conta", "account"])
        case .attach: return near.count { $0.isSelected && [.row, .cell].contains($0.role) } < 2
        case .share, .clear: return false
        }
    }

    /// What the button and the window say has to be the thing and the person said, both, and nobody and nothing else.
    private func shares(_ thing: [String], with person: [String], isForAnyone: Bool, shown: [String], button: ScreenElement?) -> Bool {
        let specific = Set(thing).subtracting(ReachingOrder.anyThing), saysAnyone = Self.namesAnyone(person.joined(separator: " "))
        let names = Self.texts([button].compactMap { $0 }), words = Set((shown + names).flatMap(RequestIntent.words))
        let ofTheButton = ActionVerbs.share.union(thing).union(person).union(["com", "with", "o", "a", "the"]).union(specific.isEmpty ? ["arquivo", "file"] : [])
        guard ofTheButton.isSuperset(of: names.flatMap(RequestIntent.words)), specific.isSubset(of: words), isForAnyone == saysAnyone,
              Self.wide.subtracting(thing).subtracting(saysAnyone ? ["todos", "all"] : []).isDisjoint(with: words),
              !words.contains(where: { word in Self.roles.contains(where: word.hasPrefix) }), !shown.contains(where: { SafetyTextAnalysis.containsAnyTerm($0, Self.fullAccess) })
        else { return false }
        if saysAnyone { return true }
        func isThem(_ name: String) -> Bool {
            let words = RequestIntent.words(name)
            return words.starts(with: person) && ["e", "and", "ou", "or"].allSatisfy { !words.contains($0) } && !name.contains(where: { ",;&/".contains($0) }) && name.count(where: { $0 == "@" }) < 2
        }
        let written = inThePage(of: button).filter { [.textField, .comboBox].contains($0.role) }.compactMap(\.value).map(SafetyTextAnalysis.normalized)
            .filter { !$0.isEmpty && !$0.contains("://") }
        let picked = near.filter { $0.isSelected && [.row, .cell].contains($0.role) || $0.role == .checkbox && Self.isAChoiceMade($0) && !Self.onlyNotifies($0) }.flatMap { item in
            let own = Self.texts([item], withValue: false)
            return own.isEmpty ? Self.texts(near.filter { $0.parent == item.id }) : own
        }
        // "Compartilhar com Bob", in the title or beside it.
        let isWithSomebodyElse = (Self.texts(near.filter { !RiskClassifier.isTextInput($0) }) + names).flatMap { $0.split(whereSeparator: { ".:;!?".contains($0) }) }.contains { sentence in
            let words = RequestIntent.words(String(sentence))
            guard let verb = words.firstIndex(where: ActionVerbs.share.contains), let with = words[verb...].firstIndex(where: ["com", "with"].contains) else { return false }
            let whom = words[(with + 1)...].drop { ["o", "a", "the"].contains($0) }
            return !whom.isEmpty && !whom.starts(with: person) && !Self.people.contains(whom.first ?? "")
        }
        return !isWithSomebodyElse && (written + picked).allSatisfy(isThem)
            && (!(written + picked).isEmpty || (shown + names).contains { Self.contains(person, in: RequestIntent.words($0)) })
    }

    /// Without the bar of the browser, when the button is in the page.
    private func inThePage(of button: ScreenElement?) -> [ScreenElement] {
        guard let page = near.firstIndex(where: { $0.rawRole == "AXWebArea" }), let place = near.firstIndex(where: { $0.id == button?.id }), place > page else { return near }
        return Array(near[page...])
    }

    // MARK: Reading

    /// Whether `text` speaks of anyone at all.
    static func namesAnyone(_ text: String) -> Bool { SafetyTextAnalysis.containsAnyTerm(text, anyone) }

    private static func texts(_ elements: [ScreenElement], withValue: Bool = true) -> [String] {
        elements.flatMap { [$0.title, $0.label, withValue && !RiskClassifier.isTextInput($0) ? $0.value : nil] }.compactMap { $0.map(SafetyTextAnalysis.normalized) }.filter { !$0.isEmpty }
    }

    private static func contains(_ name: [String], in words: [String]) -> Bool { words.indices.contains { words[$0...].starts(with: name) } }

    /// What a control shows as chosen. A menu that says what is chosen is often a plain button on a page.
    private static func isAChoiceMade(_ element: ScreenElement) -> Bool {
        switch element.role {
        case .popUpButton, .comboBox, .button: true
        case .radio, .checkbox: !["0", "false", "off"].contains(element.value?.lowercased())
        default: false
        }
    }

    private static func onlyNotifies(_ box: ScreenElement) -> Bool { texts([box]).contains { SafetyTextAnalysis.containsAnyTerm($0, ["notificar", "avisar", "notify"]) } }

    private static func speaksOfTerms(_ text: String) -> Bool { SafetyTextAnalysis.containsAnyTerm(text, terms) }

    /// Whether some field takes a password, a document, a card, health or income data: by its kind, its name, what hides in it, or what is
    /// written beside it, in a page inside the page too. One that nothing names may be any of them.
    private static func hasASecret(_ elements: [ScreenElement]) -> Bool {
        elements.indices.contains { place in
            let field = elements[place]
            if [field.rawRole, field.subrole].contains("AXSecureTextField") { return true }
            guard RiskClassifier.isTextInput(field) else { return false }
            let names = [field.title, field.label, field.placeholder, field.help].compactMap { $0 }.filter { !$0.isEmpty }
            if (names + [field.value ?? ""]).contains(where: isMasked) || names.contains(where: { SecretPatternMatcher.containsMatch(regex: shape, in: $0) }) || PaymentAndIdentityData.isBlockedField(field, flows: [.checkout])
                || names.contains(where: { SafetyTextAnalysis.containsAnyTerm(SafetyTextAnalysis.normalized($0), secrets + ["documento", "pin"]) }) { return true }
            let beside = elements.indices.filter { other in
                other != place && !RiskClassifier.isTextInput(elements[other]) && (abs(other - place) <= 4 || field.frame.flatMap { mine in
                    elements[other].frame.map { elements[other].role == .staticText && ComposerNeighborhood.gap(mine, $0) <= 60 }
                } == true)
            }.map { elements[$0] }
            // A button beside it names no field.
            return names.isEmpty && texts(beside.filter { $0.role != .button }).isEmpty
                || texts(beside).contains { SafetyTextAnalysis.containsAnyTerm($0, secrets + PaymentAndIdentityData.fieldTerms) }
        }
    }

    private static func isMasked(_ text: String) -> Bool { text.count { "•●∙◦⦁*".contains($0) } > 2 }
    /// The example of a number: "000.000.000-00".
    private static let shape = try? NSRegularExpression(pattern: #"([0xX#_9]{3}[ .-]){2}|[0xX#_]{4}"#)

    // MARK: Words

    private static let secrets = [
        "senha", "password", "passcode", "codigo de verificacao", "verification code", "social security", "ssn", "driver license", "cartao", "identidade", "cnh",
        "saude", "health", "medico", "medica", "medical", "diagnostico", "diagnosis", "renda", "salario", "income", "salary", "assinatura", "signature",
    ]
    private static let terms = ["termos", "terms", "regulamento", "condicoes", "conditions", "contrato", "politica", "policy"]
    private static let binding = ["aceitar", "aceita", "aceito", "aceitacao", "aceite", "concorda", "concordo", "implica", "sujeito", "sujeita", "agree", "accept", "acceptance", "implies", "subject"]
    private static let recipients: Set<String> = ["para", "to", "cc", "cco", "bcc", "destinatario", "destinatarios", "recipient", "recipients"]
    private static let people: Set<String> = ["pessoas", "people", "outras", "others", "alguem", "someone", "quem"]
    private static let roles = ["admin", "edit", "edic", "propriet", "owner", "gerent", "manager", "escrita", "write", "modificar", "modify"]
    private static let fullAccess = ["acesso total", "controle total", "full access", "full control", "fazer alteracoes", "make changes"]
    /// More than one thing, or more than one person.
    private static let wide: Set<String> = [
        "pasta", "pastas", "folder", "folders", "arquivos", "files", "itens", "items", "contatos", "contacts", "todos", "todas", "tudo", "all", "everything", "entire", "inteiro", "inteira",
    ]
    private static let anyone = [
        "qualquer pessoa", "qualquer um", "todo mundo", "todos com o link", "todos na internet", "na web", "publico", "publica", "publicamente", "anyone", "anybody",
        "everyone", "everybody", "public", "publicly", "on the web", "to the web",
    ]
    private static let signingOut = try? NSRegularExpression(pattern: [
        #"\b(sair|saira|sairao|sai|desconect\w*|deslog\w*)\b"#, #"\bencerr\w* .{0,20}\bsess"#, #"\b(log|sign)(s|ged|ed|ging|ing)?( you)? out\b"#,
        #"\btodos os (seus |outros )?(dispositivos|aparelhos)\b"#, #"\ball (of )?(your )?(other )?devices\b"#,
    ].joined(separator: "|"))
    /// Shared, it shows the screen or where somebody is, or lets somebody in.
    static let notShared: Set<String> = [
        "tela", "telas", "ecra", "localizacao", "local", "senha", "senhas", "acesso", "conta", "login", "wifi", "internet", "audio", "camera", "microfone",
        "screen", "screens", "location", "password", "passwords", "access", "account", "wi", "microphone",
    ]
}
