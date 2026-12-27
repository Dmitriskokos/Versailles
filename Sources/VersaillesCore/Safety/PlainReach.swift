import Foundation

/// Sharing one thing with one person, attaching one file or clearing one history, in a window that shows just that. "Enviar ou publicar"
/// governs the first two and "Apagar para sempre" the last (the owner's decision, 26/12/2026).
///
/// As in `PlainForm`, there is only a short list of what is known. A name, a control or a word of the window that is not in it, or is not
/// what the person said, leaves the question.
public enum PlainReach: Sendable, Hashable {
    case share, attach, clear

    // MARK: The step

    var category: ConfirmationCategory { self == .share || self == .attach ? .sendOrPublish : .deletePermanently }

    private var reason: SafetyReason {
        switch self {
        case .share: .sharing
        case .attach: .upload
        case .clear: .permanentDelete
        }
    }

    /// Whether the last sentence of the person asks for exactly this click, in such a window.
    static func releases(_ step: ActionStep, reasons: [SafetyReason], context: SafetyContext, requestText: String?) -> PlainReach? {
        let target = context.target
        guard let reach = target.plainReach, ReachOrder(requestText)?.reach == reach, mayBe(reach, step, reasons: reasons),
              target.app != nil, target.sensitiveFlows.isSubset(of: [.messaging, .sharing, .upload]),
              !target.isShellSurface, !target.isSystemSettingsSurface, !target.isPasswordManagerSurface, !target.isSystemSecurityDialog, !target.isOwnConfirmationUI
        else { return nil }
        return reach
    }

    /// What `step` may be, so its window is worth reading again. Nil when the words do not ask for it, or its line of the settings is on.
    public static func order(for step: ActionStep, reasons: [SafetyReason], requestText: String?, asksBefore: Set<ConfirmationCategory>) -> ReachOrder? {
        guard let order = ReachOrder(requestText), !asksBefore.contains(order.reach.category), mayBe(order.reach, step, reasons: reasons) else { return nil }
        return order
    }

    private static func mayBe(_ reach: PlainReach, _ step: ActionStep, reasons: [SafetyReason]) -> Bool {
        step.origin != .untrusted && ConfirmationCategoryPolicy.isClickLike(step.action) && Set(reasons).subtracting([.contaminatedSession]) == [reach.reason]
    }

    // MARK: The window

    /// What `button` does, when all of the window around it is known. `window`: the dialog itself and what is in it; nil when it is in none.
    public static func of(_ button: ScreenElement, for order: ReachOrder, in window: [ScreenElement]?, title: String?) -> PlainReach? {
        guard let window else { return nil }
        guard let place = window.first(where: { $0.id == button.id }), place.role == .button, PlainForm.names(of: place) == PlainForm.names(of: button),
              [place.value, place.help].allSatisfy({ $0.map(PlainForm.name).map { $0.isEmpty || PlainForm.names(of: place).contains($0) } ?? true }),
              !window.contains(where: { [$0.rawRole, $0.subrole].contains("AXSecureTextField") }) else { return nil }
        let around = window.filter { $0.id != button.id }
        return switch order {
        case let .share(thing, person): isNamed(button, in: shareButtons.union(withThem(person))) && ShareWindow(person: person).shows(around, thing: thing, title: title) ? .share : nil
        case let .attach(file): isNamed(button, in: pickButtons) && file.isTheOneChosen(in: around) ? .attach : nil
        case let .clear(history): isNamed(button, in: history.buttons) && around.allSatisfy({ isPlain($0, clearing: history) }) ? .clear : nil
        }
    }

    static func isNamed(_ element: ScreenElement, in known: Set<String>) -> Bool {
        let all = PlainForm.names(of: element)
        return !all.isEmpty && all.allSatisfy(known.contains)
    }

    /// All that `element` says, besides what it is called by.
    static func texts(_ element: ScreenElement) -> [String] { [element.title, element.label, element.value, element.help].compactMap { $0 }.filter { !$0.isEmpty } }

    static func isOff(_ box: ScreenElement) -> Bool { ["0", "false", "off"].contains(box.value?.lowercased()) }

    private static func isPlain(_ element: ScreenElement, clearing history: ReachOrder.History) -> Bool {
        switch element.role {
        case .checkbox: return isOff(element) || isNamed(element, in: history.names) && ["1", "true", "on"].contains(element.value?.lowercased())
        case .button: return isNamed(element, in: leaving)
        case .popUpButton: return isNamed(element, in: ["limpar", "clear", "periodo", "intervalo tempo", "time range"]) && element.value.map { periods.contains(PlainForm.name($0)) } == true
        case .staticText, .group, .image, .window, .other:
            return !element.isSelected && texts(element).allSatisfy { RequestIntent.words(SafetyTextAnalysis.normalized($0)).allSatisfy(warning.union(history.words).contains) }
        default: return false
        }
    }

    // MARK: Words

    static func withThem(_ person: [String]) -> Set<String> { Set(["compartilhar com", "share with"].map { ([$0] + person.filter { !PlainForm.articles.contains($0) }).joined(separator: " ") }) }
    static let shareButtons: Set<String> = ["compartilhar", "share"]
    private static let pickButtons: Set<String> = ["abrir", "open", "anexar", "attach", "escolher", "choose"]
    static let leaving: Set<String> = ["cancelar", "cancel", "fechar", "close"]
    private static let periods: Set<String> = ["ultima hora", "hoje", "hoje e ontem", "todo historico", "last hour", "today", "today and yesterday", "all history"]
    /// All that the window may say before a history is cleared. What else goes with it is not here: cookies, passwords, accounts, other devices.
    private static let warning: Set<String> = [
        "limpar", "apagar", "tem", "certeza", "que", "deseja", "quer", "todo", "o", "a", "de", "do", "da", "seu", "sua", "voce", "esta", "este", "isso", "acao", "nao", "pode", "podera", "ser", "desfeita", "desfeito",
        "desfazer", "e", "possivel", "permanentemente", "sites", "visitados", "clear", "delete", "are", "you", "sure", "want", "to", "your", "the", "all", "this", "action", "can", "cannot", "t", "be", "undone", "undo",
        "permanently", "visited", "websites", "history", "historico",
    ]
}

/// What is asked to share, attach or clear, said whole and with nothing else.
public enum ReachOrder: Sendable, Hashable {
    /// `thing`: its name, or nothing when it is "esse arquivo".
    case share(thing: [String], person: [String])
    case attach(NamedFile)
    case clear(History)

    var reach: PlainReach {
        switch self {
        case .share: .share
        case .attach: .attach
        case .clear: .clear
        }
    }

    init?(_ requestText: String?) {
        var said = PlainForm.lastOrder(in: requestText, isPlain: { $0.isLetter || $0.isNumber })[...]
        guard let verb = said.popFirst() else { return nil }
        if ["compartilha", "compartilhe", "compartilhar", "share"].contains(verb) {
            guard let with = said.firstIndex(where: ["com", "with"].contains) else { return nil }
            let thing = Array(said[..<with].drop(while: Self.pointing.contains)), person = Array(said[(with + 1)...].drop(while: ["o", "a", "the"].contains))
            guard (1...4).contains(person.count), Self.notOnePerson.isDisjoint(with: person), Self.many.isDisjoint(with: thing) else { return nil }
            self = .share(thing: thing.count == 1 && Self.things.contains(thing[0]) ? [] : thing, person: person)
        } else if ["anexa", "anexe", "anexar", "attach", "upload"].contains(verb) {
            for place in Self.places where said.count > place.count && said.suffix(place.count) == place[...] { said = said.dropLast(place.count) }
            said = said.drop(while: Self.pointing.contains)
            let kind = said.first.flatMap(NamedFile.Kind.init(said:))
            if kind != nil { said.removeFirst() }
            guard Self.many.isDisjoint(with: said), kind.map({ $0 != .any || !said.isEmpty }) ?? !said.isEmpty else { return nil }
            self = .attach(NamedFile(kind: kind ?? .any, name: Array(said)))
        } else {
            guard ["limpa", "limpe", "limpar", "clear"].contains(verb), let history = History.allCases.first(where: { $0.names.contains(PlainForm.name(said.joined(separator: " "))) }) else { return nil }
            self = .clear(history)
        }
    }

    public enum History: Sendable, Hashable, CaseIterable {
        case whole, browsing, searches, downloads

        /// Without the articles.
        var names: Set<String> {
            switch self {
            case .whole: ["historico", "history"]
            case .browsing: ["historico navegacao", "browsing history"]
            case .searches: ["historico busca", "historico buscas", "historico pesquisa", "historico pesquisas", "search history"]
            case .downloads: ["historico downloads", "download history", "downloads history"]
            }
        }
        var buttons: Set<String> { Set(names.flatMap { ["limpar \($0)", "clear \($0)"] }) }
        var words: Set<String> { Set(names.flatMap { $0.split(separator: " ").map(String.init) }) }
    }

    private static let pointing: Set<String> = ["o", "a", "esse", "essa", "este", "esta", "meu", "minha", "the", "this", "that", "my"]
    private static let things: Set<String> = [
        "arquivo", "documento", "foto", "imagem", "video", "pdf", "planilha", "apresentacao", "isso", "isto", "file", "document", "photo", "picture", "image", "spreadsheet", "presentation", "it",
    ]
    private static let many: Set<String> = ["e", "and", "ou", "or", "com", "with", "pasta", "pastas", "folder", "folders", "todos", "todas", "tudo", "all", "everything"]
    private static let notOnePerson: Set<String> = [
        "e", "and", "ou", "or", "com", "with", "todos", "todas", "todo", "toda", "qualquer", "alguem", "pessoas", "grupo", "equipe", "gente", "everyone", "everybody", "anyone", "anybody", "all", "people", "group", "team",
        "mim", "me", "link",
    ]
    private static let places = [["no", "email"], ["no", "e", "mail"], ["na", "mensagem"], ["to", "the", "email"], ["to", "the", "e", "mail"], ["to", "the", "message"]]
}

/// The window that shares something, once the name in it is the one the person said.
private struct ShareWindow {
    let person: [String]

    /// Nothing but the thing said, the person said, and what every such window says.
    func shows(_ window: [ScreenElement], thing: [String], title: String?) -> Bool {
        var written = 0, picked = 0, chips = 0, fields = 0, mayRemove = false, isTheThing = thing.isEmpty, row: Int?
        for (place, element) in window.enumerated() {
            if let depth = row, element.depth > depth { continue }
            row = nil
            switch element.role {
            case .textField, .comboBox, .textArea:
                guard let value = element.value, [element.placeholder, element.help].allSatisfy({ $0.map { $0.isEmpty || Self.adding.union(Self.message).contains(PlainForm.name($0)) } ?? true }) else { return false }
                if PlainReach.isNamed(element, in: Self.message) {
                    guard value.isEmpty else { return false }
                } else {
                    guard PlainReach.isNamed(element, in: Self.adding), value.isEmpty || isThem(value) else { return false }
                    fields += 1
                    written += value.isEmpty ? 0 : 1
                }
            case .popUpButton:
                let value = PlainForm.name(element.value ?? "")
                guard PlainReach.isNamed(element, in: Self.general) && Self.closed.contains(value) || PlainReach.isNamed(element, in: Self.role) && Self.reading.contains(value) else { return false }
            case .checkbox: guard PlainReach.isNamed(element, in: Self.notice) else { return false }
            case .row, .cell:
                // Whoever is in the list and not chosen may be who else gets it.
                let all = [element] + window[(place + 1)...].prefix { $0.depth > element.depth }, texts = all.flatMap(PlainReach.texts)
                guard element.isSelected, !texts.isEmpty, texts.allSatisfy(isThem), all.dropFirst().allSatisfy({ [.staticText, .cell, .group, .image].contains($0.role) }) else { return false }
                picked += 1
                row = element.depth
            case .button:
                if PlainReach.isNamed(element, in: PlainReach.leaving) { continue }
                guard PlainReach.isNamed(element, in: removing) else { return false }
                mayRemove = true
            case .staticText, .group, .image, .window, .list, .other:
                guard !element.isSelected else { return false }
                for text in PlainReach.texts(element) {
                    if isThem(text) { chips += 1 } else if let shown = Self.sharedName(in: text) {
                        guard thing.isEmpty ? isOpen(shown, title) : Self.words(shown) == thing || Self.words(Self.stem(shown)) == thing else { return false }
                        isTheThing = true
                    } else if !Self.said.contains(PlainForm.name(text)) { return false }
                }
            default: return false
            }
        }
        // The person is there once: written, picked, or added beside a button that takes them out.
        return isTheThing && fields <= 1 && written + picked + chips == 1 && (chips == 0 || mayRemove)
    }

    /// The whole name, and nothing beside it: not "Ana Paula", nor an address of hers.
    private func isThem(_ text: String) -> Bool { text.allSatisfy { $0.isLetter || $0 == " " } && Self.words(text) == person }
    private var removing: Set<String> { Set(["remover", "remove"].flatMap { [$0, ([$0] + person).joined(separator: " ")] }) }

    /// "Esse arquivo" is the one open: its name is the first thing the title of the window says.
    private func isOpen(_ name: String, _ title: String?) -> Bool {
        guard let title, !name.isEmpty else { return false }
        return title == name || [" - ", " – ", " — "].contains { title.hasPrefix(name + $0) }
    }

    /// “Relatório”, in “Compartilhar “Relatório””.
    private static func sharedName(in text: String) -> String? {
        text.wholeMatch(of: /(?:Compartilhar|Share)\s+["“'‘](.+)["”'’]/).map { String($0.1) }.flatMap { $0.contains(where: { "\"“”".contains($0) }) ? nil : $0 }
    }
    private static func words(_ text: String) -> [String] { RequestIntent.words(SafetyTextAnalysis.normalized(text)) }
    private static func stem(_ name: String) -> String { name.lastIndex(of: ".").map { String(name[..<$0]) } ?? name }

    private static let adding: Set<String> = [
        "adicionar pessoas", "adicionar participantes", "adicionar pessoa", "adicionar nome ou email", "adicionar nome ou e mail", "nome ou email", "nome ou e mail", "add people", "add person", "add names or emails", "name or email", "names or emails",
    ]
    private static let message: Set<String> = ["mensagem", "message"]
    private static let general: Set<String> = ["acesso geral", "general access"]
    private static let closed: Set<String> = ["restrito", "restricted"]
    private static let role: Set<String> = ["permissao", "funcao", "papel", "permission", "role"]
    private static let reading: Set<String> = ["leitor", "pode ver", "somente leitura", "viewer", "can view", "read only", "view only"]
    private static let notice: Set<String> = ["notificar", "notificar pessoas", "notify", "notify people"]
    private static let said = adding.union(general).union(closed).union(notice).union(PlainReach.shareButtons).union(["", "pessoas", "people"])
}

/// One file said by its name, or a photo or video that has no name of its own.
public struct NamedFile: Sendable, Hashable {
    enum Kind: Sendable, Hashable {
        case image, video, pdf, any

        init?(said word: String) {
            switch word {
            case "foto", "imagem", "photo", "picture", "image": self = .image
            case "video": self = .video
            case "pdf": self = .pdf
            case "arquivo", "documento", "file", "document": self = .any
            default: return nil
            }
        }

        func includes(_ fileExtension: String) -> Bool {
            switch self {
            case .image: ["jpg", "jpeg", "png", "heic", "gif", "webp"].contains(fileExtension)
            case .video: ["mp4", "mov", "m4v", "webm"].contains(fileExtension)
            case .pdf: fileExtension == "pdf"
            case .any: true
            }
        }
    }

    var kind: Kind
    var name: [String]

    /// Whether the window that picks a file has this one chosen, alone, and says nothing but the names of files and of itself.
    func isTheOneChosen(in window: [ScreenElement]) -> Bool {
        var chosen: [(name: String?, list: ElementID?)] = [], item: (depth: Int, isChosen: Bool)?
        for element in window {
            if let holder = item, element.depth > holder.depth {
                // Somewhere inside an item that is not chosen, one may be.
                if element.isSelected, !holder.isChosen { return false }
                if holder.isChosen, let last = chosen.last, last.name == nil { chosen[chosen.count - 1].name = PlainReach.texts(element).first }
                continue
            }
            item = nil
            if [.row, .cell].contains(element.role) || element.isSelected {
                item = (element.depth, element.isSelected)
                if element.isSelected { chosen.append((PlainReach.texts(element).first, element.parent)) }
                continue
            }
            switch element.role {
            case .textField: guard element.subrole == "AXSearchField", (element.value ?? "").isEmpty else { return false }
            case .button: guard PlainReach.isNamed(element, in: Self.moving) else { return false }
            case .staticText, .group, .image, .window, .list, .scrollArea, .other: guard PlainReach.texts(element).allSatisfy({ Self.said.contains(PlainForm.name($0)) }) else { return false }
            default: return false
            }
        }
        // The folder open on the side is chosen too, in a list of its own.
        let files = chosen.filter { $0.name.map { !Self.folders.contains(PlainForm.name($0)) } ?? true }
        return files.count == 1 && files[0].name.map(isThis) == true && chosen.count { $0.list == files[0].list } == 1
    }

    private func isThis(_ file: String) -> Bool {
        guard let dot = file.lastIndex(of: "."), dot != file.startIndex, kind.includes(file[file.index(after: dot)...].lowercased()) else { return false }
        let stem = String(file[..<dot]), words = RequestIntent.words(SafetyTextAnalysis.normalized(stem))
        guard name.isEmpty else { return words == name || RequestIntent.words(SafetyTextAnalysis.normalized(file)) == name }
        return SafetyTextAnalysis.normalized(stem).wholeMatch(of: /(img|dsc|dscn|dscf|pxl|mvi|vid|foto|photo|imagem|image|video)?[ _\-]?[\d _\-]*/) != nil
    }

    private static let folders: Set<String> = [
        "recentes", "recents", "downloads", "transferencias", "documentos", "documents", "mesa", "desktop", "imagens", "pictures", "fotos", "photos", "filmes", "movies", "icloud drive",
    ]
    private static let moving = PlainReach.leaving.union(["voltar", "back", "avancar", "forward", "opcoes", "options", "mostrar opcoes", "show options"])
    private static let said = folders.union(["", "abrir", "open", "nome", "name", "data modificacao", "date modified", "tamanho", "size", "tipo", "kind", "favoritos", "favorites", "icloud", "locais", "locations", "hoje", "today", "ontem", "yesterday"])
}
