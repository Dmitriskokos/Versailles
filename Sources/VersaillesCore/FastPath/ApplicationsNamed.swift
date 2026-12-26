import Foundation

public extension FastPathEngine {
    /// The installed applications that a name a model sends to be opened is for, by the rule of "abre X": one, those that
    /// answer to it equally well, or none. Never one that only sounds like it.
    func applications(named name: String) -> [FastPathApplication] {
        guard let appResolver else { return [] }
        let words = TextNormalizer.words(TextNormalizer.normalize(name))
        // "Aplicativo X" is X, unless some application is really called so.
        var asked = [(name: name, plain: words.joined(separator: " "))]
        if let bare = CommandGrammar.withoutApplicationNoun(words)?.joined(separator: " ") { asked.append((bare, bare)) }
        for (name, plain) in asked {
            if CommandGrammar.isCommonWord(plain) {
                if let app = appResolver.application(wholeNamed: plain) { return [app] }
                continue
            }
            if let app = appResolver.resolveApplication(named: name) { return [app] }
            if appResolver.hasApplicationAlias(plain) { continue }
            let tied = appResolver.tiedApplications(for: name)
            if tied.count > 1 { return tied }
            if let alias = grammar.effectiveAppAliases[plain], let app = appResolver.resolveApplication(named: alias) { return [app] }
        }
        return []
    }
}

extension CommandGrammar {
    /// The ones that may follow the name: "the Photoshop app".
    static let trailingApplicationNouns: Set<String> = ["app", "application", "program"]

    private static let leadingApplicationNouns = trailingApplicationNouns.union(["aplicativo", "aplicacao", "programa"])

    /// `words` without the one that says they name an application, before the name or after it; nil when none does.
    static func withoutApplicationNoun(_ words: [String]) -> [String]? {
        // The "app" of "whats app" is part of the name.
        guard words.count > 1, words.suffix(2) != ["whats", "app"] else { return nil }
        if leadingApplicationNouns.contains(words[0]) { return Array(words.dropFirst()) }
        if trailingApplicationNouns.contains(words[words.count - 1]) { return Array(words.dropLast()) }
        return nil
    }
}
