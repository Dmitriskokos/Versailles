import Foundation
import VersaillesCore

/// "Abre a loja e clica em Continuar": a part of a request that no step tried where it was to be done.
///
/// The model may write `done` with the step that opens a page, before it sees it. What only leads to a page (the keys of the address bar, a tab, an
/// address) is never the part that comes after it, and what was done before the page changed is not either. Only the end of the request is held to
/// this: a part passed over, with a later one done, is the model's own judgement of the page.
struct LaterPart: Equatable, Sendable {
    /// As it was said.
    let text: String
    /// Its place in the request, from 0.
    let index: Int
    /// Whether it asks for another page, and not for something on this one.
    var opens = false
    /// Whether something was to play before it: whoever asks for the part asks that it is not started again.
    var isAfterPlaying = false

    /// The first part that is left, and nil when none is, or when no step led to another page, application or window, or was to play something.
    /// `isAPlace`: whether a name is of an application or a site.
    static func left(of request: String, remainingOrder: String? = nil, after worked: [RepeatedStepGuard.Worked], on now: AccessibilitySnapshot?, isTold: Bool,
                     isAPlace: (String) -> Bool = { _ in false }) -> LaterPart? {
        let parts: [Part]
        if let remainingOrder, let opening = worked.first {
            // The local reader already settled the opening. A verb in its name cannot become a playback request.
            let name: String
            switch opening.action {
            case let .openApplication(app): name = app
            case let .openURL(url): name = url.absoluteString
            default: name = ""
            }
            // Two places may share a verb: "open Notes and the Calculator".
            let verb = words(request).first ?? "open"
            let more = words(remainingOrder)
            let sharesVerb = more.count > 1 && articles.contains(more[0]) && openingVerbs.contains(verb)
            let rest = sharesVerb ? verb + " " + remainingOrder : remainingOrder
            parts = [Part(text: name, words: [verb] + words(name), kind: .opens)] + Self.parts(of: rest, isAPlace: isAPlace)
        } else {
            parts = Self.parts(of: request, isAPlace: isAPlace)
        }
        let steps = steps(worked), playing = parts.firstIndex { $0.kind == .plays }
        guard parts.count > 1, steps.contains(where: \.leads) || playing != nil && !steps.isEmpty else { return nil }
        let owners = steps.map { step in Set(parts.indices.filter { parts[$0].isNamed(by: step) }) }
        var used = Set<Int>(), from = 0, lastDone = 0, lastAddress: Step?, wrote = false
        for (index, part) in parts.enumerated() {
            if part.kind == .plays {
                // Whether it plays is seen elsewhere (`PlaybackRequest`): here, only what was done since.
                if let step = start(of: steps, from: from, where: { owners[$0].allSatisfy { $0 <= index } }) {
                    used.insert(step)
                    from = step + 1
                }
                lastDone = index
                continue
            }
            // The volume, and what is opened by a name or an address, may come in any order.
            let isAnywhere = part.isOfTheVolume || part.kind == .opens
            let free = steps.indices.filter {
                ($0 >= from || isAnywhere && (part.isOfTheVolume || steps[$0].address != nil)) && !used.contains($0)
                    && (owners[$0].isEmpty || owners[$0].contains(index)) && part.fits(steps[$0], isFirst: index == 0)
            }
            let named = free.filter { owners[$0].contains(index) }
            // An address and then the link with the same name: both are the way there.
            if let step = (part.kind == .opens ? named.last : named.first) ?? free.first {
                used.insert(step)
                if steps[step].leads { from = max(from, step + 1) }
                if steps[step].address != nil { lastAddress = steps[step] }
                wrote = part.kind == .writes
                lastDone = index
            } else if part.isSo(on: now) || part.kind == .tells && isTold || wrote && part.isOfTheText || steps.contains(where: { $0.wrote(part) })
                        || part.kind == .opens && lastAddress?.reaches(part, of: request) == true
                        || lastAddress?.searches(part) == true
                        || part.closes && from > 0 && steps[from - 1].address == nil {
                lastDone = index
            }
        }
        guard lastDone + 1 < parts.count else { return nil }
        return LaterPart(text: parts[lastDone + 1].text, index: lastDone + 1, opens: parts[lastDone + 1].kind == .opens, isAfterPlaying: playing.map { $0 <= lastDone } == true)
    }

    /// Whether the first order asks to open or search for a video, which is then to be got to before its player is used: a search, or to open
    /// or find what is called a video. Never a tab, an application or a control, and never an order of the player ("volta pro vídeo").
    static func opensOrFinds(_ first: String) -> Bool { orderForAVideo(in: first) != nil }

    /// What the video to open is called, as far as the words say: nil for a search, which is to find it whatever is in front, and with no name.
    static func videoNamed(_ first: String) -> String? {
        guard let order = orderForAVideo(in: first), !order.isSearch else { return nil }
        let name = order.object.filter { !beforeTheThing.contains($0) && !videoNouns.contains($0) }
        return name.isEmpty ? nil : name.joined(separator: " ")
    }

    private static func orderForAVideo(in first: String) -> (isSearch: Bool, object: [String])? {
        // Each order of the part on its own: "entra no YouTube, procura gatos".
        for clause in first.split(whereSeparator: { ",;.".contains($0) }) {
            let words = words(String(clause))
            for index in words.indices where index == 0 || joints.contains(words[index - 1]) {
                var order = words[index...].drop { leads.contains($0) || ["me", "can", "could", "pode"].contains($0) }
                guard let verb = order.popFirst() else { continue }
                if verb == "look" { guard order.popFirst() == "for" else { continue } }
                // "A aba do vídeo" and "the video tab" are the tab.
                guard let head = order.first(where: { !beforeTheThing.contains($0) }), !notVideos.contains(head),
                      !zip(order, order.dropFirst()).contains(where: { videoNouns.contains($0) && notVideos.contains($1) })
                else { continue }
                if searches.contains(verb) { return (true, Array(order)) }
                if verb == "look" || opensOrFindsOne.contains(verb), !videoNouns.isDisjoint(with: order) { return (verb == "look", Array(order)) }
            }
        }
        return nil
    }

    private static let searches: Set<String> = [
        "pesquisa", "pesquise", "pesquisar", "busca", "busque", "buscar", "procura", "procure", "procurar", "search",
    ]
    private static let opensOrFindsOne: Set<String> = [
        "abre", "abra", "abrir", "open", "launch", "acha", "ache", "achar", "encontra", "encontre", "encontrar", "localiza", "localize", "locate", "find",
    ]
    static let videoNouns: Set<String> = ["video", "videos", "clipe", "clip", "filme", "movie", "episodio", "episode", "trailer"]
    private static let beforeTheThing: Set<String> = ["o", "a", "os", "as", "um", "uma", "the", "an", "me", "for", "por", "no", "na", "em", "in", "on"]
    /// What is brought or pressed, and is no video.
    private static let notVideos: Set<String> = [
        "aba", "abas", "guia", "guias", "tab", "tabs", "app", "apps", "aplicativo", "programa", "janela", "window", "botao", "button", "icone", "icon", "menu",
        "opcao", "option", "pasta", "folder", "arquivo", "file", "legenda", "legendas", "captions", "subtitles", "ajustes", "configuracoes", "settings",
    ]

    /// The step that was to start what plays: the press that opened its page, or the address of it. One that only opened a search is not.
    private static func start(of steps: [Step], from: Int, where isFree: (Int) -> Bool) -> Int? {
        let free = steps.indices.filter { $0 >= from && isFree($0) }, presses = free.filter { steps[$0].mayStart }
        if let opened = presses.last(where: { steps[$0].leads }) { return opened }
        guard let page = free.last(where: { steps[$0].address != nil && !steps[$0].isAnApplication }) else { return presses.first ?? free.first { steps[$0].isAnApplication } }
        if case let .openURL(url) = steps[page].action, url.path.count > 1, !PlaybackRequest.onlyLooked(steps[page].action) { return page }
        return presses.first { $0 > page } ?? page
    }

    /// Whether `action` opens once more, in the round asked for this part, the page the request already opened. "Abre a loja numa aba e depois noutra"
    /// says so itself.
    func opensAgain(_ action: Action, after worked: [RepeatedStepGuard.Worked], round: Int) -> Bool {
        if Self.isNewTab(action) { return !opens && !Self.saysTab(Self.words(text)) }
        let address: String
        switch action {
        case let .openURL(url): address = url.absoluteString
        case let .typeText(text, _) where Self.isAddress(text): address = text
        default: return false
        }
        // Gone from there since, it may be the way back.
        guard let last = Self.steps(worked.filter { $0.round < round }).last(where: \.leads)?.address else { return false }
        return Self.comparable(last) == Self.comparable(address) && !Self.addresses(in: text).contains(Self.comparable(address))
    }

    /// Whether the step from `before` to `now` led to another page, application or window.
    static func leads(from before: AccessibilitySnapshot?, to now: AccessibilitySnapshot?) -> Bool {
        guard let before, let now else { return false }
        return now.isAnotherPage(than: before) || OnePressRequest.isAnotherWindow(now, than: before)
    }

    // MARK: - What was done

    fileprivate struct Step {
        var action: Action
        var name: String?
        /// Another page, application or window came with it.
        var leads: Bool
        /// Where it goes to, as the step says it: an address, what is searched, an application.
        var address: String?
        var isTab = false

        var presses: Bool {
            switch action {
            case .press, .performElementAction: true
            case let .typeText(text, _): text.last?.isNewline == true
            default: AfterStep.isClick(action)
            }
        }
        var isAnApplication: Bool {
            switch action {
            case .openApplication, .activate: true
            default: false
            }
        }
        var mayStart: Bool {
            guard address == nil, !isTab else { return false }
            switch action {
            case let .press(combo): return combo.modifiers.isEmpty && ["return", "enter", "space", "k"].contains(combo.key)
            case .typeText: return presses
            default: return presses && !changesTheVolume
            }
        }
        var changesTheVolume: Bool {
            switch action {
            case let .press(combo): combo.key.contains("volume") || combo.modifiers.isEmpty && ["up", "down", "m"].contains(combo.key)
            case .setValue, .drag, .scroll: true
            default: !LaterPart.ofTheVolume.isDisjoint(with: LaterPart.words(name ?? ""))
            }
        }
        /// ⌘F finds the button and presses nothing.
        var looks: Bool { if case let .press(combo) = action { combo.key == "f" && combo.modifiers == [.command] } else { false } }
        var writes: Bool {
            switch action {
            case .typeText, .setValue: true
            case let .press(combo): combo.key == "v" && combo.modifiers == [.command] || combo.key.count == 1 && combo.modifiers.isEmpty
            default: false
            }
        }
        /// The words of the part are in the text it wrote: "escreve pra Ana: compra pão e envia a carta".
        func wrote(_ part: Part) -> Bool {
            guard address == nil, case let .typeText(text, _) = action, part.words.count > 1 else { return false }
            return LaterPart.words(text).joined(separator: " ").contains(part.words.joined(separator: " "))
        }
        /// An address with a path of its own goes past the first page of the site: "abre a loja e vai no carrinho". What is only pointed at is on a
        /// page nobody has seen.
        func reaches(_ part: Part, of request: String) -> Bool {
            guard case let .openURL(url) = action, url.path.count > 1 || url.query != nil, LaterPart.addresses(in: part.text).isEmpty else { return false }
            return !LaterPart.addresses(in: request).contains(LaterPart.comparable(url.absoluteString)) && LaterPart.pointing.isDisjoint(with: part.words)
        }
        /// "Coloca Clair de Lune", with that already searched: which one plays is the model's choice.
        func searches(_ part: Part) -> Bool {
            let mine = Set(part.words.dropFirst().filter(LaterPart.says))
            return LaterPart.putting.contains(part.words[0]) && !mine.isEmpty && mine.isSubset(of: LaterPart.words(LaterPart.search(in: address ?? "")))
        }
    }

    /// The keys of the address bar, what is typed there and Return are one step: the way to a page.
    private static func steps(_ worked: [RepeatedStepGuard.Worked]) -> [Step] {
        var steps: [Step] = [], isInTheBar = false, typed: String?
        for worked in worked {
            var step = Step(action: worked.action, name: worked.scene.targetName, leads: worked.leads)
            switch worked.action {
            case let .openURL(url): (step.leads, step.address) = (true, url.absoluteString)
            case let .openApplication(name): (step.leads, step.address) = (true, name)
            case let .activate(app): (step.leads, step.address) = (true, app.name)
            case .wait, .moveMouse: continue
            case let .press(combo) where combo.modifiers == [.command] && ["l", "t"].contains(combo.key):
                (isInTheBar, typed) = (true, nil)
                guard combo.key == "t" else { continue }
                (step.leads, step.isTab) = (true, true)
                steps.append(step)
                continue
            case let .typeText(text, _) where isInTheBar || isAddress(text):
                (isInTheBar, typed) = (true, text)
                // "Abre uma aba nova e escreve oi": with no Return after it, it may be the text that was asked for.
                if !isAddress(text) { steps.append(step) }
                guard text.last?.isNewline == true else { continue }
                (step.leads, step.address) = (true, text)
            case let .press(combo) where ["return", "enter"].contains(combo.key) && typed != nil: (step.leads, step.address) = (true, typed)
            // Going down a page, or to the next slide, is still the same page.
            case .scroll: step.leads = false
            case let .press(combo) where combo.modifiers.isEmpty && moving.contains(combo.key): step.leads = false
            default:
                if AfterStep.isClick(worked.action), isTheBar(worked.scene) {
                    (isInTheBar, typed) = (true, nil)
                    continue
                }
                // The page of a link may be a moment behind.
                if AfterStep.isClick(worked.action), worked.scene.targetRole == .link { step.leads = true }
            }
            (isInTheBar, typed) = (false, nil)
            steps.append(step)
        }
        return steps
    }

    private static func isTheBar(_ scene: StepScene) -> Bool {
        guard let role = scene.targetRole, [.textField, .comboBox].contains(role) else { return false }
        return !Set(words(scene.targetName ?? "")).isDisjoint(with: ["endereco", "enderecos", "address", "url"])
    }
    private static func isNewTab(_ action: Action) -> Bool {
        guard case let .press(combo) = action else { return false }
        return combo.key == "t" && combo.modifiers == [.command]
    }

    // MARK: - What was asked

    enum Kind { case opens, presses, writes, tells, plays, other }

    struct Part {
        var text: String
        /// Its first word is the verb.
        var words: [String]
        var kind: Kind

        fileprivate func fits(_ step: Step, isFirst: Bool) -> Bool {
            // A tab that was not asked for is only where the page goes.
            if step.isTab { return LaterPart.saysTab(words) }
            if isOfTheVolume { return step.changesTheVolume }
            switch kind {
            case .opens: return step.address != nil || step.presses && !step.writes && (step.leads || !isFirst) || step.writes && LaterPart.searching.contains(words[0])
            case .presses: return step.address == nil && step.presses && !(step.looks && LaterPart.clicking.contains(words[0]))
            case .writes: return step.address == nil && (step.writes || step.presses && hasItsText(step.name ?? ""))
            case .tells, .plays: return false
            case .other: return step.address == nil || !isFirst
            }
        }

        /// Whether the step says the same thing as the part: its address, its site, its application or its button.
        fileprivate func isNamed(by step: Step) -> Bool {
            let mine = Set(words.dropFirst().filter(LaterPart.says))
            guard let address = step.address else {
                guard let name = step.name, !step.isTab else { return false }
                let named = LaterPart.words(name).filter(LaterPart.says)
                return !mine.isDisjoint(with: named) || kind == .other && words[0].count > 3 && named.contains { $0.hasPrefix(words[0].prefix(4)) }
            }
            let said = LaterPart.addresses(in: text), its = LaterPart.comparable(address)
            if !said.isEmpty { return said.contains { its == $0 || its.hasPrefix($0 + "/") || its.hasPrefix($0 + "?") } }
            let host = LaterPart.isAddress(address) ? its.prefix { !"/?#".contains($0) }.split(separator: ".").dropLast().joined(separator: " ") : address
            return !mine.isDisjoint(with: LaterPart.words(host + " " + LaterPart.search(in: address)).filter(LaterPart.says))
        }

        /// Nothing is left to do: the box is as asked, the field has the text, the application is in front.
        fileprivate func isSo(on screen: AccessibilitySnapshot?) -> Bool {
            guard let screen else { return false }
            let mine = Set(words.dropFirst().filter(LaterPart.says))
            switch kind {
            case .opens:
                let app = LaterPart.words(screen.app.name)
                return !app.isEmpty && words.indices.contains { words[$0...].starts(with: app) }
            case .writes: return screen.elements.contains { FieldFinder.isTextField($0) && hasItsText($0.value ?? "") }
            case .other where LaterPart.turningOn.contains(words[0]) || LaterPart.turningOff.contains(words[0]):
                return !mine.isEmpty && screen.elements.contains { element in
                    [.checkbox, .radio].contains(element.role) && mine.isSubset(of: LaterPart.words(element.label ?? element.title ?? ""))
                        && (element.isSelected || ["1", "true"].contains(element.value ?? "")) == LaterPart.turningOn.contains(words[0])
                }
            default: return false
            }
        }

        /// Whether `written` has the words the part says to write.
        private func hasItsText(_ written: String) -> Bool {
            guard let text = EndCheck.textToWrite(text).map(LaterPart.words), !text.isEmpty else { return false }
            return Set(LaterPart.words(written)).isSuperset(of: text)
        }

        /// "Aumenta o som", "turn it up". A press on something else says nothing of it.
        fileprivate var isOfTheVolume: Bool {
            kind == .other && (!LaterPart.ofTheVolume.isDisjoint(with: words) || words[0] == "turn" && !Set(["up", "down"]).isDisjoint(with: words.suffix(2)))
        }
        fileprivate var closes: Bool { LaterPart.closing.contains(words[0]) }
        /// Done by the same writing: "escreve bom dia e faz um resumo".
        fileprivate var isOfTheText: Bool { LaterPart.ofTheText.contains(words[0]) }
    }

    /// The orders of `request`, one after the other. What waits, looks or plays has nothing here to be seen done by, and neither has what is asked only
    /// if something else is so.
    static func parts(of request: String, isAPlace: (String) -> Bool = { _ in false }) -> [Part] {
        let orders = orders(of: request)
        guard let playing = orders.firstIndex(where: { PlaybackRequest.asks($0.part.text, opened: []) }) else {
            return orders.filter { !$0.isOptional }.flatMap { places($0.part, isAPlace: isAPlace) }
        }
        // A name may have a verb in it ("Toca Vai e Volta"): only what is known to come after the playing is one more part.
        var plays = orders[playing].part
        plays.kind = .plays
        // "… e curte o vídeo" is no order the Mac takes by itself, and more than a name all the same.
        let rest = PlaybackRequest.orderAfterPlaying(request).map { Self.orders(of: $0) }
            ?? (PlaybackRequest.asksOnlyToPlay(request) ? [] : orders[(playing + 1)...].filter { $0.part.words.count > 1 })
        return orders[..<playing].filter { !$0.isOptional }.map(\.part) + [plays] + rest.filter { !$0.isOptional && onceItEnds.isDisjoint(with: $0.part.words) }.map(\.part)
    }

    /// "Abre o Safari e o Notas" is two parts when the first is an application or a site, and each of the others is one too or has its own article.
    /// "Abre faturas e pagamentos" is one, and so is a name with "e" in it.
    private static func places(_ part: Part, isAPlace: (String) -> Bool) -> [Part] {
        guard part.kind == .opens, openingVerbs.contains(part.words[0]) else { return [part] }
        let said = part.text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let verb = said.firstIndex(where: { words($0) == [part.words[0]] }) else { return [part] }
        var things: [[String]] = [[]]
        for word in said[(verb + 1)...] {
            if ["e", "and"].contains(words(word).joined()) { things.append([]) } else { things[things.count - 1].append(word) }
            if word.hasSuffix(",") { things.append([]) }
        }
        things.removeAll(where: \.isEmpty)
        func bare(_ thing: [String]) -> String { thing.flatMap(words).drop(while: articles.contains).joined(separator: " ") }
        guard things.count > 1, isAPlace(bare(things[0])), !isAPlace(bare(Array(said[(verb + 1)...]))),
              things.dropFirst().allSatisfy({ $0.count > 1 && articles.contains(words($0[0]).joined()) || isAPlace(bare($0)) }) else { return [part] }
        return things.map { thing in
            let text = ([said[verb]] + thing).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;:.!?…"))
            return Part(text: text, words: words(text), kind: .opens)
        }
    }

    static func isAPlace(_ name: String, in resolver: (any FastPathApplicationResolving)?) -> Bool {
        guard !name.isEmpty else { return false }
        if resolver?.application(wholeNamed: name) != nil || resolver?.resolveExactApplication(named: name) != nil { return true }
        let now = Date(timeIntervalSince1970: 0)
        let opened = FastPathEngine(appResolver: resolver).evaluate(
            transcript: Transcript(id: UUID(), text: "abre " + name, isFinal: true, locale: "", startedAt: now, updatedAt: now, providerID: FastPathEngine.typedProviderID),
            sessionOpen: true, snapshot: nil, lastActionLine: nil)
        // "YouTube e o Gmail" opens the first by itself, and leaves the other to the model.
        guard opened.route == .local, opened.actions.count == 1, case .openURL = opened.actions[0] else { return false }
        return true
    }

    private static func orders(of request: String) -> [(part: Part, isOptional: Bool)] {
        let said = request.split(whereSeparator: \.isWhitespace).map(String.init)
        // An address is no word.
        let plain = said.map { word in words(word).count == 1 ? words(word)[0] : "" }
        let protected = RequestSpans(words: plain, original: request)
        var found: [(start: Int, end: Int, isOptional: Bool)] = [], isConditional = false
        for index in said.indices where index > found.last?.start ?? -1 {
            let isAfterAMark = index > 0 && said[index - 1].last.map { ",;:.!?…".contains($0) } == true
            if let open = found.last, open.end == said.count, kind(plain, at: open.start) == .writes, index > open.start, said[index - 1].last == ":" { break }
            var start = index
            if index > 0, purpose.contains(plain[index]), index + 2 < said.count, toPress.contains(plain[index + 1]), !found.isEmpty {
                start = index + 1
            } else {
                guard index == 0 || isAfterAMark || joints.contains(plain[index]) else { continue }
                while start < said.count - 1, leads.contains(plain[start]) { start += 1 }
            }
            guard !protected.contains(index), !protected.contains(start) else { continue }
            if conditions.contains(plain[start]) {
                if found.last?.end == said.count { found[found.count - 1].end = index }
                isConditional = true
                continue
            }
            // "The invoice from, like, last week" is no order.
            guard !(isAfterAMark && plain[start] == "like"), let kind = kind(plain, at: start) else { continue }
            // "Escreve comprar pão e ligar pro banco" is one text.
            if let open = found.last, open.end == said.count, self.kind(plain, at: open.start) == .writes, isInfinitive(plain[start]) { continue }
            if found.last?.end == said.count { found[found.count - 1].end = index }
            found.append((start, said.count, isConditional || kind == nil))
            isConditional = false
        }
        return found.compactMap { part in
            guard let kind = kind(plain, at: part.start) else { return nil }
            let verb = plain[part.start] == "me" ? part.start + 1 : part.start
            guard verb < part.end else { return nil }
            return (Part(text: said[part.start..<part.end].joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;:.!?…")),
                         words: said[verb..<part.end].flatMap(words), kind: kind ?? .other),
                    part.isOptional || !conditions.isDisjoint(with: plain[part.start..<part.end]))
        }
    }

    /// Nil where no order begins, and `.some(nil)` for one with nothing to be seen done by.
    private static func kind(_ words: [String], at index: Int) -> Kind?? {
        let index = words[index] == "me" && index + 1 < words.count ? index + 1 : index
        let verb = words[index], next = index + 1 < words.count ? words[index + 1] : ""
        // "Toca em Continuar", and not "toca Queen".
        if pressing.contains(verb) || clicking.contains(verb) && ["em", "no", "na", "nos", "nas"].contains(next) { return .presses }
        if opening.contains(verb) { return .opens }
        if writing.contains(verb) { return .writes }
        if telling.contains(verb) { return .tells }
        guard CalledByName.isVerbOfAnOrder(verb) else { return nil }
        return unseen.contains(verb) ? .some(nil) : .other
    }

    // MARK: - Words

    fileprivate static func words(_ text: String) -> [String] { TextNormalizer.words(TextNormalizer.normalize(text)) }
    fileprivate static func says(_ word: String) -> Bool { word.count > 2 && !small.contains(word) }
    fileprivate static func saysTab(_ words: [String]) -> Bool { !Set(words).isDisjoint(with: ["aba", "abas", "guia", "guias", "tab", "tabs"]) }

    /// "https://www.loja.example/" and "loja.example" are one.
    fileprivate static func comparable(_ address: String) -> String {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        if text.hasPrefix("www.") { text = String(text.dropFirst(4)) }
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }
    fileprivate static func search(in address: String) -> String {
        URLComponents(string: address)?.queryItems?.compactMap(\.value).joined(separator: " ") ?? ""
    }
    fileprivate static func isAddress(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: #"^(?:[a-z][a-z0-9+.-]*://\S+|(?:[\w-]+\.)+[a-z]{2,}(?:[:/?]\S*)?)$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    fileprivate static func addresses(in text: String) -> Set<String> {
        Set(text.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",;:.!?…\"'()“”")) }.filter(isAddress).map(comparable))
    }
    private static func isInfinitive(_ word: String) -> Bool {
        word.count > 2 && ["ar", "er", "ir"].contains(where: word.hasSuffix) && !["enter", "order", "clear", "answer", "filter", "lower"].contains(word)
    }

    private static let moving: Set<String> = ["up", "down", "left", "right", "page-up", "page-down", "home", "end", "tab", "space"]
    private static let joints: Set<String> = ["e", "and", "depois", "then", "ai", "entao"]
    private static let leads: Set<String> = joints.union(["agora", "now", "tambem", "also", "ja", "logo", "voce", "you", "por", "favor", "please", "so"])
    private static let conditions: Set<String> = ["se", "if", "caso", "unless"]
    /// Of a time still to come: nothing to do now.
    private static let onceItEnds: Set<String> = ["quando", "when", "ate", "until", "depois", "after"]
    private static let openingVerbs: Set<String> = ["abre", "abra", "abrir", "open", "launch"]
    private static let articles: Set<String> = ["o", "a", "os", "as", "the"]
    fileprivate static let ofTheVolume: Set<String> = ["volume", "som", "sound", "mudo", "mute", "unmute"]
    private static let purpose: Set<String> = ["para", "pra", "to"]
    private static let toPress: Set<String> = ["clicar", "apertar", "pressionar", "click", "press", "tap"]
    private static let searching: Set<String> = [
        "pesquisa", "pesquise", "pesquisar", "busca", "busque", "buscar", "procura", "procure", "procurar", "search", "find",
    ]
    private static let opening: Set<String> = searching.union([
        "abre", "abra", "abrir", "entra", "entre", "entrar", "vai", "va", "ir", "acessa", "acesse", "acessar", "visita", "visite", "visitar", "volta", "volte", "voltar",
        "navega", "navegue", "navegar", "open", "go", "visit", "navigate", "launch",
    ])
    private static let clicking: Set<String> = ["clica", "clique", "clicar", "toca", "toque", "tocar", "click", "tap"]
    private static let pressing: Set<String> = clicking.subtracting(["toca", "toque", "tocar"])
        .union(["aperta", "aperte", "apertar", "pressiona", "pressione", "pressionar", "press", "hit"])
    private static let writing: Set<String> = [
        "escreve", "escreva", "escrever", "digita", "digite", "digitar", "preenche", "preencha", "preencher", "write", "type", "fill",
    ]
    private static let telling: Set<String> = [
        "diz", "diga", "dizer", "fala", "fale", "falar", "le", "leia", "ler", "explica", "explique", "explicar", "resume", "resuma", "resumir",
        "tell", "read", "explain", "summarize", "summarise",
    ]
    /// Waiting, looking, and what is told by the sound.
    private static let unseen: Set<String> = [
        "espera", "espere", "esperar", "wait", "deixa", "deixe", "deixar", "let", "keep", "mostra", "mostre", "mostrar", "show", "ve", "veja", "ver", "olha", "olhe", "olhar",
        "look", "check", "confere", "confira", "conferir", "verifica", "verifique", "checa", "cheque", "toca", "toque", "tocar", "play", "assiste", "assista", "assistir",
        "watch", "ouve", "ouca", "ouvir", "escuta", "escute", "listen", "pausa", "pause", "pausar", "para", "pare", "parar", "stop", "continua", "continue", "continuar",
        "lembra", "lembre", "lembrar", "remind", "ajuda", "ajude", "help", "tenta", "tente", "try", "conta", "conte", "contar", "get", "give", "say", "speak",
    ]
    private static let closing: Set<String> = ["fecha", "feche", "fechar", "sai", "saia", "sair", "encerra", "encerre", "close", "quit", "exit"]
    private static let ofTheText: Set<String> = [
        "faz", "faca", "fazer", "corrige", "corrija", "traduz", "traduza", "adiciona", "adicione", "coloca", "coloque", "poe", "ponha", "bota", "bote", "termina", "termine",
        "lista", "liste", "sugere", "sugira", "make", "add", "put", "translate", "fix", "list",
    ]
    fileprivate static let putting: Set<String> = ["coloca", "coloque", "poe", "ponha", "bota", "bote", "put"]
    private static let turningOn: Set<String> = ["liga", "ligue", "ativa", "ative", "marca", "marque", "seleciona", "selecione", "mark", "select", "turn"]
    private static let turningOff: Set<String> = ["desliga", "desligue", "desativa", "desative", "desmarca", "desmarque"]
    /// Said of what a page shows, and no address knows.
    private static let pointing: Set<String> = [
        "primeiro", "primeira", "segundo", "segunda", "terceiro", "terceira", "quarto", "quarta", "quinto", "quinta", "ultimo", "ultima", "resultado", "link", "botao",
        "first", "second", "third", "fourth", "fifth", "last", "result", "button", "it", "ele", "ela", "nele", "nela", "esse", "essa", "isso", "that",
    ]
    private static let small: Set<String> = [
        "com", "para", "pra", "pro", "que", "uma", "dos", "das", "nos", "nas", "por", "seu", "sua", "meu", "minha", "the", "and", "for", "with", "your", "from", "http", "https", "www",
    ]
}
