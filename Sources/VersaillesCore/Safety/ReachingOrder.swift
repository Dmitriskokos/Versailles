import Foundation

/// What the last sentence of the person asks to submit, share, attach or clear, said whole: the act, the thing and with whom.
///
/// It is read apart from `RequestIntent`, and by a short closed list: a word that is not in it, a "não", a condition, a time or somebody
/// else's words leave no order at all, and the step asks as it always did.
enum ReachingOrder: Hashable {
    /// "Envia o formulário".
    case submit
    /// "Se inscreve na newsletter".
    case enroll
    /// "Clica em cadastrar": the name of the button, whole.
    case press([String])
    case share(thing: [String], person: [String])
    case attach
    /// What is said after "limpa".
    case clear([String])

    /// Only the last line counts, and in it the last order of each kind: "compartilha com qualquer pessoa", then "compartilha só com a Ana".
    static func last(in requestText: String?) -> [ReachingOrder] {
        guard let line = requestText?.split(separator: "\n").last(where: { $0.contains(where: \.isLetter) }) else { return [] }
        let text = SafetyTextAnalysis.normalized(String(line)).replacingOccurrences(of: "e-mail", with: "email")
        let words = RequestIntent.words(text)
        // After a colon or inside quotation marks are the words of somebody else, or of a message.
        guard !text.contains(where: { ":\"“”«»".contains($0) }), holding.isDisjoint(with: words), !words.contains(where: { $0.first?.isNumber == true }),
              !text.contains("?") || !asking.isDisjoint(with: words) else { return [] }
        var orders: [ReachingOrder] = []
        for piece in text.split(whereSeparator: { ".,;!?".contains($0) }).flatMap({ RequestIntent.words(String($0)).split(whereSeparator: ["e", "and"].contains) }) {
            let said = piece.drop(while: leading.contains).trimmingSuffix(closing.contains)
            guard let verb = said.first else { continue }
            if let order = order(Array(said)) {
                orders.removeAll { $0.kind == order.kind }
                orders.append(order)
            } else if !preparing.contains(verb), orders.isEmpty || RequestIntent(said.joined(separator: " ")).acts.isEmpty {
                return []
            }
        }
        return orders
    }

    /// What a step that does this is asked for. A step has one of them, and nothing else.
    var reasons: Set<SafetyReason> {
        switch self {
        case .submit, .enroll: [.submit, .send]
        case .press: [.submit]
        case .share: [.sharing]
        case .attach: [.upload]
        case .clear: [.permanentDelete]
        }
    }

    private var kind: Int {
        switch self {
        case .submit, .enroll, .press: 0
        case .share: 1
        case .attach: 2
        case .clear: 3
        }
    }

    private static func order(_ words: [String]) -> ReachingOrder? {
        let isPronoun = ["se", "me"].contains(words[0]), said = isPronoun ? words.dropFirst() : words[...]
        guard let verb = said.first else { return nil }
        let rest = Array(said.dropFirst().drop(while: only.contains))
        if enrolling.contains(verb) || verb == "sign" && rest.contains("up") {
            return ofANewsletter.isSuperset(of: rest) && !newsletters.isDisjoint(with: rest) ? .enroll : nil
        }
        guard !isPronoun else { return nil }
        if submitting.contains(verb) {
            return verb == "submit" && rest == ["it"] || ofAForm.isSuperset(of: rest) && !forms.isDisjoint(with: rest) ? .submit : nil
        }
        if ActionVerbs.share.contains(verb) { return sharing(rest) }
        if RequestIntent.pressVerbs.contains(verb), !RequestIntent.playingVerbs.contains(verb) {
            let name = rest.drop(while: beforeAButton.contains)
            return name.isEmpty ? nil : .press(Array(name))
        }
        if attaching.contains(verb) || ["faz", "faca", "fazer"].contains(verb) && rest.first == "upload" {
            let what = attaching.contains(verb) ? rest : Array(rest.dropFirst())
            return ofAFile.isSuperset(of: what) && what.count(where: files.contains) == 1 ? .attach : nil
        }
        return ActionVerbs.clear.contains(verb) && PermanentErasure.clearedForGood(rest[...]) != nil ? .clear(rest) : nil
    }

    /// "Esse arquivo com a Ana", "com a Ana esse arquivo", "it only with Ana".
    private static func sharing(_ rest: [String]) -> ReachingOrder? {
        guard let with = rest.firstIndex(where: ["com", "with"].contains) else { return nil }
        var thing = Array(rest[..<with].trimmingSuffix(only.contains)), person = Array(rest[(with + 1)...].drop(while: articles.contains))
        if let after = person.firstIndex(where: pointing.contains) {
            thing += person[after...]
            person.removeSubrange(after...)
        }
        guard !person.isEmpty, ["me", "mim", "you", "voce"].allSatisfy({ !person.contains($0) }), ReachingPlace.notShared.isDisjoint(with: thing) else { return nil }
        return .share(thing: thing, person: person)
    }

    // MARK: Words

    /// Any of them leaves a doubt about what, or when.
    private static let holding: Set<String> = [
        "nao", "sem", "nunca", "nem", "jamais", "evita", "evite", "evitar", "dont", "don", "doesn", "didn", "not", "never", "without",
        "quando", "caso", "assim", "enquanto", "if", "unless", "when", "whenever", "until", "once", "while", "soon", "breve",
        "depois", "apos", "antes", "after", "before", "amanha", "tarde", "noite", "tomorrow", "later", "tonight", "hoje", "today",
    ]
    private static let asking: Set<String> = ["pode", "podes", "poderia", "consegue", "can", "could", "would", "will"]
    private static let only: Set<String> = ["so", "somente", "apenas", "only", "just"]
    private static let closing: Set<String> = ["agora", "ja", "now", "por", "favor", "please", "ai", "aqui", "here", "obrigado", "obrigada", "thanks"]
    private static let leading = closing.union(asking).union(only).union([
        "ok", "okay", "sim", "yes", "versailles", "hey", "ei", "voce", "vc", "you", "quero", "queria", "preciso", "eu", "i", "want", "need", "to",
    ])
    /// What is done first, and quotes nobody: "abre o Drive e compartilha…".
    private static let preparing = ActionVerbs.forms(["abrir", "preencher", "marcar", "selecionar", "escolher"]).union(["open", "fill", "select", "choose", "check", "go", "vai", "va"])

    private static let articles: Set<String> = ["o", "a", "the", "meu", "minha", "my"]
    private static let pointing: Set<String> = ["esse", "essa", "este", "esta", "this", "that"]
    private static let places: Set<String> = ["de", "do", "da", "desse", "dessa", "deste", "desta", "no", "na", "nesse", "nessa", "of", "on", "in", "site", "pagina", "page"]
    private static let beforeAButton = articles.union(["em", "no", "na", "on", "botao", "button"])
    private static let submitting = ActionVerbs.forms(["enviar", "mandar", "submeter"]).union(["submit", "send"])
    private static let forms: Set<String> = ["formulario", "form", "questionario", "questionnaire"]
    private static let ofAForm = forms.union(articles).union(pointing).union(places).union(["contato", "contact"])
    private static let enrolling = ActionVerbs.forms(["inscrever", "cadastrar", "registrar"]).union(["subscribe", "register"])
    static let newsletters: Set<String> = ["newsletter", "newsletters", "informativo"]
    private static let ofANewsletter = newsletters.union(articles).union(pointing).union(places).union(["me", "up", "for", "to"])
    private static let attaching = ActionVerbs.forms(["anexar"]).union(["attach", "upload"])
    private static let files: Set<String> = ["foto", "imagem", "arquivo", "documento", "pdf", "video", "photo", "picture", "image", "file", "document"]
    private static let ofAFile = files.union(articles).union(pointing).union(places).union(["email", "mensagem", "message", "to", "ao"])
    /// Words that name no thing in particular.
    static let anyThing = files.union(articles).union(pointing).union(["it", "isso", "isto", "um", "uma"])
}

private extension Collection where Element == String, SubSequence == ArraySlice<String> {
    func trimmingSuffix(_ isOut: (String) -> Bool) -> ArraySlice<String> {
        var rest = self[...]
        while let last = rest.last, isOut(last) { rest = rest.dropLast() }
        return rest
    }
}
