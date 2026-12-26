import Foundation
import VersaillesCore

/// "Põe o Safari na esquerda", "Notes and Mail side by side", "esconde o Mail": what the system does with windows by itself, read
/// from the words alone. No screen shows a control for it, so a model looking for one ends saying that it cannot.
///
/// What is named has to be an application of this computer, or a window: "põe o texto na esquerda" and "put France on the map"
/// go on to whoever reads the screen.
enum WindowRequest {
    /// Each application comes to the front, and there the system does the rest (`CommonCommand`). Nil for any other request.
    static func actions(for request: String, front: AppRef?, applications: CitedApplicationFinder, on system: HostSystem = .current) -> [Action]? {
        let words = Reader(request, system)
        guard words.mayBeAboutWindows,
              let orders = words.hides(applications) ?? words.standsSideBySide(applications) ?? words.places(applications) else { return nil }
        var front = front?.bundleID
        return orders.flatMap { order -> [Action] in
            guard let application = order.application, application.bundleID != front else { return [.press(order.keys)] }
            front = application.bundleID
            return [.openApplication(name: application.displayName), .press(order.keys)]
        }
    }

    /// Whether all that `request` asks is where the window of `app` goes, with it in front.
    static func onlyPlaces(_ app: AppRef, _ request: String, applications: (any FastPathApplicationResolving)?, on system: HostSystem) -> Bool {
        guard let applications else { return false }
        let finder = CitedApplicationFinder(applications: applications) { Set([app.bundleID].compactMap { $0 }) }
        guard let actions = actions(for: request, front: app, applications: finder, on: system), actions.count == 1,
              case let .press(keys) = actions[0] else { return false }
        return WindowHalf(keys) != nil
    }

    private struct Order {
        /// Nil: the window in front.
        var application: CitedApplication?
        var keys: KeyCombo
    }

    /// What the words name.
    private enum Subject {
        case front, application(CitedApplication)

        var application: CitedApplication? { if case let .application(application) = self { application } else { nil } }
    }

    /// The words, as written and as compared, from the first one not read yet.
    private struct Reader {
        private let written: [String]
        private let plain: [String]
        /// Whether a comma or another mark comes after each word.
        private let isMarked: [Bool]
        private let isAskedBack: Bool
        private var isForThePerson = false
        private var start = 0
        private let system: HostSystem
        private let request: String

        init(_ request: String, _ system: HostSystem) {
            self.system = system
            self.request = request
            var words = request.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.contains { !$0.isPunctuation } }
            let compared = words.map { TextNormalizer.normalize($0.trimmingCharacters(in: .punctuationCharacters)) }
            isAskedBack = FastPathEngine.isAskedBackOrQuoted(request)
            if !isAskedBack, let aside = forThePerson.first(where: { compared.count > $0.count && compared.suffix($0.count).elementsEqual($0) }) { words.removeLast(aside.count); isForThePerson = true }
            written = words.map { $0.trimmingCharacters(in: .punctuationCharacters) }
            plain = written.map(TextNormalizer.normalize)
            isMarked = words.map { $0.last?.isPunctuation == true }
        }

        var mayBeAboutWindows: Bool {
            plain.contains { sides[$0] != nil || hiding.contains($0) } || sideBySideEnding != nil || theOtherSide != nil || asksToSplit
        }
        private var theOtherSide: [String]? { WindowRequest.theOtherSide.first { plain.suffix($0.count).elementsEqual($0) } }
        /// "Divide a tela entre", wherever the courtesies before it end.
        private var splitting: [String]? { WindowRequest.splitting.first { plain[start...].starts(with: $0) } }
        private var asksToSplit: Bool {
            var asked = self
            asked.skip(courtesy)
            return asked.splitting != nil
        }
        private var sideBySideEnding: [String]? { sideBySide.first { plain.suffix($0.count).elementsEqual($0) } }

        /// Whether any was there.
        @discardableResult
        private mutating func skip(_ words: Set<String>) -> Bool {
            let from = start
            while start < plain.count, words.contains(plain[start]) { start += 1 }
            return start > from
        }

        /// "o Safari", "essa janela", "a janela do Notas": all that is left before `end`. Nil when it is neither an
        /// application nor a window.
        private mutating func subject(upTo end: Int, _ applications: CitedApplicationFinder, isAskedToOpen: Bool = false) -> Subject? {
            defer { start = end }
            var isWindow = false
            while start < end, articles.contains(plain[start]) || windows.contains(plain[start]) {
                isWindow = isWindow || windows.contains(plain[start])
                start += 1
            }
            guard start < end else { return isWindow ? .front : nil }
            // "Abre um Safari" is how "abre o Safari" is heard; "abre uma janela" asks for a new one.
            if ["um", "uma"].contains(plain[start]), start + 1 < end, !windows.contains(plain[start + 1]) { start += 1 }
            let nameEnd = end > start + 1 && plain[end - 1] == "app" ? end - 1 : end
            return applications.application(named: written[start..<nameEnd].joined(separator: " "), isAskedToOpen: isAskedToOpen).map(Subject.application)
        }

        func hides(_ applications: CitedApplicationFinder) -> [Order]? {
            var rest = self
            rest.skip(courtesy)
            var end = plain.count
            while end > 0, courtesy.contains(plain[end - 1]) { end -= 1 }
            // With "pra mim" the grammar reads it, and looks for a panel of that name first.
            guard !isForThePerson, rest.skip(hiding), rest.start < end, let subject = rest.subject(upTo: end, applications), let keys = CommonCommand.hideApp.keys(on: system).first
            else { return nil }
            // One that is not open has nothing to hide.
            if case let .application(application) = subject, !application.isOpen { return nil }
            return [Order(application: subject.application, keys: keys)]
        }

        /// "Notes and Mail side by side", "divide a tela entre o Safari e o Notas", "Safari de um lado e Notas do outro".
        func standsSideBySide(_ applications: CitedApplicationFinder) -> [Order]? {
            var asked = self
            asked.skip(courtesy)
            // "Safari de um lado e Notas do outro?" tells what somebody sees.
            let opening = isAskedBack ? nil : asked.splitting, other = isAskedBack ? nil : theOtherSide
            guard let ending = sideBySideEnding ?? other ?? (opening == nil ? nil : []), let toLeft = WindowHalf.left.keys(on: system), let toRight = WindowHalf.right.keys(on: system) else { return nil }
            var rest = self
            rest.skip(courtesy)
            if let opening { rest.start += opening.count } else { rest.skip(placing) }
            var end = plain.count - ending.count
            while opening != nil, end > rest.start, courtesy.contains(plain[end - 1]) { end -= 1 }
            guard rest.start < end, let middle = plain[rest.start..<end].firstIndex(where: { ["e", "and", "com", "with"].contains($0) }) else { return nil }
            var leftEnd = middle
            if other != nil, sideBySideEnding == nil {
                guard let one = oneSide.first(where: { plain[rest.start..<middle].count > $0.count && plain[rest.start..<middle].suffix($0.count).elementsEqual($0) })
                else { return nil }
                leftEnd -= one.count
            }
            guard let left = rest.subject(upTo: leftEnd, applications)?.application else { return nil }
            rest.start = middle + 1
            guard rest.start < end, let right = rest.subject(upTo: end, applications)?.application else { return nil }
            return [Order(application: left, keys: toLeft), Order(application: right, keys: toRight)]
        }

        /// "Safari na esquerda e Notas na direita": every part of the request has to be one of these.
        func places(_ applications: CitedApplicationFinder) -> [Order]? {
            var rest = self, orders: [Order] = [], opens = false
            rest.skip(courtesy)
            while rest.start < plain.count {
                let hasVerb = rest.skip(placing)
                if hasVerb { opens = opening.contains(plain[rest.start - 1]) }
                guard let side = plain[rest.start...].firstIndex(where: { sides[$0] != nil }), let keys = sides[plain[side]]?.keys(on: system) else { return nil }
                var end = side
                while end > rest.start, towards.contains(plain[end - 1]) { end -= 1 }
                // "Snap Safari left", but not "Safari left", which may be news.
                guard end < side || hasVerb, end > rest.start, let subject = rest.subject(upTo: end, applications, isAskedToOpen: opens) else { return nil }
                orders.append(Order(application: subject.application, keys: keys))
                rest.start = side + 1
                rest.skip(ofTheScreen)
                guard rest.skip(courtesy) || rest.start == plain.count || !isAskedBack && isMarked[rest.start - 1] else { return nil }
            }
            return orders.isEmpty ? nil : orders
        }
    }

    private static let sides: [String: WindowHalf] = [
        "esquerda": .left, "esquerdo": .left, "left": .left, "direita": .right, "direito": .right, "right": .right,
    ]
    private static let sideBySide = [["lado", "a", "lado"], ["side", "by", "side"], ["um", "do", "lado", "do", "outro"], ["um", "ao", "lado", "do", "outro"],
                                     ["next", "to", "each", "other"]]
    private static let splitting = ["divide", "divida", "dividir"].map { [$0, "a", "tela", "entre"] } + ["split", "divide"].map { [$0, "the", "screen", "between"] }
    private static let oneSide = [["de", "um", "lado"], ["num", "lado"], ["em", "um", "lado"], ["on", "one", "side"], ["on", "1", "side"]]
    private static let theOtherSide = [["do", "outro"], ["no", "outro"], ["do", "outro", "lado"], ["no", "outro", "lado"], ["on", "the", "other"], ["on", "the", "other", "side"]]
    /// Said at the end, it asks for nothing more.
    private static let forThePerson = [["pra", "mim"], ["para", "mim"], ["for", "me"]]
    private static let hiding: Set<String> = ["esconde", "esconda", "esconder", "oculta", "oculte", "ocultar", "hide"]
    private static let placing: Set<String> = [
        "poe", "ponha", "por", "coloca", "coloque", "colocar", "bota", "bote", "botar", "joga", "jogue", "jogar", "deixa", "deixe", "deixar", "encosta",
        "encoste", "encostar", "manda", "mande", "mandar", "move", "mova", "mover", "leva", "leve", "levar", "passa", "passe", "passar", "arrasta",
        "arraste", "arrastar", "abre", "abra", "abrir", "put", "place", "snap", "send", "tile", "drag", "open", "keep", "set",
    ]
    private static let opening: Set<String> = ["abre", "abra", "abrir", "open"]
    private static let articles: Set<String> = ["o", "a", "os", "as", "do", "da", "essa", "esta", "esse", "este", "minha", "meu", "the", "this", "my", "of"]
    private static let windows: Set<String> = ["janela", "window", "app", "aplicativo"]
    private static let towards: Set<String> = [
        "na", "no", "a", "ao", "pra", "pro", "para", "da", "do", "de", "em", "o", "lado", "metade", "parte", "on", "to", "onto", "at", "in", "the", "side", "half",
    ]
    private static let ofTheScreen: Set<String> = ["side", "half", "da", "do", "of", "the", "my", "tela", "monitor", "screen"]
    private static let courtesy: Set<String> = [
        "e", "and", "agora", "now", "then", "depois", "ai", "entao", "por", "favor", "please", "can", "could", "you", "pode", "voce",
    ]
}

/// A half of the screen: the keys macOS gives to put the window in front there, and the item of the Window menu they stand for.
///
/// The keys are only the name of the step. Sent by an application they arrive without the mark of the keyboard's own arrows, and
/// macOS may take them for Control and an arrow, which leave for another desktop: the executor presses the menu item. On Windows the
/// step has the name of what is done to the window (`WindowsCommand`).
enum WindowHalf: Sendable, CaseIterable {
    case left, right

    func keys(on system: HostSystem = .current) -> KeyCombo? {
        (self == .left ? CommonCommand.windowLeft : .windowRight).keys(on: system).first
    }

    init?(_ keys: KeyCombo) {
        guard let half = Self.allCases.first(where: { half in HostSystem.allCases.contains { half.keys(on: $0) == keys } }) else { return nil }
        self = half
    }

    /// As macOS writes them in English and in the Portuguese of Brazil and of Portugal.
    static let menuTitles = ["Move & Resize", "Mover e Redimensionar"]
    var itemTitles: [String] { self == .left ? ["Left", "Esquerda", "À esquerda"] : ["Right", "Direita", "À direita"] }

    /// Puts the window in front of `app` there. False when neither the application nor this macOS has the command, or it is
    /// greyed. A menu bar is read item by item and no key follows it, so it may take longer than a command that has one.
    func place(_ app: AppRef, by menu: any MenuCommandPressing) async throws -> Bool {
        try await menu.pressMenuItem(
            titledAnyOf: itemTitles, inSubmenuTitledAnyOf: Self.menuTitles, in: app, timeout: .milliseconds(800)) != .notPressed
    }
}
