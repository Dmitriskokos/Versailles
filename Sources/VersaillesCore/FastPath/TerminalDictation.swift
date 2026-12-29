import Foundation

/// Normalizes spoken terminal commands before `WordsToWrite.written`:
/// - leading misheard `sudo` only when followed by a known command;
/// - leading misheard `clod`/`clode`/`klaud` -> `claude` only alone or followed by flags or `code`;
/// - lowercasing the leading unambiguous command (or the one right after `sudo`), never its arguments;
/// - spoken `ponto`/`dot` outside quotes only in a command or a filename-only utterance, never next to prose words,
///   preserving `WordsToWrite` signs such as `ponto final`.
enum TerminalDictation {
    private struct KnownCommand {
        /// Also a common pt-BR or en-US word: never lowercase it, and stop converting dots once prose words appear.
        let isCommonWord: Bool
        /// A spoken `ponto`/`dot` right after it followed by a name starts a dotfile (`.env`, `.gitignore`).
        let takesDotfile: Bool
    }

    /// Single table of known terminal commands. `add` stays out on purpose because it is a `git` subcommand, not a command.
    private static let knownCommands: [String: KnownCommand] = [
        // Unambiguous commands (safe to lowercase when leading or right after `sudo`).
        "ls": KnownCommand(isCommonWord: false, takesDotfile: true),
        "cd": KnownCommand(isCommonWord: false, takesDotfile: true),
        "pwd": KnownCommand(isCommonWord: false, takesDotfile: false),
        "git": KnownCommand(isCommonWord: false, takesDotfile: true),
        "npm": KnownCommand(isCommonWord: false, takesDotfile: false),
        "npx": KnownCommand(isCommonWord: false, takesDotfile: false),
        "pnpm": KnownCommand(isCommonWord: false, takesDotfile: false),
        "yarn": KnownCommand(isCommonWord: false, takesDotfile: false),
        "bun": KnownCommand(isCommonWord: false, takesDotfile: false),
        "rm": KnownCommand(isCommonWord: false, takesDotfile: true),
        "rmdir": KnownCommand(isCommonWord: false, takesDotfile: true),
        "mkdir": KnownCommand(isCommonWord: false, takesDotfile: true),
        "cp": KnownCommand(isCommonWord: false, takesDotfile: true),
        "mv": KnownCommand(isCommonWord: false, takesDotfile: true),
        "chmod": KnownCommand(isCommonWord: false, takesDotfile: true),
        "chown": KnownCommand(isCommonWord: false, takesDotfile: true),
        "brew": KnownCommand(isCommonWord: false, takesDotfile: false),
        "apt": KnownCommand(isCommonWord: false, takesDotfile: false),
        "dnf": KnownCommand(isCommonWord: false, takesDotfile: false),
        "pacman": KnownCommand(isCommonWord: false, takesDotfile: false),
        "sudo": KnownCommand(isCommonWord: false, takesDotfile: true),
        "doas": KnownCommand(isCommonWord: false, takesDotfile: true),
        "docker": KnownCommand(isCommonWord: false, takesDotfile: false),
        "kubectl": KnownCommand(isCommonWord: false, takesDotfile: false),
        "ssh": KnownCommand(isCommonWord: false, takesDotfile: false),
        "scp": KnownCommand(isCommonWord: false, takesDotfile: false),
        "rsync": KnownCommand(isCommonWord: false, takesDotfile: false),
        "curl": KnownCommand(isCommonWord: false, takesDotfile: true),
        "wget": KnownCommand(isCommonWord: false, takesDotfile: false),
        "vim": KnownCommand(isCommonWord: false, takesDotfile: true),
        "nvim": KnownCommand(isCommonWord: false, takesDotfile: true),
        "nano": KnownCommand(isCommonWord: false, takesDotfile: true),
        "emacs": KnownCommand(isCommonWord: false, takesDotfile: true),
        "grep": KnownCommand(isCommonWord: false, takesDotfile: true),
        "rg": KnownCommand(isCommonWord: false, takesDotfile: true),
        "awk": KnownCommand(isCommonWord: false, takesDotfile: true),
        "sed": KnownCommand(isCommonWord: false, takesDotfile: true),
        "jq": KnownCommand(isCommonWord: false, takesDotfile: false),
        "wc": KnownCommand(isCommonWord: false, takesDotfile: true),
        "du": KnownCommand(isCommonWord: false, takesDotfile: true),
        "df": KnownCommand(isCommonWord: false, takesDotfile: false),
        "pkill": KnownCommand(isCommonWord: false, takesDotfile: false),
        "htop": KnownCommand(isCommonWord: false, takesDotfile: false),
        "systemctl": KnownCommand(isCommonWord: false, takesDotfile: false),
        "journalctl": KnownCommand(isCommonWord: false, takesDotfile: false),
        "ifconfig": KnownCommand(isCommonWord: false, takesDotfile: false),
        "whoami": KnownCommand(isCommonWord: false, takesDotfile: false),
        "uname": KnownCommand(isCommonWord: false, takesDotfile: false),
        "tar": KnownCommand(isCommonWord: false, takesDotfile: true),
        "gzip": KnownCommand(isCommonWord: false, takesDotfile: false),
        "gunzip": KnownCommand(isCommonWord: false, takesDotfile: false),
        "unzip": KnownCommand(isCommonWord: false, takesDotfile: true),
        "ln": KnownCommand(isCommonWord: false, takesDotfile: true),
        "zsh": KnownCommand(isCommonWord: false, takesDotfile: true),
        "bash": KnownCommand(isCommonWord: false, takesDotfile: true),
        "python": KnownCommand(isCommonWord: false, takesDotfile: true),
        "python3": KnownCommand(isCommonWord: false, takesDotfile: true),
        "pip": KnownCommand(isCommonWord: false, takesDotfile: false),
        "pip3": KnownCommand(isCommonWord: false, takesDotfile: false),
        "rustc": KnownCommand(isCommonWord: false, takesDotfile: false),
        "cargo": KnownCommand(isCommonWord: false, takesDotfile: false),
        "swift": KnownCommand(isCommonWord: false, takesDotfile: false),
        "xcodebuild": KnownCommand(isCommonWord: false, takesDotfile: false),
        "clang": KnownCommand(isCommonWord: false, takesDotfile: false),
        "gcc": KnownCommand(isCommonWord: false, takesDotfile: false),
        "pytest": KnownCommand(isCommonWord: false, takesDotfile: false),
        "jest": KnownCommand(isCommonWord: false, takesDotfile: false),
        "gh": KnownCommand(isCommonWord: false, takesDotfile: false),
        "stat": KnownCommand(isCommonWord: false, takesDotfile: true),
        "printf": KnownCommand(isCommonWord: false, takesDotfile: false),

        // Commands that are also common pt-BR or en-US words (`vi` = "I saw" in pt-BR; `claude` is also a proper name).
        "claude": KnownCommand(isCommonWord: true, takesDotfile: false),
        "find": KnownCommand(isCommonWord: true, takesDotfile: true),
        "open": KnownCommand(isCommonWord: true, takesDotfile: true),
        "code": KnownCommand(isCommonWord: true, takesDotfile: true),
        "type": KnownCommand(isCommonWord: true, takesDotfile: true),
        "file": KnownCommand(isCommonWord: true, takesDotfile: true),
        "more": KnownCommand(isCommonWord: true, takesDotfile: true),
        "head": KnownCommand(isCommonWord: true, takesDotfile: true),
        "tail": KnownCommand(isCommonWord: true, takesDotfile: true),
        "touch": KnownCommand(isCommonWord: true, takesDotfile: true),
        "cat": KnownCommand(isCommonWord: true, takesDotfile: true),
        "node": KnownCommand(isCommonWord: true, takesDotfile: true),
        "make": KnownCommand(isCommonWord: true, takesDotfile: false),
        "go": KnownCommand(isCommonWord: true, takesDotfile: false),
        "echo": KnownCommand(isCommonWord: true, takesDotfile: false),
        "top": KnownCommand(isCommonWord: true, takesDotfile: false),
        "kill": KnownCommand(isCommonWord: true, takesDotfile: false),
        "ps": KnownCommand(isCommonWord: true, takesDotfile: false),
        "dig": KnownCommand(isCommonWord: true, takesDotfile: false),
        "bat": KnownCommand(isCommonWord: true, takesDotfile: true),
        "zip": KnownCommand(isCommonWord: true, takesDotfile: true),
        "tee": KnownCommand(isCommonWord: true, takesDotfile: true),
        "env": KnownCommand(isCommonWord: true, takesDotfile: false),
        "export": KnownCommand(isCommonWord: true, takesDotfile: false),
        "alias": KnownCommand(isCommonWord: true, takesDotfile: false),
        "source": KnownCommand(isCommonWord: true, takesDotfile: true),
        "ping": KnownCommand(isCommonWord: true, takesDotfile: false),
        "sh": KnownCommand(isCommonWord: true, takesDotfile: true),
        "fish": KnownCommand(isCommonWord: true, takesDotfile: false),
        "watch": KnownCommand(isCommonWord: true, takesDotfile: false),
        "clear": KnownCommand(isCommonWord: true, takesDotfile: false),
        "exit": KnownCommand(isCommonWord: true, takesDotfile: false),
        "history": KnownCommand(isCommonWord: true, takesDotfile: false),
        "man": KnownCommand(isCommonWord: true, takesDotfile: false),
        "less": KnownCommand(isCommonWord: true, takesDotfile: true),
        "diff": KnownCommand(isCommonWord: true, takesDotfile: true),
        "edit": KnownCommand(isCommonWord: true, takesDotfile: true),
        "dir": KnownCommand(isCommonWord: true, takesDotfile: true),
        "vi": KnownCommand(isCommonWord: true, takesDotfile: true),
    ]

    private static let sudoMishearings: [[String]] = [
        ["a", "sul", "do"],
        ["sul", "do"],
        ["su", "do"],
        ["pseudo"],
        ["sudo"],
    ]

    private static let claudeMishearings: Set<String> = ["clod", "clode", "klaud"]

    /// Articles, prepositions, connectors and determiners in pt-BR and en-US (normalized, no accents).
    private static let proseWords: Set<String> = [
        // pt-BR
        "o", "a", "os", "as", "um", "uma", "uns", "umas",
        "de", "do", "da", "dos", "das", "no", "na", "nos", "nas",
        "em", "ao", "aos", "num", "numa", "pelo", "pela", "pelos", "pelas",
        "por", "para", "pra", "pro", "com", "sem", "sob", "sobre", "entre", "ate",
        "que", "qual", "quais", "quem", "onde", "como", "quando", "porque",
        "se", "mas", "ou", "e", "nem",
        "esse", "essa", "esses", "essas", "este", "esta", "estes", "estas",
        "isso", "isto", "aquele", "aquela", "aquilo",
        "meu", "minha", "seu", "sua", "nosso", "nossa",
        "ele", "ela", "eles", "elas", "eu", "voce", "nao", "sim",
        "muito", "mais", "menos", "ja", "so", "tambem", "ainda",
        "estao", "foi", "sao", "ser", "ter", "vai", "era",
        // en-US
        "the", "an", "of", "in", "at", "to", "on", "and", "or", "but",
        "this", "that", "these", "those", "each", "every", "some", "any", "all",
        "what", "which", "who", "when", "where", "how", "why",
        "my", "your", "our", "their", "its", "his", "her",
        "is", "are", "was", "were", "be", "been", "have", "has", "had",
        "will", "would", "can", "could", "should", "may", "might", "must",
        "not", "if", "then", "by", "from", "with", "for", "about", "into",
        "over", "after", "before", "between", "under",
    ]

    private static let knownExtensions: Set<String> = [
        "html", "htm", "css", "js", "jsx", "mjs", "cjs", "ts", "tsx", "json", "yaml", "yml",
        "toml", "xml", "svg", "png", "jpg", "jpeg", "gif", "webp", "pdf", "md", "txt", "csv",
        "sql", "env", "local", "log", "lock", "sh", "bash", "zsh", "py", "rb", "go", "rs",
        "swift", "c", "cc", "cpp", "h", "hpp", "java", "kt", "cs", "php", "lua", "ini", "cfg",
        "conf", "gitignore", "dockerignore", "editorconfig", "example", "sample", "bak", "tmp",
        "tar", "gz", "zip",
    ]

    private static let knownDotfiles: Set<String> = [
        "env", "gitignore", "gitattributes", "gitmodules", "gitconfig", "dockerignore",
        "editorconfig", "eslintrc", "prettierrc", "babelrc", "npmrc", "nvmrc", "yarnrc",
        "bashrc", "zshrc", "zprofile", "profile", "vimrc", "tmux", "ssh", "htpasswd",
        "htaccess", "claude", "config", "local", "cache",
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
        let cased = lowercaseLeadingCommand(named)
        return replaceDots(cased)
    }

    private static func restoreLeadingName(_ text: String) -> String {
        let said = LiveSpeechTokens(text)
        guard let first = said.tokens.first else { return text }
        let words = said.words
        // Only match unquoted text at the very start of the command.
        guard text[..<first.range.lowerBound].allSatisfy(\.isWhitespace) else { return text }

        if claudeMishearings.contains(words[0]) {
            let after = first.range.upperBound
            guard after == text.endIndex || text[after].isWhitespace else { return text }
            let rest = text[after...].drop(while: \.isWhitespace)
            let isFlag = rest.hasPrefix("-") && (rest.dropFirst().first.map { $0.isLetter || $0.isNumber || $0 == "-" } == true)
            let isCode = words.count >= 2 && words[1] == "code"
            guard rest.isEmpty || isFlag || isCode else { return text }
            var out = text
            out.replaceSubrange(first.range, with: "claude")
            return out
        }

        for phrase in sudoMishearings where words.count > phrase.count {
            guard Array(words.prefix(phrase.count)) == phrase else { continue }
            guard knownCommands[words[phrase.count]] != nil else { continue }
            let after = said.tokens[phrase.count - 1].range.upperBound
            guard after == text.endIndex || text[after].isWhitespace else { continue }
            let range = first.range.lowerBound..<after
            if String(text[range]) == "sudo" { return text }
            var out = text
            out.replaceSubrange(range, with: "sudo")
            return out
        }

        return text
    }

    private static func lowercaseLeadingCommand(_ text: String) -> String {
        let said = LiveSpeechTokens(text)
        let tokens = said.tokens
        let words = said.words
        guard let first = tokens.first else { return text }
        guard text[..<first.range.lowerBound].allSatisfy(\.isWhitespace) else { return text }

        var ranges: [Range<String.Index>] = []
        let firstEndsCleanly = first.range.upperBound == text.endIndex || text[first.range.upperBound].isWhitespace
        guard firstEndsCleanly, let firstCommand = knownCommands[words[0]], !firstCommand.isCommonWord else {
            return text
        }
        let firstRaw = String(text[first.range])
        let firstLower = firstRaw.lowercased()
        if firstRaw != firstLower {
            ranges.append(first.range)
        }

        if words[0] == "sudo", tokens.count >= 2 {
            let second = tokens[1]
            let secondGap = text[first.range.upperBound..<second.range.lowerBound]
            let secondEndsCleanly = second.range.upperBound == text.endIndex || text[second.range.upperBound].isWhitespace
            if secondGap.allSatisfy(\.isWhitespace),
               secondEndsCleanly,
               let secondCommand = knownCommands[words[1]],
               !secondCommand.isCommonWord {
                let secondRaw = String(text[second.range])
                if secondRaw != secondRaw.lowercased() {
                    ranges.append(second.range)
                }
            }
        }

        guard !ranges.isEmpty else { return text }
        var out = text
        for range in ranges.reversed() {
            out.replaceSubrange(range, with: String(text[range]).lowercased())
        }
        return out
    }

    private static func replaceDots(_ text: String) -> String {
        let said = LiveSpeechTokens(text)
        let tokens = said.tokens
        let words = said.words
        guard !tokens.isEmpty else { return text }

        let quoted = quotedTokenIndices(in: text, said: said)

        func isWhitespaceOnly(_ from: String.Index, to: String.Index) -> Bool {
            from <= to && text[from..<to].allSatisfy(\.isWhitespace)
        }
        func isDotWord(_ word: String) -> Bool {
            word == "ponto" || word == "dot"
        }
        func isDot(_ index: Int) -> Bool {
            index >= 0 && index < words.count && !quoted.contains(index) && isDotWord(words[index])
        }
        func isProseAdjacent(to index: Int) -> Bool {
            if index > 0 && !quoted.contains(index - 1) && proseWords.contains(words[index - 1]) { return true }
            if index + 1 < words.count && !quoted.contains(index + 1) && proseWords.contains(words[index + 1]) { return true }
            return false
        }
        func startsPreservedSign(at index: Int) -> Bool {
            guard words[index] == "ponto" else { return false }
            let tail = words[(index + 1)...]
            return preservedPontoSigns.contains { tail.starts(with: $0) }
        }
        func isDotfileStarter(at index: Int) -> Bool {
            if index == 0 { return true }
            guard !quoted.contains(index - 1) else { return false }
            if knownCommands[words[index - 1]]?.takesDotfile == true { return true }
            return index >= 2 && !quoted.contains(index - 2) && words[index - 2] == "git" && words[index - 1] == "add"
        }
        func leadingCommand() -> KnownCommand? {
            guard text[..<tokens[0].range.lowerBound].allSatisfy(\.isWhitespace), !quoted.contains(0) else { return nil }
            if words[0] == "sudo", words.count >= 2, !quoted.contains(1),
               isWhitespaceOnly(tokens[0].range.upperBound, to: tokens[1].range.lowerBound),
               let next = knownCommands[words[1]] {
                return next
            }
            return knownCommands[words[0]]
        }
        func isFilenameOnly() -> Bool {
            guard quoted.isEmpty, text[..<tokens[0].range.lowerBound].allSatisfy(\.isWhitespace) else { return false }
            for i in 0..<(tokens.count - 1) {
                guard isWhitespaceOnly(tokens[i].range.upperBound, to: tokens[i + 1].range.lowerBound) else { return false }
            }
            if words == ["ponto"] || words == ["dot"] || words == ["ponto", "ponto"] || words == ["dot", "dot"] {
                return true
            }
            if words.count >= 2 && isDotWord(words[0]) {
                guard words.count % 2 == 0 else { return false }
                for i in 1..<words.count {
                    if i % 2 == 1 {
                        guard !isDotWord(words[i]), !proseWords.contains(words[i]) else { return false }
                    } else {
                        guard isDotWord(words[i]) else { return false }
                    }
                }
                return knownDotfiles.contains(words[1])
                    || knownExtensions.contains(words[1])
                    || knownExtensions.contains(words[words.count - 1])
            }
            if words.count >= 3 && !isDotWord(words[0]) {
                guard words.count % 2 == 1 else { return false }
                for i in 0..<words.count {
                    if i % 2 == 0 {
                        guard !isDotWord(words[i]), !proseWords.contains(words[i]) else { return false }
                    } else {
                        guard isDotWord(words[i]) else { return false }
                    }
                }
                return knownExtensions.contains(words[words.count - 1])
            }
            return false
        }

        let command = leadingCommand()
        guard command != nil || isFilenameOnly() else { return text }
        let isCommonWordCommand = command?.isCommonWord == true

        var replacements: [(Range<String.Index>, String)] = []
        var index = 0
        while index < tokens.count {
            guard isDot(index), !startsPreservedSign(at: index), !isProseAdjacent(to: index) else {
                index += 1
                continue
            }
            if isCommonWordCommand && (0..<index).contains(where: { !quoted.contains($0) && proseWords.contains(words[$0]) }) {
                index += 1
                continue
            }

            // "ponto ponto" / "dot dot" -> ".."
            if isDot(index + 1), isWhitespaceOnly(tokens[index].range.upperBound, to: tokens[index + 1].range.lowerBound) {
                let afterPairIsProse = index + 2 < words.count && !quoted.contains(index + 2) && proseWords.contains(words[index + 2])
                if !afterPairIsProse {
                    replacements.append((tokens[index].range.lowerBound..<tokens[index + 1].range.upperBound, ".."))
                    index += 2
                    continue
                }
            }

            // Alone at the end of a command: "git add ponto" -> "git add ."
            if index == tokens.count - 1 {
                replacements.append((tokens[index].range, "."))
                index += 1
                continue
            }

            let canJoinNext = !quoted.contains(index + 1)
                && isWhitespaceOnly(tokens[index].range.upperBound, to: tokens[index + 1].range.lowerBound)

            // Hidden file right after a command: "cat ponto env" -> "cat .env", "git add ponto gitignore" -> "git add .gitignore"
            if canJoinNext && isDotfileStarter(at: index) {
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
