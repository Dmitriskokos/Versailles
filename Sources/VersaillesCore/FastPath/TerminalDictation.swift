import Foundation

/// Normalizes spoken terminal commands before `WordsToWrite.written`:
/// - leading misheard `sudo` only before an unambiguous command (`sudo` itself or `sudô` allows any known command);
/// - leading `claude` or misheard `clod`/`clode`/`klaud` -> `claude` only alone or followed by flags or `code`;
/// - lowercasing the leading unambiguous command (or the one right after `sudo`), never its arguments;
/// - spoken `ponto`/`dot` outside quotes only in a command or a filename-only utterance, never after or next to prose words,
///   preserving `WordsToWrite` signs such as `ponto final`.
enum TerminalDictation {
    /// Unambiguous commands (safe to lowercase when leading or right after `sudo`, and after misheard `sudo`).
    private static let plainCommands: Set<String> = [
        "ls", "cd", "pwd", "git", "npm", "npx", "pnpm", "yarn", "bun", "rm", "rmdir", "mkdir",
        "cp", "mv", "chmod", "chown", "brew", "apt", "dnf", "pacman", "sudo", "doas", "docker",
        "kubectl", "ssh", "scp", "rsync", "curl", "wget", "vim", "nvim", "nano", "emacs", "grep",
        "rg", "awk", "sed", "jq", "wc", "du", "df", "pkill", "htop", "systemctl", "journalctl",
        "ifconfig", "whoami", "uname", "tar", "gzip", "gunzip", "unzip", "ln", "zsh", "bash",
        "python", "python3", "pip", "pip3", "rustc", "cargo", "swift", "xcodebuild", "clang",
        "gcc", "pytest", "jest", "gh", "stat", "printf",
    ]

    /// Commands that are also common pt-BR or en-US words (`vi` = "I saw" in pt-BR; `claude` is also a proper name).
    private static let commonWordCommands: Set<String> = [
        "claude", "find", "open", "code", "type", "file", "more", "head", "tail", "touch", "cat",
        "node", "make", "go", "echo", "top", "kill", "ps", "dig", "bat", "zip", "tee", "env",
        "export", "alias", "source", "ping", "sh", "fish", "watch", "clear", "exit", "history",
        "man", "less", "diff", "edit", "dir", "vi",
    ]

    /// Commands after which a spoken `ponto`/`dot` + name starts a dotfile. `add` stays out because it is a `git` subcommand.
    private static let takesDotfile: Set<String> = [
        "ls", "cd", "git", "rm", "rmdir", "mkdir", "cp", "mv", "chmod", "chown", "sudo", "doas",
        "curl", "vim", "nvim", "nano", "emacs", "grep", "rg", "awk", "sed", "wc", "du", "tar",
        "unzip", "ln", "zsh", "bash", "python", "python3", "stat", "find", "open", "code", "type",
        "file", "more", "head", "tail", "touch", "cat", "node", "bat", "zip", "tee", "source",
        "sh", "less", "diff", "edit", "dir", "vi",
    ]

    private static let sudoMishearings: [[String]] = [
        ["a", "sul", "do"], ["sul", "do"], ["su", "do"], ["pseudo"], ["sudo"],
    ]

    private static let claudeMishearings: Set<String> = ["clod", "clode", "klaud"]

    /// Articles, prepositions, connectors, demonstratives and determiners in pt-BR and en-US (normalized, no accents).
    private static let proseWords: Set<String> = [
        "o", "a", "os", "as", "um", "uma", "uns", "umas", "de", "do", "da", "dos", "das",
        "no", "na", "nos", "nas", "em", "ao", "aos", "num", "numa", "pelo", "pela", "pelos",
        "pelas", "por", "para", "pra", "pro", "com", "sem", "sob", "sobre", "entre", "ate",
        "que", "qual", "quais", "quem", "onde", "como", "quando", "porque", "se", "mas", "ou",
        "e", "nem", "esse", "essa", "esses", "essas", "este", "esta", "estes", "estas", "isso",
        "isto", "aquele", "aquela", "aquilo", "nesse", "nessa", "neste", "nesta", "naquele",
        "naquela", "desse", "dessa", "deste", "desta", "daquele", "daquela", "outro", "outra",
        "algum", "alguma", "mesmo", "mesma", "cada", "todo", "toda", "certo", "primeiro",
        "segundo", "ultimo", "unico", "depois", "antes", "dele", "dela", "meu", "minha", "seu",
        "sua", "nosso", "nossa", "ele", "ela", "eles", "elas", "eu", "voce", "nao", "sim",
        "muito", "mais", "menos", "ja", "so", "tambem", "ainda", "estao", "foi", "sao", "ser",
        "ter", "vai", "era",
        "the", "an", "of", "in", "at", "to", "on", "and", "or", "but", "this", "that", "these",
        "those", "each", "every", "some", "any", "all", "what", "which", "who", "when", "where",
        "how", "why", "my", "your", "our", "their", "its", "his", "her", "is", "are", "was",
        "were", "be", "been", "have", "has", "had", "will", "would", "can", "could", "should",
        "may", "might", "must", "not", "if", "then", "by", "from", "with", "for", "about",
        "into", "over", "after", "before", "between", "under",
    ]

    private static let knownExtensions: Set<String> = [
        "html", "htm", "css", "js", "jsx", "mjs", "cjs", "ts", "tsx", "json", "yaml", "yml",
        "toml", "xml", "svg", "png", "jpg", "jpeg", "gif", "webp", "pdf", "md", "txt", "csv",
        "sql", "env", "local", "log", "lock", "sh", "bash", "zsh", "py", "rb", "go", "rs",
        "swift", "c", "cc", "cpp", "h", "hpp", "java", "kt", "cs", "php", "lua", "ini", "cfg",
        "conf", "gitignore", "dockerignore", "editorconfig", "example", "sample", "bak", "tmp",
        "tar", "gz", "zip", "mod", "sum",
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

    private static func isKnownCommand(_ word: String) -> Bool {
        plainCommands.contains(word) || commonWordCommands.contains(word)
    }

    static func command(_ text: String) -> String {
        replaceDots(lowercaseLeadingCommand(restoreLeadingName(text)))
    }

    private static func restoreLeadingName(_ text: String) -> String {
        let said = LiveSpeechTokens(text)
        guard let first = said.tokens.first, text[..<first.range.lowerBound].allSatisfy(\.isWhitespace) else {
            return text
        }
        let words = said.words

        if words[0] == "claude" || claudeMishearings.contains(words[0]) {
            let after = first.range.upperBound
            guard after == text.endIndex || text[after].isWhitespace else { return text }
            let rest = text[after...].drop(while: \.isWhitespace)
            let isFlag = rest.hasPrefix("-") && (rest.dropFirst().first.map { $0.isLetter || $0.isNumber || $0 == "-" } == true)
            let isCode = words.count >= 2 && words[1] == "code"
            guard rest.isEmpty || isFlag || isCode else { return text }
            if String(text[first.range]) == "claude" { return text }
            var out = text
            out.replaceSubrange(first.range, with: "claude")
            return out
        }

        for phrase in sudoMishearings where words.count > phrase.count {
            guard Array(words.prefix(phrase.count)) == phrase else { continue }
            let next = words[phrase.count]
            let allowed = phrase == ["sudo"] ? isKnownCommand(next) : plainCommands.contains(next)
            guard allowed else { continue }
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
        let tokens = said.tokens, words = said.words
        guard let first = tokens.first, text[..<first.range.lowerBound].allSatisfy(\.isWhitespace) else { return text }
        let firstEndsCleanly = first.range.upperBound == text.endIndex || text[first.range.upperBound].isWhitespace
        guard firstEndsCleanly, plainCommands.contains(words[0]) else { return text }

        var ranges: [Range<String.Index>] = []
        if String(text[first.range]) != String(text[first.range]).lowercased() { ranges.append(first.range) }
        if words[0] == "sudo", tokens.count >= 2 {
            let second = tokens[1]
            let secondEndsCleanly = second.range.upperBound == text.endIndex || text[second.range.upperBound].isWhitespace
            if text[first.range.upperBound..<second.range.lowerBound].allSatisfy(\.isWhitespace),
               secondEndsCleanly, plainCommands.contains(words[1]),
               String(text[second.range]) != String(text[second.range]).lowercased() {
                ranges.append(second.range)
            }
        }
        guard !ranges.isEmpty else { return text }
        var out = text
        for range in ranges.reversed() { out.replaceSubrange(range, with: String(text[range]).lowercased()) }
        return out
    }

    private static func replaceDots(_ text: String) -> String {
        let said = LiveSpeechTokens(text)
        let tokens = said.tokens, words = said.words
        guard !tokens.isEmpty else { return text }
        let quoted = quotedTokenIndices(in: text, said: said)

        func isWhitespaceOnly(_ from: String.Index, to: String.Index) -> Bool {
            from <= to && text[from..<to].allSatisfy(\.isWhitespace)
        }
        func isDotWord(_ word: String) -> Bool { word == "ponto" || word == "dot" }
        func isDot(_ index: Int) -> Bool { index >= 0 && index < words.count && !quoted.contains(index) && isDotWord(words[index]) }
        func startsPreservedSign(at index: Int) -> Bool {
            guard words[index] == "ponto" else { return false }
            let tail = words[(index + 1)...]
            return preservedPontoSigns.contains { tail.starts(with: $0) }
        }
        func isFlagToken(at pos: Int) -> Bool {
            var cursor = tokens[pos].range.lowerBound
            var sawDash = false
            while cursor > text.startIndex, text[text.index(before: cursor)] == "-" {
                cursor = text.index(before: cursor)
                sawDash = true
            }
            return sawDash && (cursor == text.startIndex || text[text.index(before: cursor)].isWhitespace)
        }
        func isDotfileStarter(at index: Int) -> Bool {
            if index == 0 { return true }
            guard !quoted.contains(index - 1) else { return false }
            if takesDotfile.contains(words[index - 1]) { return true }
            return index >= 2 && !quoted.contains(index - 2) && words[index - 2] == "git" && words[index - 1] == "add"
        }
        func endsWithKnownExtension(from start: Int) -> Bool {
            var pos = start
            while pos < words.count {
                guard !quoted.contains(pos), !isDotWord(words[pos]), !proseWords.contains(words[pos]) else { return false }
                if knownExtensions.contains(words[pos]) { return true }
                guard pos + 2 < words.count, isDot(pos + 1),
                      isWhitespaceOnly(tokens[pos].range.upperBound, to: tokens[pos + 1].range.lowerBound),
                      isWhitespaceOnly(tokens[pos + 1].range.upperBound, to: tokens[pos + 2].range.lowerBound) else {
                    return false
                }
                pos += 2
            }
            return false
        }
        func leadingCommand() -> (index: Int, word: String)? {
            guard text[..<tokens[0].range.lowerBound].allSatisfy(\.isWhitespace), !quoted.contains(0) else { return nil }
            if words[0] == "sudo", words.count >= 2, !quoted.contains(1),
               isWhitespaceOnly(tokens[0].range.upperBound, to: tokens[1].range.lowerBound),
               isKnownCommand(words[1]) {
                return (1, words[1])
            }
            return isKnownCommand(words[0]) ? (0, words[0]) : nil
        }
        func isFilenameOnly() -> Bool {
            guard quoted.isEmpty, text[..<tokens[0].range.lowerBound].allSatisfy(\.isWhitespace) else { return false }
            for i in 0..<(tokens.count - 1) where !isWhitespaceOnly(tokens[i].range.upperBound, to: tokens[i + 1].range.lowerBound) {
                return false
            }
            if words == ["ponto"] || words == ["dot"] || words == ["ponto", "ponto"] || words == ["dot", "dot"] { return true }
            if words.count >= 2 && isDotWord(words[0]) {
                guard words.count % 2 == 0 else { return false }
                for i in 1..<words.count {
                    if i % 2 == 1 { guard !isDotWord(words[i]), !proseWords.contains(words[i]) else { return false } }
                    else { guard isDotWord(words[i]) else { return false } }
                }
                return knownDotfiles.contains(words[1]) || knownExtensions.contains(words[1]) || knownExtensions.contains(words[words.count - 1])
            }
            guard words.count >= 3, words.count % 2 == 1, !isDotWord(words[0]) else { return false }
            for i in 0..<words.count {
                if i % 2 == 0 { guard !isDotWord(words[i]), !proseWords.contains(words[i]) else { return false } }
                else { guard isDotWord(words[i]) else { return false } }
            }
            return knownExtensions.contains(words[words.count - 1])
        }

        let command = leadingCommand(), filenameOnly = isFilenameOnly()
        guard command != nil || filenameOnly else { return text }
        let isWholeFilename = filenameOnly && (command == nil || !takesDotfile.contains(words[0]))
        let commandIndex: Int? = isWholeFilename ? nil : command?.index
        let isCommonWordCommand = !isWholeFilename && command.map { commonWordCommands.contains($0.word) } == true

        var replacements: [(Range<String.Index>, String)] = []
        var index = 0
        while index < tokens.count {
            let nextIsProse = index + 1 < words.count && !quoted.contains(index + 1) && proseWords.contains(words[index + 1])
            let proseBefore = (0..<index).contains { !quoted.contains($0) && proseWords.contains(words[$0]) }
            guard isDot(index), !startsPreservedSign(at: index), !nextIsProse, !proseBefore else {
                index += 1
                continue
            }

            if isDot(index + 1), isWhitespaceOnly(tokens[index].range.upperBound, to: tokens[index + 1].range.lowerBound) {
                let afterPairIsProse = index + 2 < words.count && !quoted.contains(index + 2) && proseWords.contains(words[index + 2])
                if !afterPairIsProse {
                    replacements.append((tokens[index].range.lowerBound..<tokens[index + 1].range.upperBound, ".."))
                    index += 2
                    continue
                }
            }

            if index == tokens.count - 1 {
                if !isCommonWordCommand || index - 1 == commandIndex || isFlagToken(at: index - 1) {
                    replacements.append((tokens[index].range, "."))
                }
                index += 1
                continue
            }

            let canJoinNext = !quoted.contains(index + 1)
                && isWhitespaceOnly(tokens[index].range.upperBound, to: tokens[index + 1].range.lowerBound)
            if canJoinNext && isDotfileStarter(at: index) && (!isCommonWordCommand || knownDotfiles.contains(words[index + 1])) {
                replacements.append((tokens[index].range.lowerBound..<tokens[index + 1].range.lowerBound, "."))
                index += 1
                continue
            }
            if index > 0, index - 1 != commandIndex, !quoted.contains(index - 1), canJoinNext,
               isWhitespaceOnly(tokens[index - 1].range.upperBound, to: tokens[index].range.lowerBound),
               !isCommonWordCommand || endsWithKnownExtension(from: index + 1) {
                replacements.append((tokens[index - 1].range.upperBound..<tokens[index + 1].range.lowerBound, "."))
                index += 1
                continue
            }
            index += 1
        }

        guard !replacements.isEmpty else { return text }
        var out = text
        for (range, value) in replacements.reversed() { out.replaceSubrange(range, with: value) }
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
                if (ch == "'" || ch == "\u{2019}") && prevIsWord {
                    idx = text.index(after: idx)
                    continue
                }
                if let end = text[text.index(after: idx)...].firstIndex(of: close) {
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
            if let pair = spokenQuotePairs.lazy.compactMap({ pair -> (end: Int, closeLen: Int)? in
                guard isAt(i, pair.open),
                      let end = ((i + pair.open.count + 1)..<words.count).first(where: { isAt($0, pair.close) }) else { return nil }
                return (end, pair.close.count)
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
