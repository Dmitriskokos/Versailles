import Foundation

/// Only the leading placements in a sentence. The session reads each one as an ordinary WindowRequest.
struct SpokenWindow {
    let segment: LiveSpeechSegment
    let application: FastPathApplication
    let start: Int
    /// Where the name of the application ends, and the place begins.
    let nameEnd: Int
    let end: Int
    /// Nil: only the beginning of a place was said ("abre o Notas na…"), enough to open the application.
    let isLeft: Bool?

    var isBegun: Bool { isLeft == nil }
    /// Where the words that `segment` acts on end.
    var actedEnd: Int { isBegun ? nameEnd : end }

    /// For an application that this sentence opened already: only its side is left to do.
    func placing(from read: Int, in tokens: LiveSpeechTokens, isEnglish: Bool) -> LiveSpeechSegment {
        LiveSpeechSegment(text: Self.order(placing: application, onTheLeft: isLeft == true, isEnglish: isEnglish), words: Array(tokens.words[read..<end]))
    }

    static func order(placing application: FastPathApplication, onTheLeft isLeft: Bool, isEnglish: Bool) -> String {
        let name = application.displayName
        return isEnglish ? "put \(name) on the \(isLeft ? "left" : "right")" : "põe \(name) na \(isLeft ? "esquerda" : "direita")"
    }

    static func prefix(of text: String, using fastPath: FastPathEngine) -> [Self] {
        let tokens = LiveSpeechTokens(text), words = tokens.words
        guard let resolver = fastPath.appResolver, let first = words.first, opening.contains(first) else { return [] }
        var start = 0, result: [Self] = []
        while start < words.count {
            var name = start
            if opening.contains(words[name]) { name += 1 }
            while name < words.count, articles.contains(words[name]) { name += 1 }
            guard let side = words[name...].firstIndex(where: sides.contains) else {
                if let begun = begun(in: tokens, from: start, name: name, isEnglish: first == "open", resolver) { result.append(begun) }
                break
            }
            guard side + 1 == words.count || LiveSpeechSegmenter.connectors.contains(words[side + 1]) || tokens.tokens[side].punctuationAfter else { break }
            var nameEnd = side
            while nameEnd > name, towards.contains(words[nameEnd - 1]) { nameEnd -= 1 }
            guard nameEnd < side, let (app, order) = named(name..<nameEnd, in: tokens, from: start, resolver) else { break }
            result.append(Self(segment: LiveSpeechSegment(text: order + " " + tokens.text(of: nameEnd..<(side + 1))), application: app,
                               start: start, nameEnd: nameEnd, end: side + 1, isLeft: lefts.contains(words[side])))
            start = side + 1
            while start < words.count, LiveSpeechSegmenter.connectors.contains(words[start]) { start += 1 }
        }
        return result
    }

    /// The application called by the words in `range`, and the order that begins at `start` up to its name.
    private static func named(_ range: Range<Int>, in tokens: LiveSpeechTokens, from start: Int,
                              _ resolver: any FastPathApplicationResolving) -> (application: FastPathApplication, order: String)? {
        let name = range.lowerBound, last = range.upperBound - 1
        let end = !range.isEmpty && tokens.words[last] == "app" ? last : range.upperBound
        guard end > name else { return nil }
        let subject = tokens.text(of: name..<end), before = start < name ? tokens.text(of: start..<name) + " " : ""
        let after = end < range.upperBound ? " " + tokens.text(of: end..<range.upperBound) : ""
        guard let app = resolver.application(wholeNamed: subject), resolver.tiedApplications(for: subject).isEmpty else { return nil }
        // Recognizers write "terminal": the session is told that it is a name.
        return (app, before + subject.prefix(1).uppercased() + subject.dropFirst() + after)
    }

    /// "Abre o app calculadora na": the name is whole, and only its place is still to come. "Abre o app calendário na" waits
    /// when another application is called so.
    private static func begun(in tokens: LiveSpeechTokens, from start: Int, name: Int, isEnglish: Bool,
                              _ resolver: any FastPathApplicationResolving) -> Self? {
        let words = tokens.words
        guard let place = words.indices.dropFirst(name + 1).first(where: { beginsAPlace(tokens, at: $0) }),
              words[place...].allSatisfy({ towards.contains($0) || places.contains($0) }),
              resolver.isApplicationNameContinued(tokens.text(of: name..<words.count)) != true,
              let (app, order) = named(name..<place, in: tokens, from: start, resolver) else { return nil }
        // Alone, "a calculadora" is no order, and "abre o meu terminal" is one that only a window request reads.
        let isRead = opening.contains(words[start]) && possessives.isDisjoint(with: words[start..<name])
        let text = isRead ? order : (isEnglish ? "open " : "abre ") + app.displayName
        return Self(segment: LiveSpeechSegment(text: text, words: Array(words[start..<place])), application: app,
                    start: start, nameEnd: place, end: words.count, isLeft: nil)
    }

    private static func beginsAPlace(_ tokens: LiveSpeechTokens, at index: Int) -> Bool {
        let word = tokens.words[index]
        let next = index + 1 < tokens.words.count ? tokens.words[index + 1] : ""
        // "Abre o WhatsApp no…" may go on with the browser, work or a phone, and it is not that application then.
        return word == "na" || tokens.written(index) == "à" || word == "no" && places.contains(next)
            || ["on", "to"].contains(word) && next == "the"
    }

    /// Words said of a place before the side is.
    static func onlyBeginsAPlace(_ words: [String]) -> Bool { words.allSatisfy(towards.contains) }

    private static let opening = ["abre", "abra", "abrir", "open"]
    private static let possessives: Set = ["meu", "minha", "my"]
    private static let articles = ["o", "a", "os", "as", "um", "uma", "do", "da", "the", "app", "aplicativo"] + possessives
    private static let towards = ["na", "no", "à", "a", "ao", "pra", "para", "do", "da", "lado", "metade", "on", "to", "the"]
    /// After "no", what tells that a place of the screen is meant.
    private static let places = ["lado", "canto", "meio", "topo"]
    private static let lefts = ["esquerda", "esquerdo", "left"]
    static let sides = lefts + ["direita", "direito", "right"]
}
