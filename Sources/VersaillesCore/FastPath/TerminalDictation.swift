import Foundation

/// Normalizes spoken terminal commands before `WordsToWrite.written`:
/// - leading misheard names (`clod`/`clode`/`klaud` -> `claude`; `a sul do`/`sul do`/`su do`/`pseudo`/`sudô` -> `sudo`)
/// - spoken `ponto`/`dot` outside quotes, preserving `WordsToWrite` signs such as `ponto final`.
enum TerminalDictation {
    /// Commands after which a spoken `ponto`/`dot` followed by a name means a dotfile (`.env`, `.gitignore`).
    /// Anywhere else between two tokens, it joins them (`index.html`).
    private static let dotfileCommands: Set<String> = [
        "cat", "ls", "cd", "vim", "vi", "nvim", "nano", "code", "open", "touch", "rm", "cp", "mv",
        "less", "more", "head", "tail", "grep", "rg", "find", "source", "chmod", "chown", "stat",
        "file", "diff", "bat", "ln", "mkdir", "rmdir", "tar", "zip", "unzip", "add", "edit", "dir",
        "type", "tee", "wc", "du", "sed", "awk", "curl", "git", "python", "python3", "node", "sh",
        "bash", "zsh", "sudo",
    ]

    private static let leadingNames: [(words: [String], replacement: String)] = [
        (["a", "sul", "do"], "sudo"),
        (["sul", "do"], "sudo"),
        (["su", "do"], "sudo"),
        (["pseudo"], "sudo"),
        (["sudo"], "sudo"),
        (["clod"], "claude"),
        (["clode"], "claude"),
        (["klaud"], "claude"),
    ]

    private static let spokenQuotePairs: [(open: [String], close: [String])] = [
        (["abre", "aspas"], ["fecha", "aspas"]),
        (["abre", "aspas"], ["fecha", "as", "aspas"]),
        (["open", "quote"], ["close", "quote"]),
        (["open", "quotes"], ["close", "quotes"]),
        (["quote"], ["unquote"]),
        (["open", "quote"], ["end", "quote"]),
    ]

    private static let preservedPontoSigns: [[String]] = [
        ["final"], ["e", "virgula"], ["de", "interrogacao"], ["de", "exclamacao"],
    ]

    static func command(_ text: String) -> String {
        let named = restoreLeadingName(text)
        return replaceDots(named)
    }

    private static func restoreLeadingName(_ text: String) -> String {
        let said = LiveSpeechTokens(text)
        guard let first = said.tokens.first else { return text }
        let words = said.words
        // Only match unquoted text at the very start of the command.
        guard text[..<first.range.lowerBound].allSatisfy(\.isWhitespace) else { return text }
        for entry in leadingNames where words.count >= entry.words.count {
            guard Array(words.prefix(entry.words.count)) == entry.words else { continue }
            let endToken = said.tokens[entry.words.count - 1]
            let after = endToken.range.upperBound
            guard after == text.endIndex || text[after].isWhitespace else { continue }
            let range = first.range.lowerBound..<after
            let raw = String(text[range])
            if raw == entry.replacement { return text }
            var out = text
            out.replaceSubrange(range, with: entry.replacement)
            return out
        }
        return text
    }

    private static func replaceDots(_ text: String) -> String {
        let said = LiveSpeechTokens(text)
        let tokens = said.tokens
        let words = said.words
        guard !tokens.isEmpty else { return text }

        let quoted = quotedTokenIndices(in: text, said: said)
        var replacements: [(Range<String.Index>, String)] = []

        func isWhitespaceOnly(_ from: String.Index, to: String.Index) -> Bool {
            from <= to && text[from..<to].allSatisfy(\.isWhitespace)
        }
        func isDot(_ index: Int) -> Bool {
            index >= 0 && index < words.count && !quoted.contains(index) && (words[index] == "ponto" || words[index] == "dot")
        }
        func startsPreservedSign(at index: Int) -> Bool {
            guard words[index] == "ponto" else { return false }
            let tail = words[(index + 1)...]
            return preservedPontoSigns.contains { tail.starts(with: $0) }
        }

        var index = 0
        while index < tokens.count {
            guard isDot(index), !startsPreservedSign(at: index) else {
                index += 1
                continue
            }

            // "ponto ponto" / "dot dot" -> ".."
            if isDot(index + 1), isWhitespaceOnly(tokens[index].range.upperBound, to: tokens[index + 1].range.lowerBound) {
                replacements.append((tokens[index].range.lowerBound..<tokens[index + 1].range.upperBound, ".."))
                index += 2
                continue
            }

            // Alone at the end of a command: "git add ponto" -> "git add ."
            if index == tokens.count - 1 {
                replacements.append((tokens[index].range, "."))
                index += 1
                continue
            }

            let canJoinNext = !quoted.contains(index + 1)
                && isWhitespaceOnly(tokens[index].range.upperBound, to: tokens[index + 1].range.lowerBound)

            // Hidden file right after a command: "cat ponto env" -> "cat .env", "sudo cat ponto env" -> "sudo cat .env"
            if canJoinNext && (index == 0 || dotfileCommands.contains(words[index - 1])) {
                replacements.append((tokens[index].range.lowerBound..<tokens[index + 1].range.lowerBound, "."))
                index += 1
                continue
            }

            // Between two parts of a name: "cat index ponto html" -> "cat index.html"
            if index > 0, !quoted.contains(index - 1), canJoinNext,
               isWhitespaceOnly(tokens[index - 1].range.upperBound, to: tokens[index].range.lowerBound) {
                replacements.append((tokens[index - 1].range.upperBound..<tokens[index + 1].range.lowerBound, "."))
                index += 1
                continue
            }

            index += 1
        }

        guard !replacements.isEmpty else { return text }
        var out = text
        for (range, value) in replacements.reversed() {
            out.replaceSubrange(range, with: value)
        }
        return out
    }

    private static func quotedTokenIndices(in text: String, said: LiveSpeechTokens) -> Set<Int> {
        var result: Set<Int> = []
        var ranges: [Range<String.Index>] = []
        let openToClose: [Character: Character] = ["\"": "\"", "'": "'", "\u{201C}": "\u{201D}", "\u{2018}": "\u{2019}"]
        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            if let close = openToClose[ch] {
                let prevIsWord = idx > text.startIndex && {
                    let prev = text[text.index(before: idx)]
                    return prev.isLetter || prev.isNumber
                }()
                // Do not treat intra-word apostrophes (e.g. "don't") as opening quotes.
                if (ch == "'" || ch == "\u{2019}") && prevIsWord {
                    idx = text.index(after: idx)
                    continue
                }
                let start = text.index(after: idx)
                if let end = text[start...].firstIndex(of: close) {
                    ranges.append(idx..<text.index(after: end))
                    idx = text.index(after: end)
                    continue
                }
            }
            idx = text.index(after: idx)
        }
        for (tokenIndex, token) in said.tokens.enumerated() where ranges.contains(where: { $0.overlaps(token.range) }) {
            result.insert(tokenIndex)
        }

        let words = said.words
        func isAt(_ pos: Int, _ phrase: [String]) -> Bool {
            pos + phrase.count <= words.count && Array(words[pos..<(pos + phrase.count)]) == phrase
        }
        var i = 0
        while i < words.count {
            if let pair = spokenQuotePairs.lazy.compactMap({ pair -> (end: Int, openLen: Int, closeLen: Int)? in
                guard isAt(i, pair.open),
                      let end = ((i + pair.open.count + 1)..<words.count).first(where: { isAt($0, pair.close) }) else { return nil }
                return (end, pair.open.count, pair.close.count)
            }).first {
                result.formUnion(i..<(pair.end + pair.closeLen))
                i = pair.end + pair.closeLen
            } else {
                i += 1
            }
        }
        return result
    }
}
