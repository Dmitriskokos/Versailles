import Foundation

/// Word ranges owned by a name or literal, in the coordinates of the reader's normalized words.
/// A boundary at the end of a range is free. A verb or a connector inside it never starts an order.
package struct RequestSpans: Sendable {
    let words: [String]
    private var ranges: [Range<Int>] = []
    private(set) var application: Range<Int>?
    private(set) var waitsForMore = false
    private(set) var keyVerb: Int?

    package func contains(_ word: Int) -> Bool { ranges.contains { $0.contains(word) } }

    static let pairs: [Character: Character] = ["\"": "\"", "“": "”", "‘": "’", "'": "'", "«": "»", "‹": "›", "„": "“", "「": "」", "『": "』", "`": "`"]
    static let quotes = Set(pairs.keys).union(pairs.values)
    private static let articles = ["o", "a", "the", "pro", "para", "to", "no", "na"]
    private static let markers = ["aplicativo", "app", "application"]
    private static let closing = ["fecha", "feche", "fechar", "close", "quit", "encerra", "encerre", "launch"]

    package init(words: [String], original: String?, apps: (any FastPathApplicationResolving)? = nil,
                 titles: [[String]] = [], partial: Bool = false) {
        self.words = words
        guard let first = words.first else { return }
        if let original, original.contains(where: Self.quotes.contains) {
            markQuotes(in: original, partial: partial)
        }
        for name in titles where name.count > 1 && name.count <= words.count {
            for start in words.indices where words[start...].starts(with: name) {
                ranges.append(start..<(start + name.count))
            }
        }
        if partial, DeniedOrder.isUnfinished(words) { waitsForMore = true }
        if let apps, words.count > 2 || partial, CompoundRequest.openingVerbs.contains(first) || Self.closing.contains(first) {
            var start = 1
            while start < words.count, Self.articles.contains(words[start]) || Self.markers.contains(words[start]) {
                start += 1
            }
            if start < words.count {
                if partial, apps.isApplicationNameContinued(words[start...].joined(separator: " ")) == true {
                    waitsForMore = true
                    ranges.append(start..<words.count)
                }
                for end in stride(from: words.count, through: start + 1, by: -1) {
                    guard end == words.count || CompoundRequest.connectors.contains(words[end])
                            || CompoundRequest.opensAnOrder(words, at: end) else { continue }
                    if apps.application(wholeNamed: words[start..<end].joined(separator: " ")) != nil {
                        application = start..<end
                        ranges.append(start..<end)
                        break
                    }
                }
            }
        }
        // Only the final turn can see the list and tell a title from an order after it.
        if partial, CompoundRequest.openingVerbs.contains(first), words.prefix(4).contains("video") { waitsForMore = true }
        if let marker = words.dropFirst().firstIndex(where: { ["arquivo", "file"].contains($0) }), !contains(marker),
           CompoundRequest.openingVerbs.contains(first), words[1..<marker].allSatisfy(Self.articles.contains) {
            let start = marker + 1
            let end = ranges.first(where: { $0.lowerBound == start })?.upperBound ?? words.indices.dropFirst(start + 1).first {
                ["then", "depois", "entao"].contains(words[$0]) && CompoundRequest.opensAnOrder(words, at: $0)
            } ?? words.count
            ranges.append(start..<end)
            if partial && end == words.count { waitsForMore = true }
        }
        if FieldTypingRequest.typingVerbs.contains(first) {
            // A colon announces the literal text, including any sentence that looks like an order.
            if original?.split(whereSeparator: \.isWhitespace).first?.hasSuffix(":") == true {
                ranges.append(1..<words.count)
                return
            }
            // A sentence followed by a key ends a dictation. A comma belongs to the text.
            if let original, let verb = words.lastIndex(where: ["aperta", "aperte", "pressiona", "pressione", "press"].contains),
               verb > 1, !contains(verb) {
                let tokens = LiveSpeechTokens(original).tokens
                let i = tokens.count - words.count + verb
                if i > 0, i < tokens.count {
                    let gap = original[tokens[i - 1].range.upperBound..<tokens[i].range.lowerBound]
                    if gap.contains(where: ".!?…".contains), gap.last?.isWhitespace == true { keyVerb = verb }
                }
            }
            // "Write hello and save": a separate imperative can follow the text, outside quotes.
            let next = words.indices.dropFirst(2).first { index in
                guard CompoundRequest.connectors.contains(words[index]), !contains(index) else { return false }
                let rest = words[(index + 1)...].drop(while: CompoundRequest.connectors.contains)
                guard let verb = rest.first, !contains(rest.startIndex) else { return false }
                return CalledByName.isVerbOfAnOrder(verb) || DirectWriteRequest.followUpWords.contains(verb)
            }
            ranges.append(1..<(next ?? keyVerb ?? words.count))
        }
    }

    /// Pair delimiters before marking anything. A contraction such as "don't" neither opens nor closes a pair.
    private mutating func markQuotes(in text: String, partial: Bool) {
        let tokens = LiveSpeechTokens(text).tokens
        var word = 0, stack: [(close: Character, start: Int)] = []
        let dropped = tokens.count - words.count
        for i in text.indices where Self.quotes.contains(text[i]) {
            let mark = text[i], next = text.index(after: i)
            if "'’".contains(mark), i > text.startIndex, next < text.endIndex,
               text[text.index(before: i)].isLetter, text[next].isLetter { continue }
            while word < tokens.count, tokens[word].range.lowerBound < i { word += 1 }
            let at = max(0, word - dropped)
            if let open = stack.last, open.close == mark {
                ranges.append(open.start..<at)
                stack.removeLast()
            } else if let close = Self.pairs[mark] {
                stack.append((close, at))
            }
        }
        if partial, let open = stack.first {
            ranges.append(open.start..<words.count)
            waitsForMore = true
        }
    }
}
