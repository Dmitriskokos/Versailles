import Foundation

/// What is said right after an opening that already ran, and takes it back: "abre o Notas… não, o Safari", "… deixa pra lá".
///
/// Only another app in its place, or nothing at all, does: "não fecha o Mail" and "aliás, cria uma nota" are about what comes next.
public enum OpeningTakenBack: Hashable, Sendable {
    case dropped
    /// The request without what was taken back.
    case replaced(by: String)

    /// `text`: what was said after `opened` came, or the request from that opening on.
    public init?(_ text: String, opened: AppRef, locale: String, fastPath: FastPathEngine) {
        let said = LiveSpeechTokens(SpokenImperatives.canonical(text)), words = said.words
        let isEnglish = locale.hasPrefix("en")

        func application(in clause: String) -> FastPathApplication? {
            if let window = SpokenWindow.prefix(of: clause, using: fastPath).first,
               window.end == LiveSpeechTokens(clause).words.count { return window.application }
            let now = Date()
            let heard = Transcript(id: UUID(), text: clause, isFinal: true, locale: locale, startedAt: now, updatedAt: now,
                                   providerID: LiveSpeechCoordinator.clauseProviderID, origin: .shortcut)
            let decision = fastPath.evaluate(transcript: heard, sessionOpen: true, snapshot: nil, lastActionLine: nil)
            guard decision.route == .local, decision.intent == nil, decision.actions.count == 1,
                  case let .openApplication(name) = decision.actions[0] else { return nil }
            return fastPath.appResolver?.resolveExactApplication(named: name)
        }
        /// How many words from `index` on correct what was said before them.
        func correction(at index: Int) -> Int {
            // "Abre o Notas no Safari" corrects nothing. "No o Safari" is how Apple's recognizer writes some "não, o Safari".
            if words[index] == "no", !isEnglish { return index + 1 < words.count && ["o", "a"].contains(words[index + 1]) ? 1 : 0 }
            if LiveSpeechCoordinator.correctionWords.contains(words[index]) { return 1 }
            return Self.corrections.contains { words[index...].starts(with: $0) } ? 2 : 0
        }
        func isTheOpened(_ application: FastPathApplication) -> Bool {
            application.bundleID == opened.bundleID || TextNormalizer.normalize(application.displayName) == TextNormalizer.normalize(opened.name)
        }
        func isDropped(from index: Int) -> Bool {
            RequestRefusal.takesBackWhatRan(said.text(from: index), isEnglish: isEnglish)
        }

        var start = words.firstIndex { !LiveSpeechSegmenter.connectors.contains($0) } ?? words.count
        guard start < words.count else { return nil }
        if Self.opens(words[start]) {
            guard let cut = (start + 1..<words.count).first(where: { correction(at: $0) > 0 || isEnglish && words[$0] == "not" || isDropped(from: $0) }),
                  let first = application(in: said.text(of: start..<cut).trimmingConnectors()), isTheOpened(first) else { return nil }
            start = cut
        }
        if let request = Self.site(in: Array(words[start...]), for: opened.name, locale: locale, fastPath: fastPath) {
            self = .replaced(by: request)
            return
        }
        if isDropped(from: start) {
            self = .dropped
            return
        }
        var next = start
        while next < words.count, case let length = correction(at: next), length > 0 { next += length }
        guard next > start, next < words.count else { return nil }
        // "Abre o Notas e não o Safari", "abre o Notas, não o Safari": the Notas it is.
        if next == start + 1, start > 0, !said.tokens[start].punctuationAfter, ["nao", "no"].contains(words[start]),
           ["e", "and"].contains(words[start - 1]) || words[start] == "nao" && said.tokens[start - 1].punctuationAfter { return nil }
        // "Não, pera, o Safari", and "ou melhor, o Safari" written as "ou melhor ou Safari".
        while next < words.count, RequestRefusal.waiting.contains(words[next]) || ["ou", "or"].contains(words[next]) {
            // "Não, para a música" is no app called Música.
            if StopPhrases.stopVerbs.contains(words[next]),
               !said.tokens[next].punctuationAfter || LiveSpeechSegmenter.startsStopClause(words, at: next) && words[next] == "para" { return nil }
            next += 1
        }
        guard next < words.count else { return nil }
        let hasVerb = Self.opens(words[next])
        // "Não abre o Safari" denies the next one, and "não, abre o Safari" takes back the one before.
        if hasVerb, ["nao", "no"].contains(words[next - 1]), !said.tokens[next - 1].punctuationAfter { return nil }
        let verb = hasVerb ? "" : isEnglish ? "open " : "abre "
        let clause = said.text(of: next..<LiveSpeechSegmenter.clauseEnd(in: said, from: next))
        // With no verb only a whole name is one: "abre sim" would be read as the Mail.
        guard hasVerb || Self.isWholeName(clause, fastPath), let other = application(in: verb + clause), !isTheOpened(other) else { return nil }
        self = .replaced(by: verb + said.text(from: next))
    }

    /// Only the site of the app just named. "Não, o site do banco" names something else.
    static func site(in words: [String], for name: String, locale: String, fastPath: FastPathEngine) -> String? {
        let english = locale.hasPrefix("en")
        guard let first = words.first, (english ? ["no", "not"] : ["nao"]).contains(first) else { return nil }
        let article = english ? "the" : "o"
        var rest = words.dropFirst()
        if rest.first == article { rest = rest.dropFirst() }
        if let app = rest.first, ["app", "aplicativo", "application"].contains(app) {
            rest = rest.dropFirst()
            if rest.first == article { rest = rest.dropFirst() }
        } else if first == "not" { return nil }
        guard rest.count == 1, let last = rest.first, ["site", "website"].contains(last),
              let url = fastPath.grammar.tabSite(TextNormalizer.words(TextNormalizer.normalize(name))),
              ["https", "http"].contains(url.scheme?.lowercased()), url.host != nil else { return nil }
        let request = english ? "open the website of \(name)" : "abre o site do \(name)"
        let now = Date()
        let heard = Transcript(id: UUID(), text: request, isFinal: true, locale: locale, startedAt: now, updatedAt: now,
                               providerID: LiveSpeechCoordinator.clauseProviderID, origin: .shortcut)
        let decision = fastPath.evaluate(transcript: heard, sessionOpen: true, snapshot: nil, lastActionLine: nil)
        guard decision.route == .local, decision.actions == [.openURL(url)], decision.clarification == nil else { return nil }
        return request
    }

    private static func isWholeName(_ clause: String, _ fastPath: FastPathEngine) -> Bool {
        let said = LiveSpeechTokens(clause)
        let start = said.words.firstIndex { !["o", "a", "os", "as", "um", "uma", "the"].contains($0) } ?? said.words.count
        let end = said.words.lastIndex { !LiveSpeechCoordinator.softWords.contains($0) }.map { $0 + 1 } ?? 0
        guard start < end else { return false }
        let name = said.text(of: start..<end).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        return fastPath.appResolver?.application(wholeNamed: name) != nil
    }

    private static func opens(_ word: String) -> Bool { ["abre", "abra", "abrir", "open"].contains(word) }

    /// Two words each.
    static let corrections = [["quer", "dizer"], ["ou", "melhor"], ["na", "verdade"], ["i", "mean"], ["or", "rather"]]
}

private extension String {
    /// "Abre o Notas e… não, o Safari": without the "e".
    func trimmingConnectors() -> String {
        let said = LiveSpeechTokens(self)
        let end = said.words.lastIndex { !LiveSpeechSegmenter.connectors.contains($0) }.map { $0 + 1 } ?? 0
        return said.text(of: 0..<end)
    }
}
