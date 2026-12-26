import Foundation

/// Only the leading placements in a sentence. The session reads each one as an ordinary WindowRequest.
struct SpokenWindow {
    let segment: LiveSpeechSegment
    let application: FastPathApplication
    let start: Int
    let end: Int
    let isLeft: Bool

    /// For an application that this sentence opened already: only its side is left to do.
    func placing(from read: Int, in tokens: LiveSpeechTokens, isEnglish: Bool) -> LiveSpeechSegment {
        let name = application.displayName
        let order = isEnglish ? "put \(name) on the \(isLeft ? "left" : "right")" : "põe \(name) na \(isLeft ? "esquerda" : "direita")"
        return LiveSpeechSegment(text: order, words: Array(tokens.words[read..<end]))
    }

    static func prefix(of text: String, using fastPath: FastPathEngine) -> [Self] {
        let tokens = LiveSpeechTokens(text), words = tokens.words
        guard let resolver = fastPath.appResolver, let first = words.first, opening.contains(first),
              words.contains(where: sides.contains) else { return [] }
        var start = 0, result: [Self] = []
        while start < words.count {
            var name = start
            if opening.contains(words[name]) { name += 1 }
            while name < words.count, articles.contains(words[name]) { name += 1 }
            guard let side = words[name...].firstIndex(where: sides.contains),
                  side + 1 == words.count || LiveSpeechSegmenter.connectors.contains(words[side + 1]) || tokens.tokens[side].punctuationAfter else { break }
            var end = side
            while end > name, towards.contains(words[end - 1]) { end -= 1 }
            guard end < side, end > name else { break }
            if words[end - 1] == "app" { end -= 1 }
            guard end > name else { break }
            let subject = tokens.text(of: name..<end), before = start < name ? tokens.text(of: start..<name) + " " : ""
            guard let app = resolver.application(wholeNamed: subject), resolver.tiedApplications(for: subject).isEmpty else { break }
            // Recognizers write "terminal": the session is told that it is a name.
            let order = before + subject.prefix(1).uppercased() + subject.dropFirst() + " " + tokens.text(of: end..<(side + 1))
            result.append(Self(segment: LiveSpeechSegment(text: order), application: app,
                               start: start, end: side + 1, isLeft: lefts.contains(words[side])))
            start = side + 1
            while start < words.count, LiveSpeechSegmenter.connectors.contains(words[start]) { start += 1 }
        }
        return result
    }

    private static let opening = ["abre", "abra", "abrir", "open"]
    private static let articles = ["o", "a", "os", "as", "um", "uma", "do", "da", "meu", "minha", "my", "the", "app", "aplicativo"]
    private static let towards = ["na", "no", "à", "a", "ao", "pra", "para", "do", "da", "lado", "metade", "on", "to", "the"]
    private static let lefts = ["esquerda", "esquerdo", "left"]
    private static let sides = lefts + ["direita", "direito", "right"]
}
