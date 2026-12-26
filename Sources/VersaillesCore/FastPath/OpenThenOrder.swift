import Foundation

/// "Abre X e …" whose rest is one obvious thing for X: a folder of the system in the file manager, a page or a web search in a browser, some words to
/// write in an application of notes or documents. With anything else after the opening, that part is for the model, on the screen it leaves.
extension FastPathEngine {
    /// Every step of "abre o Finder e abre a pasta Downloads" and "abre o Chrome e pesquisa gatos". Nil when `rest` is more than that.
    func steps(opening: Action, then rest: String) -> [Action]? {
        guard case let .openApplication(name) = opening, let app = appResolver?.resolveExactApplication(named: name)?.bundleID,
              !rest.contains(where: "\"“”«»".contains) else { return nil }
        let words = TextNormalizer.words(TextNormalizer.normalize(rest))
        let place = Self.placeToGo(words)
        if KnownApplications.isFileManager(app) {
            guard let place else { return nil }
            let saysFolder = words[place].contains { ["pasta", "folder"].contains($0) }
            // The folder brings its own window to the front.
            guard case let .local(folder)? = grammar.folderNamed(rest: (saysFolder ? [] : ["pasta"]) + words[place]) else { return nil }
            return folder
        }
        guard KnownApplications.isBrowser(app) else { return nil }
        if let place {
            let object = OriginalAlignment(words: words, original: rest).originalText(wordRange: place)
            guard case let .local(actions) = grammar.parse(
                normalized: "abre " + words[place].joined(separator: " "), originalRemainder: object.map { "abre " + $0 }, snapshot: nil, lastActionLine: nil),
                actions.count == 1, case .openURL = actions[0] else { return nil }
            return [opening] + actions
        }
        guard let query = webSearchQuery(words: words, original: rest, onSite: false),
              let page = SearchSites.webSearchPage(for: SearchSites.withoutTheArticle(query, asked: words)) else { return nil }
        return [opening, .openURL(page)]
    }

    /// The words that name where "abre a pasta X", "entra no X", "vai pro X" and "go to X" go.
    private static func placeToGo(_ words: [String]) -> Range<Int>? {
        guard let verb = words.first, ["abre", "abra", "abrir", "open", "entra", "entre", "entrar", "vai", "va", "ir", "acessa", "acesse", "acessar", "go"].contains(verb)
        else { return nil }
        let start = words.indices.dropFirst().first {
            !["no", "na", "nos", "nas", "em", "pro", "pra", "pros", "pras", "para", "ao", "to", "into"].contains(words[$0]) && !CompoundRequest.placeDeterminers.contains(words[$0])
        }
        return start.map { $0..<words.count }
    }

    /// "Abre o Notas e escreve comprar pão", "open TextEdit and type draft": as in "escreve nas notas: comprar pão", the words go to a new item of that
    /// application, and never into the one it opens on.
    func openedToWrite(_ said: LiveSpeechTokens) -> TextPlace? {
        let words = said.words
        guard var verb = words.indices.first(where: { !NoteRequest.isLeadIn(words[$0]) }), ["abre", "abra", "abrir", "open"].contains(words[verb]) else { return nil }
        if words[verb] == "open", verb + 1 < words.count, words[verb + 1] == "up" { verb += 1 }
        guard let place = named(in: said, at: verb), place.found.application != nil else { return nil }
        var next = place.end
        for aside in [["pra", "mim"], ["para", "mim"], ["for", "me"]] where NewItemRequest.words(words, at: next, are: aside) { next += aside.count }
        guard next < words.count, said.tokens[next - 1].punctuationAfter || CompoundRequest.connectors.contains(words[next]) else { return nil }
        while next < words.count, CompoundRequest.connectors.contains(words[next]) { next += 1 }
        guard let content = DictatedItem.words(in: said, afterVerbAt: next) else { return nil }
        var found = place.found
        found.content = .words(content)
        return found
    }

    /// The same of what comes after "abre o Notas", which opened `application` while the rest was still being said: "escreve comprar pão". Only when it
    /// `wasInFront` may the cursor there be where the person was writing.
    public func textPlace(in application: AppRef, after rest: String, wasInFront: Bool) -> TextPlace? {
        let kinds = ItemApplications.kinds(madeBy: application.bundleID, on: system)
        guard let bundleID = application.bundleID, let kind = [NewItemKind.note, .document].first(where: kinds.contains),
              let words = DictatedItem.words(in: Self.withoutCourtesy(LiveSpeechTokens(rest)), afterVerbAt: 0) else { return nil }
        return TextPlace(kind: kind, application: FastPathApplication(displayName: application.name, bundleID: bundleID),
                         name: wasInFront ? TextNormalizer.normalize(application.name) : "", content: .words(words))
    }
}

extension DictatedItem {
    private static let writing: Set<String> = ["escreve", "escreva", "escrever", "anota", "anote", "anotar", "write", "jot"]
    private static let typing: Set<String> = ["digita", "digite", "digitar", "type"]

    /// What is written word for word by the order at `verb`: "escreve | comprar pão", "write down | buy milk". Nil of what may ask for a text to be made,
    /// say how it looks or where in the application it goes: a model tells.
    static func words(in said: LiveSpeechTokens, afterVerbAt verb: Int) -> String? {
        guard verb + 1 < said.words.count, writing.union(typing).contains(said.words[verb]) else { return nil }
        let start = verb + (said.words[verb + 1] == "down" ? 2 : 1)
        guard start < said.words.count else { return nil }
        // Read as "dizendo X" is, which may say what of and not the words themselves.
        let opener = ["write", "jot", "type"].contains(said.words[verb]) ? "saying" : "dizendo"
        guard let text = Self.words(afterTheItem: opener + (said.tokens[start - 1].punctuationAfter ? ": " : " ") + said.text(from: start)) else { return nil }
        let words = LiveSpeechTokens(text).words
        guard let first = words.first, !words.contains(where: DirectWriteRequest.followUpWords.contains),
              !DirectWriteRequest.titleIntroducers.contains(where: { title in words.indices.contains { NewItemRequest.words(words, at: $0, are: title) } }),
              !saysHowOrWhere(words) else { return nil }
        return typing.contains(said.words[verb]) || !mayBeToMake(first, words) ? text : nil
    }

    /// "Dicas de viagem", "três motivos pra viajar", "poema", "a shopping list", "algo bonito", "why the sky is blue".
    private static func mayBeToMake(_ first: String, _ words: [String]) -> Bool {
        let counts = first.allSatisfy(\.isNumber) || numbers.contains(first)
        return words.count > 1 && (counts || ["de", "do", "da", "dos", "das", "of", "about", "sobre"].contains(words[1]) && !SearchSites.isInfinitive(first))
            || made.contains(first) || asking.contains(first)
            || WrittenComposition.nouns.contains { $0 == [first] || WrittenComposition.articles.contains(first) && $0.count == 1 && words.contains($0[0]) }
    }

    /// "Bom dia em inglês", "oi três vezes", "comprar pão na lista de compras", "oi no topo".
    private static func saysHowOrWhere(_ words: [String]) -> Bool {
        if ["vezes", "times", "vez", "twice"].contains(words[words.count - 1]) { return true }
        return words.indices.dropLast().contains { at in
            guard TextPlace.prepositions.contains(words[at]) || words[at] == "at" else { return false }
            let next = words[(at + 1)...].drop { CompoundRequest.placeDeterminers.contains($0) }.first ?? ""
            return WritingRequest.isLanguage(next) || looks.contains(next) || places.contains(next)
        }
    }

    private static let numbers: Set<String> = [
        "dois", "duas", "tres", "quatro", "cinco", "seis", "sete", "oito", "nove", "dez", "alguns", "algumas", "varios", "varias", "muitos", "muitas", "mais",
        "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "several", "many", "more", "few",
    ]
    /// What a text is made of, and what says no words at all.
    private static let made: Set<String> = [
        "algo", "alguma", "algum", "qualquer", "coisa", "coisas", "bem", "direito", "bonito", "ideia", "ideias", "dica", "dicas", "motivo", "motivos", "razoes", "nome", "nomes",
        "exemplo", "exemplos", "sugestoes", "opcoes", "topicos", "perguntas", "argumentos", "instrucoes", "receita", "receitas", "passos", "metas", "objetivos", "numeros",
        "something", "anything", "whatever", "stuff", "idea", "ideas", "tip", "tips", "reason", "reasons", "name", "names", "example", "examples", "suggestions", "options",
        "topics", "questions", "arguments", "instructions", "recipe", "recipes", "steps", "goals", "numbers", "nice",
    ]
    private static let asking: Set<String> = [
        "como", "quem", "qual", "quais", "quanto", "quanta", "quantos", "quantas", "onde", "quando", "how", "who", "what", "which", "where", "when", "why",
    ]
    private static let looks: Set<String> = [
        "negrito", "italico", "maiusculas", "maiuscula", "minusculas", "letra", "letras", "topicos", "caixa", "bold", "italic", "italics", "caps", "uppercase", "lowercase", "capital",
        "python", "javascript", "java", "swift", "html", "c", "ruby", "go", "rust", "sql", "codigo", "code",
    ]
    private static let places: Set<String> = [
        "lista", "nota", "documento", "arquivo", "pasta", "pagina", "topo", "comeco", "inicio", "fim", "final", "meio", "titulo", "linha", "campo", "corpo", "rodape", "cabecalho",
        "list", "note", "document", "file", "folder", "page", "top", "beginning", "start", "end", "bottom", "middle", "title", "line", "field", "body", "footer", "header",
        "shopping",
    ]
}
