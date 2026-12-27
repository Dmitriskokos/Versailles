import Foundation

/// A form of a page with nothing in it but a few common fields, which "envia o formulário" sends without a question when "Enviar ou publicar"
/// is off (the owner's decision, 26/12/2026).
///
/// Everything here is a short list of what is known: a field, a button, a sentence or an order that is not in it leaves the question.
public enum PlainForm: Sendable, Hashable {
    case form
    /// An e-mail, or a name and an e-mail, for the news of a site.
    case newsletter

    // MARK: The step

    /// Whether the last sentence of the person asks for exactly this click, on such a form.
    static func releases(_ step: ActionStep, reasons: [SafetyReason], context: SafetyContext, requestText: String?) -> Bool {
        let target = context.target
        guard let form = target.plainForm, isASubmission(step, reasons: reasons, button: target.element), let asked = asked(in: requestText), asked == form || asked == .form && form == .newsletter else { return false }
        return target.app != nil && target.sensitiveFlows.isSubset(of: [.messaging]) && DialogPurpose.of(step.action, target: target) == nil && target.isWebPage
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
        return own == [.send] || own == [.submit] || own == [.payment, .purchase] && isNamed(button, in: enrolling.union(subscribing))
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

    /// Where the last line says that the form goes: "envia o formulário para o Bob". "Pra mim" is a favour, and goes nowhere.
    public static func recipient(in requestText: String?) -> [String]? {
        guard let (_, rest) = opening(of: requestText), let first = rest.first, toward.contains(first) else { return nil }
        let name = rest.dropFirst().prefix { !joining.contains($0) }.filter { !articles.contains($0) }
        return name.isEmpty || Set(["mim", "me", "gente", "nos", "us", "eu"]).contains(name[0]) ? nil : name
    }

    /// Whether it says when, or on what condition: "envia o formulário amanhã e avisa a Ana".
    public static func waits(in requestText: String?) -> Bool {
        guard let (order, rest) = opening(of: requestText) else { return false }
        let clause = order + rest.prefix { !["e", "and"].contains($0) }
        return RequestTiming.isForLater(clause, head: 0, buys: false) || RequestTiming.hasCondition(order + rest, head: 0)
    }

    /// The longest order of a form that the last line opens with, and the words after it.
    private static func opening(of requestText: String?) -> (order: [String], rest: [String])? {
        let said = lastOrder(in: requestText)
        guard asked(in: requestText) == nil else { return nil }
        for count in stride(from: min(said.count - 1, 6), to: 1, by: -1) where !articles.contains(said[count - 1]) {
            if formOrders.contains(said[..<count].filter { !articles.contains($0) }.joined(separator: " ")) { return (Array(said[..<count]), Array(said[count...])) }
        }
        return nil
    }

    // MARK: The page

    /// What `button` sends, when all of the page is known. `near`: what is around it, read now; `page`: the whole reading the step was made
    /// on; `title`: of its window.
    public static func around(_ button: ScreenElement, near: [ScreenElement], page: [ScreenElement], title: String?) -> PlainForm? {
        if let news = news(button, near: near, page: page, title: title) { return news }
        guard !titles(near + page, title).contains(where: { ChargeNotice.speaksOfMoney($0) || isAbout(sellingInATitle, $0) || isAbout(leaving, $0) || isAbout(seriousInATitle, $0) }),
              let near = insideThePage(near), let page = insideThePage(page),
              [near, page].allSatisfy({ $0.contains { $0.id == button.id && $0.role == .button && names(of: $0) == names(of: button) } }),
              !endsSomething(page), page.allSatisfy({ isRead($0, now: near) }), near.allSatisfy({ isRead($0, now: near) }), saysOnlyItsName(button, in: near), saysOnlyItsName(button, in: page), !page.contains(where: acceptsSomething(in: page)), !page.contains(where: committing(in: page)), isPlain(near, besides: button, isNear: true), isPlain(page, besides: button, isNear: false) else { return nil }
        let fields = near.filter { RiskClassifier.isTextInput($0) || $0.role == .popUpButton }
        if isNamed(button, in: enrolling), fields.count == 1, fields[0].role == .textField, isNamed(fields[0], in: emails) { return .newsletter }
        // A form asks who the person is, or where to answer what they write. A conversation and an e-mail do not.
        let asksWho = fields.contains(where: asksForAName) || fields.contains(where: asksForAnEmail) && fields.contains { isNamed($0, in: messages) }
        return isNamed(button, in: enrolling.union(sending)) && asksWho ? .form : nil
    }

    /// Whether the reading tells what is in `field`. What the first one hid counts when the one made now shows it.
    private static func isRead(_ field: ScreenElement, now: [ScreenElement]) -> Bool {
        guard RiskClassifier.isTextInput(field) || field.role == .popUpButton else { return true }
        guard let value = field.value else { return false }
        guard value.hasPrefix("<hidden"), value != "<hidden len=0>" else { return true }
        return now.contains { $0.role == field.role && names(of: $0) == names(of: field) && $0.value.map { !$0.hasPrefix("<hidden") } == true }
    }

    /// What the window and the page are called.
    private static func titles(_ elements: [ScreenElement], _ title: String?) -> [String] {
        [title].compactMap { $0 } + elements.filter { $0.rawRole == "AXWebArea" }.flatMap { [$0.title, $0.label].compactMap { $0 } }
    }

    private static func isAbout(_ pattern: NSRegularExpression?, _ text: String) -> Bool { SecretPatternMatcher.containsMatch(regex: pattern, in: SafetyTextAnalysis.normalized(text)) }

    /// Whether the page cancels a subscription or deletes an account: "Cancel subscription", "Excluir conta".
    private static func endsSomething(_ page: [ScreenElement]) -> Bool {
        page.contains { element in !RiskClassifier.isTextInput(element) && [element.title, element.label, element.value, element.help].contains { $0.map { isAbout(ending, $0) } == true } }
    }

    // MARK: News by e-mail

    /// The form at the end of a shop that sends its news: the prices of the page are of what the shop sells. Nil when it is no such form, or
    /// when anything else of the page leaves a doubt.
    private static func news(_ button: ScreenElement, near: [ScreenElement], page: [ScreenElement], title: String?) -> PlainForm? {
        guard isForNews(button, in: near), isForNews(button, in: page), !maySell(button, near: near, page: page, title: title), !titles(near + page, title).contains(where: { isAbout(leaving, $0) }),
              let near = insideThePage(near), let page = insideThePage(page), let form = beside(button, in: near), let before = beside(button, in: page),
              [form, before].allSatisfy({ $0.contains { $0.id == button.id && $0.role == .button && names(of: $0) == names(of: button) } && $0.allSatisfy { isRead($0, now: form) } }),
              saysOnlyItsName(button, in: near), saysOnlyItsName(button, in: page), !endsSomething(page), !page.contains(where: acceptsSomething(in: page)),
              isPlain(form, besides: button, isNear: true, isForNews: true),
              page.allSatisfy({ ![$0.rawRole, $0.subrole].contains("AXSecureTextField") && $0.subrole != "AXApplicationLog" }),
              page.allSatisfy({ !RiskClassifier.isTextInput($0) || isAnEmptySearch($0) || isNamed($0, in: fieldNames) && isOrdinary($0.value ?? "") }) else { return nil }
        guard isNamed(button, in: enrolling.union(subscribing).union(sending.subtracting(signingUp)).union(["cadastre", "cadastre agora", "sign up now", "join now"])) else { return nil }
        // "Cadastro", with the news offered below it, is of something else.
        return shown(form).contains { isAbout(anotherThing, $0) } ? .form : .newsletter
    }

    /// Whether `button` signs up for news by e-mail: beside it there is an e-mail, at most a name too, and words of a newsletter.
    public static func isForNews(_ button: ScreenElement, in elements: [ScreenElement]) -> Bool {
        guard let form = beside(button, in: insideThePage(elements) ?? elements) else { return false }
        let fields = form.filter { (RiskClassifier.isTextInput($0) || $0.role == .popUpButton) && $0.subrole != "AXSearchField" }
        return fields.count(where: asksForAnEmail) == 1 && fields.allSatisfy { asksForAnEmail($0) || isNamed($0, in: people.union(surnames)) }
            && form.allSatisfy { ![.checkbox, .radio].contains($0.role) || ["0", "false", "off"].contains($0.value?.lowercased()) }
            && form.contains { $0.id != button.id && ![.checkbox, .radio].contains($0.role) && [$0.title, $0.label, $0.placeholder, $0.help, RiskClassifier.isTextInput($0) ? nil : $0.value].contains { $0.map { isAbout(newsWords, $0) } == true } }
    }

    /// Whether what `button` signs up for may be paid. For news by e-mail, a price of the form itself or one that comes back every month, wherever
    /// it is; for all else, any price of the page.
    public static func maySell(_ button: ScreenElement, near: [ScreenElement]?, page: [ScreenElement], title: String?) -> Bool {
        let readings = [near, page].compactMap { $0 }
        // "Assinar" alone sells nothing: what is around it tells.
        let isBare = isNamed(button, in: subscribing)
        guard readings.allSatisfy({ isForNews(button, in: $0) }) else {
            return sells(near ?? page) || readings.contains { showsAPrice($0, title: title) || titles($0, title).contains(where: ChargeNotice.speaksOfMoney) || $0.contains(where: committing(in: $0)) }
        }
        return readings.contains { elements in
            let inside = insideThePage(elements) ?? elements
            return titles(elements, title).contains { comesBack($0) || isAbout(sellingNews, withoutTheInvitation($0)) || ChargeNotice.speaksOfMoney(without(amount, $0)) }
                || inside.contains { !RiskClassifier.isTextInput($0) && [$0.title, $0.label, $0.value, $0.help].contains { $0.map { ChargeNotice.warns($0) || ChargeNotice.tellsWhatSendingDoes($0) && ChargeNotice.speaksOfMoney($0) } == true } }
                || shown(inside).contains { comesBack($0) || isAbout(price, without(discounts, $0)) && isAbout(paidNews, $0) || PaidFollow.sells(without(waysToPay, $0)) || SubscriptionButton.isACard($0) }
                || shown((beside(button, in: inside) ?? inside).filter { !isBare || $0.id != button.id }).contains { isAbout(price, without(discounts, $0)) || ChargeNotice.speaksOfMoney(withoutWhatIsFree($0)) || isAbout(sellingNews, withoutTheInvitation($0)) || PaidFollow.sells($0) }
        }
    }

    /// The form `button` is of, and what touches it: all that is in the smallest group with the e-mail, unless that is the page by another name,
    /// and what is close to both. Nil with no e-mail near.
    private static func beside(_ button: ScreenElement, in elements: [ScreenElement]) -> [ScreenElement]? {
        guard let place = elements.firstIndex(where: { $0.id == button.id }), let own = elements[place].frame else { return nil }
        let gap = { (field: ScreenElement) in field.frame.map { ComposerNeighborhood.gap($0, own) } ?? .infinity }
        guard let field = elements.filter(asksForAnEmail).min(by: { gap($0) < gap($1) }), let its = field.frame, gap(field) <= ComposerNeighborhood.groupGap else { return nil }
        let left = min(own.minX, its.minX), top = min(own.minY, its.minY)
        let both = Rect(x: left, y: top, width: max(own.maxX, its.maxX) - left, height: max(own.maxY, its.maxY) - top)
        var group: Range<Int> = place..<place, depth = elements[place].depth
        for start in elements[..<place].indices.reversed() where elements[start].depth < depth {
            depth = elements[start].depth
            let end = elements[(start + 1)...].firstIndex { $0.depth <= depth } ?? elements.endIndex
            guard elements[start..<end].contains(where: { $0.id == field.id }) else { continue }
            if elements[start].frame.map({ $0.size.height <= tallestForm }) ?? true { group = start..<end }
            break
        }
        return elements.indices.filter { at in group.contains(at) || elements[at].frame.map { ComposerNeighborhood.gap($0, both) <= besideTheForm && $0.size.height <= tallestForm } ?? true }.map { elements[$0] }
    }
    private static let tallestForm = 600.0
    private static let besideTheForm = 120.0

    /// What `elements` say, without what is written in the fields.
    private static func shown(_ elements: [ScreenElement]) -> [String] {
        var field: Int?
        return elements.flatMap { element -> [String] in
            if let depth = field, element.depth > depth { return [] }
            field = RiskClassifier.isTextInput(element) ? element.depth : nil
            return [element.title, element.label, element.help, field == nil ? element.value : element.placeholder].compactMap { $0 }
        }
    }

    /// Whether `text` has a price that is paid again and again, or what comes before one: "R$ 29/mês", "Plano anual", "Teste grátis". How often the
    /// news come is no price, nor is the interest of a card.
    private static func comesBack(_ text: String) -> Bool {
        let text = without(interest, text)
        return ChargeNotice.comesBack(isAbout(price, text) ? text : without(howOften, text))
    }
    /// What the news give, how often they come, and how the shop is paid.
    private static func withoutWhatIsFree(_ text: String) -> String { [offer, discounts, howOften, invitation, waysToPay].reduce(text) { without($1, $0) } }

    private static func without(_ pattern: NSRegularExpression?, _ text: String) -> String {
        let text = SafetyTextAnalysis.normalized(text)
        return pattern?.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ") ?? text
    }
    private static func withoutTheInvitation(_ text: String) -> String { without(invitation, text) }

    /// Whether the title sells, or a price is anywhere on the page. What the person wrote is no price.
    public static func showsAPrice(_ elements: [ScreenElement], title: String?) -> Bool {
        titles(elements, title).contains { isAbout(price, $0) || isAbout(sellingInATitle, $0) && !SafetyTextAnalysis.normalized($0).contains("newsletter") }
            || (insideThePage(elements) ?? elements).contains { element in
                !RiskClassifier.isTextInput(element) && [element.title, element.label, element.value, element.help].contains { $0.map { isAbout(price, $0) } == true }
            }
    }

    private static func isPlain(_ elements: [ScreenElement], besides button: ScreenElement, isNear: Bool, isForNews: Bool = false) -> Bool {
        var field: Int?, inside: Int?
        return elements.allSatisfy { element in
            // What the button shows was read against its name.
            if let depth = inside, element.depth > depth { return ![.textField, .textArea, .comboBox, .checkbox, .radio].contains(element.role) }
            inside = element.id == button.id ? element.depth : nil
            // What is written inside a field is not what the page says.
            if let depth = field, element.depth > depth { return [.staticText, .menu, .menuItem].contains(element.role) }
            field = RiskClassifier.isTextInput(element) || element.role == .popUpButton ? element.depth : nil
            if [element.rawRole, element.subrole].contains("AXSecureTextField") || element.subrole == "AXApplicationLog" { return false }
            switch element.role {
            case .textField, .textArea, .comboBox:
                return isAnEmptySearch(element) && !isNear || isNamed(element, in: fieldNames) && isOrdinary(element.value ?? "") && !commits(element.value ?? "")
            case .popUpButton: return isNamed(element, in: choices)
            case .checkbox, .radio: return ["0", "false", "off"].contains(element.value?.lowercased())
            case .slider: return false
            case .row where isNear && element.isSelected, .cell where isNear && element.isSelected: return false
            case .button, .menuItem, .menu, .tab: if isNear, element.id != button.id { return isNamed(element, in: harmless) }
            default: break
            }
            return element.id == button.id || [element.title, element.label, element.value, element.help].allSatisfy { text in
                // How often the news come, and what is taken off for whoever signs up, are no price.
                saysNothingMore(isForNews ? without(howOften, without(offer, withoutTheInvitation(text ?? ""))) : text ?? "", isNear: isNear)
            }
        }
    }

    /// Whether what is shown inside the button, and what it explains of itself, is what it is called.
    static func saysOnlyItsName(_ button: ScreenElement, in elements: [ScreenElement]) -> Bool {
        guard let place = elements.firstIndex(where: { $0.id == button.id }) else { return true }
        let known = names(of: elements[place])
        let inside = elements[(place + 1)...].prefix { $0.depth > elements[place].depth }.flatMap { [$0.title, $0.label, $0.value, $0.help] }
        return ([elements[place].value, elements[place].help] + inside).allSatisfy { text in text.map(name).map { $0.isEmpty || known.contains($0) } ?? true }
    }

    /// The page itself is out, with its title, and so are the bars of the browser.
    private static func insideThePage(_ elements: [ScreenElement]) -> [ScreenElement]? {
        guard let page = elements.firstIndex(where: { $0.rawRole == "AXWebArea" }) else { return nil }
        return Array(elements[(page + 1)...].prefix { $0.depth > elements[page].depth })
    }

    private static func isAnEmptySearch(_ field: ScreenElement) -> Bool { field.subrole == "AXSearchField" && ["", "<hidden len=0>"].contains(field.value) }

    private static func isOrdinary(_ value: String) -> Bool {
        !PaymentAndIdentityData.containsBlockedValue(value) && value.count(where: { "•●∙◦⦁*".contains($0) }) < 3
    }

    /// Whether what is written pays, allows or takes something on: "Autorizo o débito de R$ 500". Asking for a price does not.
    private static func commits(_ value: String) -> Bool { SecretPatternMatcher.containsMatch(regex: commitments, in: SafetyTextAnalysis.normalized(value)) }

    /// Whether a sentence of the page, however far from the button, says that something is accepted. The links to the terms, which every
    /// page has below, and the notice about cookies do not.
    private static func acceptsSomething(in page: [ScreenElement]) -> (ScreenElement) -> Bool {
        let byID = Dictionary(page.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return { element in
            guard !RiskClassifier.isTextInput(element) else { return false }
            let isPressed = [element, element.parent.flatMap { byID[$0] }].contains { [.link, .button, .menuItem, .tab].contains($0?.role) }
            return [element.title, element.label, element.value, element.help].contains { text in
                let text = SafetyTextAnalysis.normalized(text ?? "")
                guard SecretPatternMatcher.containsMatch(regex: accepting, in: text), !isPressed || RequestIntent.words(text).count > 4 else { return false }
                return !text.contains("cookie") || SecretPatternMatcher.containsMatch(regex: submitting, in: text)
            }
        }
    }

    /// Whether a sentence of the page, however far from the button, charges or hires, or tells of sending what is not known: "Ao enviar, você
    /// contrata o plano Ouro". A link to another page may be called anything.
    private static func committing(in page: [ScreenElement]) -> (ScreenElement) -> Bool {
        let byID = Dictionary(page.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return { element in
            guard !RiskClassifier.isTextInput(element) else { return false }
            let isPressed = [element, element.parent.flatMap { byID[$0] }].contains { [.link, .button, .menuItem, .tab].contains($0?.role) }
            return [element.title, element.label, element.value, element.help].compactMap { $0 }.contains { text in
                let plain = SafetyTextAnalysis.normalized(text)
                guard !isPressed || RequestIntent.words(plain).count > 4, !plain.contains("cookie") || SecretPatternMatcher.containsMatch(regex: submitting, in: plain) else { return false }
                return ChargeNotice.speaksOfMoney(text) || ChargeNotice.tellsWhatSendingDoes(text) && !saysNothingMore(text, isNear: true)
            }
        }
    }

    /// Whether what is around a button that signs up sells: "Assine o Premium", "Plano Pro", "Matrícula no curso".
    public static func sells(_ near: [ScreenElement]) -> Bool {
        (insideThePage(near) ?? near).contains { element in
            !RiskClassifier.isTextInput(element) && [element.title, element.label, element.value].contains { text in
                let text = SafetyTextAnalysis.normalized(text ?? "")
                return !text.contains("newsletter") && SecretPatternMatcher.containsMatch(regex: selling, in: text)
            }
        }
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

    /// Whether `element` is where a form asks who the person is.
    public static func asksForAName(_ element: ScreenElement) -> Bool { element.role == .textField && isNamed(element, in: people) }
    /// Whether `element` is where a form asks where to answer.
    public static func asksForAnEmail(_ element: ScreenElement) -> Bool { element.role == .textField && isNamed(element, in: emails) }
    /// Whether `element` is where whoever receives something is written.
    public static func isARecipient(_ element: ScreenElement) -> Bool {
        RiskClassifier.isTextInput(element) && names(of: element).contains { ["para", "to", "cc", "cco", "bcc", "destinatario", "destinatarios", "recipient", "recipients"].contains($0) }
    }
    public static func words(_ text: String) -> [String] { RequestIntent.words(SafetyTextAnalysis.normalized(text)) }

    static func names(of element: ScreenElement) -> [String] {
        let own = [element.title, element.label].compactMap { $0 }.filter { !$0.isEmpty }
        // Many a field is named only by the words that go away when somebody writes in it.
        return (own.isEmpty && RiskClassifier.isTextInput(element) ? [element.placeholder ?? ""] : own).map(name)
    }

    static func name(_ text: String) -> String {
        RequestIntent.words(SafetyTextAnalysis.normalized(text)).filter { !articles.contains($0) && !filling.contains($0) }.joined(separator: " ")
    }

    /// A title and a sentence both tell what sending does, so all their words are known, however few they are.
    private static func saysNothingMore(_ text: String, isNear: Bool) -> Bool {
        let text = SafetyTextAnalysis.normalized(text), words = RequestIntent.words(text)
        guard !words.isEmpty || !text.contains(where: { "$€£¥".contains($0) }) else { return false }
        if ChargeNotice.speaksOfMoney(text) || SecretPatternMatcher.containsMatch(regex: recipients, in: text) { return false }
        guard isNear else { return true }
        if SecretPatternMatcher.containsMatch(regex: consequences, in: text) || SecretPatternMatcher.containsMatch(regex: joined, in: text) { return false }
        return words.allSatisfy { sentence.contains($0) || $0.wholeMatch(of: /20\d\d/) != nil }
    }

    // MARK: Words

    private static let courtesy: Set<String> = ["ok", "okay", "sim", "yes", "versailles", "hey", "ei", "agora", "ja", "now", "por", "favor", "please", "obrigado", "obrigada", "thanks"]
    static let articles: Set<String> = ["o", "a", "os", "as", "um", "uma", "esse", "essa", "este", "esta", "the", "this", "de", "do", "da", "dos", "das", "of", "se"]
    /// Beside the name of a field.
    private static let filling: Set<String> = [
        "seu", "sua", "your", "digite", "informe", "escreva", "insira", "preencha", "enter", "type", "aqui", "here", "obrigatorio", "obrigatoria", "required", "opcional", "optional",
    ]

    private static let toward: Set<String> = ["para", "pra", "pro", "pras", "pros", "ao", "a", "aos", "as", "to", "for", "with", "com"]
    private static let joining: Set<String> = ["e", "depois", "ai", "entao", "em", "seguida", "and", "then", "after", "that"]

    private static func all(_ verbs: [String], _ things: [String]) -> Set<String> { Set(verbs.flatMap { verb in things.map { "\(verb) \($0)" } }) }

    private static let formOrders = all(["envia", "envie", "enviar", "manda", "mande", "mandar", "submete", "submeta", "submeter", "submit", "send"],
                                        ["formulario", "form", "formulario contato", "contact form", "formulario inscricao", "formulario pagina", "formulario site"])
        .union(all(["faz", "faca", "fazer"], ["inscricao", "cadastro", "minha inscricao", "meu cadastro"])).union(["sign me up", "sign up"])
    private static let newsletterOrders = all(["inscreve", "me inscreve", "inscreva", "me inscreva", "assina", "assine", "me cadastra", "me cadastre"], ["na newsletter", "newsletter", "nessa newsletter"])
        .union(["subscribe to newsletter", "subscribe me to newsletter", "sign me up for newsletter", "sign up for newsletter"])

    private static let sending = signingUp.union([
        "enviar", "enviar formulario", "enviar inscricao", "enviar cadastro", "enviar mensagem", "cadastrar", "registrar", "fazer inscricao", "fazer cadastro",
        "submit", "submit form", "send", "send form", "send message", "register", "sign up", "sign me up",
    ])
    /// Without "send" or "submit" in them, they send the form they are in too. "Cadastre-se" with nothing filled in only opens one.
    private static let signingUp: Set<String> = [
        "cadastre", "cadastre agora", "registre", "registre agora", "criar conta", "criar minha conta", "crie conta", "crie conta agora", "criar cadastro", "criar meu cadastro", "crie cadastro", "participar", "quero participar",
        "finalizar", "finalizar cadastro", "finalizar inscricao", "finalizar registro", "concluir", "concluir cadastro", "concluir inscricao", "concluir registro",
        "create account", "create an account", "create my account", "create free account", "get started", "join now", "sign up now", "register now", "finish", "complete registration",
    ]
    /// Whether `button` signs up with what is filled in around it.
    public static func signsUp(_ button: ScreenElement?) -> Bool {
        guard let button, [.button, .link].contains(button.role) else { return false }
        return names(of: button).contains(where: signingUp.contains)
    }
    private static let enrolling: Set<String> = ["inscrever", "inscreva", "me inscrever", "subscribe"]
    /// They sign up for news too, and as often for what is paid.
    private static let subscribing: Set<String> = ["assinar", "assine"]
    private static let harmless: Set<String> = ["cancelar", "limpar", "limpar formulario", "voltar", "cancel", "reset", "clear", "clear form", "back"]

    private static let emails: Set<String> = ["email", "e mail", "endereco email", "endereco e mail", "email address", "e mail address"]
    private static let people: Set<String> = ["nome", "nome completo", "nome sobrenome", "nome e sobrenome", "primeiro nome", "name", "full name", "first name"]
    private static let messages: Set<String> = ["mensagem", "message", "comentario", "comentarios", "comment", "comments"]
    private static let surnames: Set<String> = ["sobrenome", "ultimo nome", "last name", "surname"]
    /// Where a menu may be: what it shows chosen is of no consequence.
    private static let choices: Set<String> = [
        "cidade", "estado", "uf", "pais", "city", "state", "country", "quantidade pessoas", "numero pessoas", "number people", "number guests",
    ]
    private static let fieldNames = emails.union(people).union(choices).union(messages).union(surnames).union([
        "telefone", "celular", "phone", "phone number", "telephone", "empresa", "company", "cargo", "job title",
        "assunto", "subject", "data evento", "event date", "date event",
    ])
    /// All that a sentence beside the button may be made of.
    private static let sentence = articles.union(filling).union(courtesy).union([
        "campo", "campos", "sao", "com", "marcados", "asterisco", "formulario", "abaixo", "acima", "e", "ou", "para", "em", "no", "na", "nos", "nas", "nossa", "nosso", "nossas", "nossos",
        "entre", "entraremos", "entrar", "contato", "fale", "conosco", "gente", "equipe", "responderemos", "retornaremos", "respondemos", "breve", "logo", "voce", "receba", "receber",
        "novidades", "newsletter", "email", "mail", "tem", "alguma", "duvida", "duvidas", "sugestao", "sugestoes", "mande", "envie", "mensagem", "nome", "telefone", "faca", "inscricao",
        "field", "fields", "are", "is", "marked", "with", "asterisk", "form", "below", "above", "and", "or", "to", "in", "on", "our", "us", "we", "will", "get", "by", "submitting", "sending", "enviar", "touch", "back", "you", "soon",
        "contact", "team", "reply", "send", "fill", "out", "message", "question", "questions", "have", "any", "receive", "news", "name", "phone", "for", "up", "sign",
        // Of the titles.
        "ao", "aos", "from", "cliente", "obrigatorios", "obrigatorias", "feira", "aula", "aberta", "conheca", "escreva", "prazer", "love", "hear", "d", "meetup", "conference", "cadastro", "cadastre", "registro", "registre", "inscreva", "inscricoes", "dados", "informacoes", "pessoais", "participe", "participante", "evento", "encontro", "palestra", "oficina", "workshop", "webinar",
        "visita", "reuniao", "primavera", "outono", "inverno", "lista", "espera", "interesse", "saiba", "mais", "quer", "quero", "falar", "deixe", "deixar", "recado", "ajuda", "ajudar", "podemos", "como", "atendimento", "suporte",
        "solicite", "solicitar", "orcamento", "opiniao", "pesquisa", "satisfacao", "bem", "vindo", "ola", "vamos", "conversar", "telefones", "cidade", "empresa", "assunto", "que", "por", "ligamos", "ligaremos",
        "registration", "register", "subscribe", "join", "list", "mailing", "waitlist", "waiting", "event", "meeting", "talk", "let", "s", "personal", "details", "information", "feedback", "support", "help", "how", "can", "more", "learn",
        "ofertas", "promocoes", "descontos", "lancamentos", "exclusivas", "exclusivos", "boletim", "offers", "deals", "promotions", "discounts", "exclusive",
        "leave", "a", "an", "tell", "about", "yourself", "welcome", "hello", "request", "quote", "stay", "updated", "date", "latest", "updates", "be", "ll", "as", "possible", "spring", "customer", "survey", "company",
    ])

    private static func pattern(_ text: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: text) }
    private static let recipients = pattern(#"^(para|to|cc|cco|bcc|destinatarios?|recipients?)\s*(:|$)"#)
    private static let consequences = pattern(#"\b(termos?|terms?|regulamentos?|condicoes|conditions?|contratos?|contracts?|politicas?|polic(y|ies)|conc?ord\w+|aceit\w+|autoriz\w+|agree\w*|accept\w*|authori[sz]\w+|consent\w*|contas?|accounts?|cancel\w*|encerr\w+|exclu(?!siv)\w+|apag\w+|delet\w+|clos(e|es|ing)|compartilh\w+|shar(e|es|ed|ing)|credit\w*|cartao|cartoes|cards?|senhas?|passwords?|acessos?|access|convi\w+|invit\w+)\b"#)
    private static let commitments = pattern(#"[$€£¥]\s*\d|\d\s*(reais|dolares|euros|dollars)\b|\b(autoriz(o|e|em|amos)|aceit(o|amos)|concord(o|amos)|declaro|assino|aprovo|compro|debit(e|em|ar|o|os)|cobr(e|em|ar)|pago|pagarei|pague|transfir(a|o|am)|pix|doo|authori[sz]e|agree|accept|consent|approve|charge|debit|wire|i ll pay|i will pay)\b"#)
    /// Verbs of who accepts, and the names of what is accepted. "Assistência autorizada", "aceitamos encomendas" and "em termos de" are not them.
    private static let accepting = pattern(#"\b(conc?ord(o|a|ar|as|am|amos|ando|ancia)|aceit(o|a|e|ar|as|ando|acao)|autoriz(o|a|e|ar|as|ando|acao)|consent(e|ir|imento|s|ing)?|declar(o|a|ar|as|ando)|implica|implicam|sujeit(o|a|os|as) a(o|os|s)?|agree(s|ing|ment)?|accept(s|ing|ance)?|authori[sz](e|es|ing|ation)|acknowledge|impl(y|ies)|subject to|regulamentos?|(?<!in )terms (of|and))\b|(?<!\bem )\btermos (de|e|do|da|deste|desta)\b"#)
    private static let submitting = pattern(#"\b(envi\w+|cadastr\w+|inscr\w+|registr\w+|submi\w+|send\w*|sign\w*|regist\w+)\b"#)
    private static let selling = pattern(#"\b(assin(e|ar|atura|aturas)|premium|pro|plus|vip|planos?|clube|matriculas?|matricule|doac(ao|oes)|doe|doar|ingressos?|compr(a|e|ar)|emprestimos?|cursos?|membership|plans?|donat(e|ion|ions)|tickets?|subscription|upgrade|loans?|buy|purchase|tuition|courses?)\b"#)
    /// Of a title, which also has the name of the site in it: "Escola de Cursos", "Loja Pro".
    private static let sellingInATitle = pattern(#"\b(assin(e|ar|atura|aturas)|premium|vip|matriculas?|doac(ao|oes)|doe|doar|ingressos?|compr(a|as|e|ar)|carrinho|emprestimos?|membership|donat(e|ion|ions)|tickets?|subscription|checkout|loans?|buy|purchase|tuition)\b"#)
    /// "Pedido de demissão", "Exclusão de dados", "Alterar senha".
    private static let seriousInATitle = pattern(#"\b(senhas?|passwords?|demiss(ao|oes)|resign\w*|rescis(ao|oes)|exclus(ao|oes)|delet\w+|procurac(ao|oes)|petic(ao|oes)|cartao|cartoes|pedidos? de (?!orcamento|contato|informac))\b"#)
    private static let amount = pattern(#"\br?[$€£¥]\s?[\d.,]*\d|[$€£¥]\s?[\d.,]*\d|\b[\d.,]*\d\s?(reais|euros?|dollars?|usd|brl|eur)\b"#)
    private static let price = pattern(#"[$€£¥]|\b(brl|usd|eur|gbp)\s?\d|\d\s?(brl|usd|eur|gbp|reais|dolares|dollars?|euros?)\b|\d\s?(/|por |ao |per |a )\s?(mes|month|mo|ano|year)\b"#)
    private static let newsWords = pattern(#"\b(newsletters?|boletim|informativo|novidades|noticias|ofertas|promocoes|lancamentos|descontos?|fique por dentro|news|offers|deals|updates|promotions|discounts?|mailing list|new arrivals|stay (up to date|in the loop|updated))\b"#)
    private static let howOften = pattern(#"\b(newsletter|boletim|informativo|e[- ]?mails?|novidades|noticias|ofertas|promocoes|resumo|relatorio) (mensa(l|is)|anua(l|is))\b|\b(monthly|annual|yearly|quarterly) (newsletter|news|e[- ]?mails?|updates?|digest|offers?|deals?|sale|report)\b|\b(uma|duas|\d+)\s?(vez|vezes|x) (por|ao) (mes|ano)\b|\b(once|twice) (a|per) (month|year)\b|\b(newsletter|boletim|informativo|e[- ]?mails?|novidades|noticias|ofertas|promocoes|news|updates|offers|deals)\W+(\w+\W+){0,3}?(todo|cada|every|each) (mes|month)\b"#)
    private static let interest = pattern(#"%\s?(ao|por|a|per) (mes|ano|month|year)\b"#)
    private static let waysToPay = pattern(#"\b(formas?|meios?|metodos?) de pagamento\b|\bpayment methods?\b"#)
    /// "R$ 20 de desconto", "Frete grátis acima de R$ 199".
    private static let discounts = pattern(#"\b(desconto|cupom|vale|acima|economize|ganhe|save|over|above|get) (de )?(r?[$€£¥])\s?[\d.,]*\d|(r?[$€£¥])\s?[\d.,]*\d (de desconto|off)\b"#)
    /// The whole of what a shop gives for signing up: "Ganhe 10% de desconto na primeira compra", "$10 off your first order".
    private static let offer = pattern(#"(?<!\w)((ganhe|receba|get|save|economize) )?(\d+\s?%|r?[$€£¥]\s?[\d.,]*\d) (de desconto|off)\b( (na|no|em|on|sua|seu|your|primeir[ao]|first|next|proxim[ao]|compra|pedido|order|purchase)\b)*"#)
    /// Beside a price, wherever it is: "Newsletter completa: R$ 99", "Lifetime access $99".
    private static let paidNews = pattern(#"\b(newsletters?|boletim|informativo|assinaturas?|assinantes?|subscriptions?|subscribers?|memberships?|vitalici[ao]|lifetime|acesso (completo|ilimitado|total)|(full|unlimited|all) access)\b"#)
    /// "Inscrição na newsletter" is of the news.
    private static let anotherThing = pattern(#"\b(cadastros?|contas?|inscric(ao|oes)|registros?|accounts?|registrations?|eventos?|events?|aulas?|webinar|workshop|oficina|palestra|encontro|visita|orcamento|quote)\b(?!( \w+){0,3} (newsletter|boletim|informativo|novidades|ofertas|lista|news|offers|list)\b)"#)
    private static let invitation = pattern(#"\bassin(e|ar)\W+((ja|agora|a|o|nossa|nosso)\W+)*(newsletter|boletim|informativo|lista|(e|para) (receb\w+|ganh\w+|fi\w+))\b"#)
    private static let sellingNews = pattern(#"\b(assin(e|ar|atura|aturas)|premium|vip|planos?|matriculas?|doac(ao|oes)|doe|doar|membership|plans?|donat(e|ion|ions)|subscription|checkout|upgrade|tuition)\b"#)
    private static let ends = #"(cancel\w*|encerr\w+|exclu(ir|a|i|indo|sao|id[ao]s?)|delet\w+|clos(e|ing|ure)|apag\w+|remov\w+|desativ\w+|deactivat\w+|terminat\w+)"#
    private static let ended = #"(contas?|assinaturas?|planos?|cadastros?|perfil|perfis|inscric(ao|oes)|matriculas?|accounts?|subscriptions?|memberships?|plans?|profiles?|registrations?|enroll?ments?)"#
    private static let ending = pattern(#"\b\#(ends)\b(\W+\w+){0,3}?\W+\#(ended)\b|\b\#(ended)\W+(\w+\W+)?\#(ends)\b"#)
    private static let leaving = pattern(#"\b(\#(ends)\b(\W+\w+){0,3}?\W+\#(ended)|\#(ended)\W+(\w+\W+)?\#(ends)|unsubscrib\w+|descadastr\w+|cancel\w+)\b"#)
    /// An address, a file, a time or a value: "cv.pdf", "ana@example.com", "29,90". A year is part of the name of an event.
    private static let joined = pattern(#"\w[.@/,:]\w|@|\b(?!20\d\d\b)\w*\d"#)
}
