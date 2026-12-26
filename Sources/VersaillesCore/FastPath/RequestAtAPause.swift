import Foundation

/// A request said before a pause that is too short to end a sentence.
///
/// People pause inside a sentence, so who calls by name waits for half a second of silence. A request that is whole, harmless and
/// leaves nothing open can run sooner: when the person goes on after all, ``rest(of:in:)`` says what is still to be done of
/// the sentence, as `LiveSpeechCoordinator` does for the shortcut held.
public struct RequestAtAPause: Sendable {
    public enum Rest: Hashable, Sendable {
        case nothing
        /// `continues`: as `Transcript.continuesLastAction`.
        case request(String, continues: Bool)
        /// What ran is taken back first, and then this is asked as if nothing had run.
        case instead(String)
    }

    let fastPath: FastPathEngine
    private let applicationNames: @Sendable () -> [String]
    let locale: String

    public init(fastPath: FastPathEngine, applicationNames: @escaping @Sendable () -> [String], locale: String) {
        self.fastPath = fastPath
        self.applicationNames = applicationNames
        self.locale = locale
    }

    /// Whether `request` may run at the pause: one clause that is whole, whose way back is kept before it runs (`WaysBack`). It is taken
    /// if the person goes on with anything but another request (``rest(of:in:opened:whileSaid:)``). `isCalled`: said with the name. Without
    /// it, what is heard may be a talk, and only what always ran there does.
    public func mayRun(_ request: String, isCalled: Bool = true) -> Bool {
        if isCalled, isWholeOrder(request) { return true }
        // Where a window was, or how far a page was from its end, is not kept.
        guard let ran = runsAtAPause(request, opensSystemTools: isCalled), SpokenWindow.prefix(of: SpokenImperatives.canonical(request), using: fastPath).isEmpty else { return false }
        switch ran.clause {
        // "Os ajustes" may be the ones of any application.
        case .open: return !RiskClassifier.changesTheSystem(ran.application?.bundleID) || LiveSpeechTokens(request).words.contains { ["sistema", "system"].contains($0) }
        case .scroll: if case .scroll? = reading(request)?.actions.first { return true } else { return false }
        case .screen: return LiveSpeechTokens(request).words.count == 1 || reading(request)?.intent == .media(.pause)
        default: return false
        }
    }

    private func mayRunWhileSaid(_ request: String) -> Bool { runsAtAPause(request, opensSystemTools: false) != nil }

    func isAPause(_ word: String) -> Bool { runsAtAPause(word, opensSystemTools: false)?.clause == .screen }

    private func runsAtAPause(_ request: String, opensSystemTools: Bool) -> LiveSpeechRequest? {
        var live = coordinator()
        live.opensSystemTools = opensSystemTools
        let requests = live.atThePause(transcript(request))
        guard requests.count == 1, live.hasReadEverything, case .immediate = requests[0].kind,
              !SpokenSentence.stopsInTheMiddle(request) else { return nil }
        switch requests[0].clause {
        case .scroll, .screen, .navigation: return requests[0]
        case .open: return requests[0].application != nil ? requests[0] : nil
        case .newNote, .newWindow, .newTab, .newItem, .search, .other: return nil
        }
    }

    /// What denies, corrects or takes back.
    private static let holding = WithheldRequestData.negations.union(LiveSpeechCoordinator.correctionWords)
        .union(RequestRefusal.holding).union(["sem", "without"])

    static func held(_ sentence: String, locale: String) -> Bool {
        let words = LiveSpeechTokens(sentence).words.filter { $0 != "no" || locale.hasPrefix("en") }
        return !holding.isDisjoint(with: words) || zip(words, words.dropFirst()).contains { OpeningTakenBack.corrections.contains([$0, $1]) }
    }

    /// The next order of `sentence`, still being said, that is over and may run now: the person went on to another one. The same
    /// orders as at a pause, and none once anything is denied or taken back. `done`: those that ran already, as they were told.
    public func mayRunAlready(in sentence: String, after done: [String]) -> String? {
        if let last = done.last {
            let said = LiveSpeechTokens(sentence), read = done.flatMap { LiveSpeechTokens($0).words }
            if said.words.starts(with: read) {
                if isSiteCorrection(said, from: read.count, after: last) { return said.text(from: read.count) }
            }
        }
        guard !Self.held(sentence, locale: locale) else { return nil }
        if !SpokenWindow.prefix(of: SpokenImperatives.canonical(sentence), using: fastPath).isEmpty {
            guard var live = coordinator(after: done, in: sentence) else { return nil }
            return orders(live.atRest(transcript(sentence))).first
        }
        var live = coordinator()
        let requests = live.atRest(transcript(sentence))
        // Nothing after the last one: the pause tells.
        guard !live.hasReadEverything else { return nil }
        var ready: [String] = []
        for request in requests {
            // Read alone, as ``rest(of:in:)`` will: one that is not whole there would be asked again.
            guard case let .immediate(order) = request.kind, mayRunWhileSaid(order.text) else { break }
            ready.append(order.text)
        }
        guard ready.count > done.count, ready.starts(with: done) else { return nil }
        return ready[done.count]
    }

    /// Whether `text` goes on with what `order` opened: its site instead, or only the place of its window.
    public func goesOn(_ text: String, with order: String) -> Bool {
        isSiteCorrection(text, after: order) || OpeningTakenBack.application(in: order, locale, fastPath).map { app in
            [true, false].contains { text == SpokenWindow.order(placing: app, onTheLeft: $0, isEnglish: locale.hasPrefix("en")) }
        } == true
    }

    public func isSiteCorrection(_ text: String, after order: String) -> Bool { isSiteCorrection(LiveSpeechTokens(text), from: 0, after: order) }

    private func isSiteCorrection(_ said: LiveSpeechTokens, from start: Int, after order: String) -> Bool {
        var live = coordinator()
        guard let last = live.atThePause(transcript(order)).last, last.clause == .open, let app = last.application else { return false }
        return OpeningTakenBack.site(in: said, from: start, for: app.displayName, isOver: false, locale: locale, fastPath: fastPath) != nil
    }

    /// Whether `order`, one that ran, asked for an app.
    public func opensAnApp(_ order: String) -> Bool {
        var live = coordinator()
        // At a pause "abre o Terminal" waits for more of it, and after "abre o Terminal na" it does not.
        return live.atThePause(transcript(order)).first?.clause == .open || OpeningTakenBack.application(in: order, locale, fastPath) != nil
    }

    /// What is left of `sentence`, read again from its first word, once `done` ran at a pause of it. `opened`: the app it asked for
    /// did come to the front. `whileSaid`: `done` are orders that ran one by one as the next one began. `isAsked`: whether words said
    /// without the name are for the assistant. When neither the rest nor the whole is, all of it was a talk.
    public func rest(of done: String, in sentence: String, opened: Bool = true, whileSaid: Bool = false, isAsked: (String) -> Bool = { _ in true }) -> Rest {
        // The recognizer ends with a full stop whatever it hears before a pause.
        let done = done.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?…")))
        let known = LiveSpeechTokens(done).words, said = LiveSpeechTokens(sentence).words
        // "… por favor": bringing the app again would do no harm, and nothing either.
        if said.starts(with: known), said.dropFirst(known.count).allSatisfy(LiveSpeechCoordinator.softWords.contains) {
            // "… um pouco" is one step of the sound, and two ran.
            if !whileSaid, let whole = reading(sentence), let ran = reading(done), whole != ran { return .instead(sentence) }
            return .nothing
        }
        // A cough, and less of it was written this time.
        if known.starts(with: said) { return .nothing }
        // An application opened and then placed: what ran is not what was said, word by word.
        if opened, var live = coordinator(after: done.components(separatedBy: ", "), in: sentence), live.hasOpenedBeforeThePlace {
            return rest(from: live.ingest(transcript(sentence, isFinal: true)), of: sentence)
        }
        var live = coordinator()
        let ran = live.atThePause(transcript(done))
        // What was to be written in that app must not land in another.
        if !opened, opensAPlace(done) || ran.first?.clause == .open { return .request(sentence, continues: false) }
        // From the opening on: who takes it back also says what for.
        if let taken = openingTakenBack(from: sentence, ran: ran) { return .request(taken, continues: false) }
        guard whileSaid else {
            let next = anotherRequest(after: done, in: sentence)
            if case let .request(text, _) = next, isAsked(text) { return next }
            return isAsked(sentence) ? next : .instead(sentence)
        }
        return rest(from: live.ingest(transcript(sentence, isFinal: true)), of: sentence)
    }

    private func rest(from final: [LiveSpeechRequest], of sentence: String) -> Rest {
        switch final.last?.kind {
        case let .finalTurn(rest)?: .request(rest.text, continues: rest.continuesLastAction)
        // Read as something else now: it is asked whole, as if nothing had run.
        case .corrected?: .request(sentence, continues: false)
        // A stop comes with the turn of what was said after it, and has nothing left to stop.
        case .immediate?, .clauseTurn?, .deferred?, .finalHandled?, .stop?, nil: .nothing
        }
    }

    private func openingTakenBack(from sentence: String, ran: [LiveSpeechRequest]) -> String? {
        guard let last = ran.last, last.clause == .open, let app = last.application, case let .immediate(order) = last.kind else { return nil }
        let said = LiveSpeechTokens(SpokenImperatives.canonical(sentence)), opening = LiveSpeechTokens(order.text).words
        guard let start = said.words.indices.last(where: { said.words[$0...].starts(with: opening) }) else { return nil }
        let request = said.text(from: start)
        let opened = AppRef(bundleID: app.bundleID, name: app.displayName, pid: 0)
        return OpeningTakenBack(request, opened: opened, locale: locale, fastPath: fastPath) == nil ? nil : request
    }

    private func orders(_ requests: [LiveSpeechRequest]) -> [String] {
        requests.compactMap { if case let .immediate(order) = $0.kind { order.text } else { nil } }
    }

    /// One that read `sentence` as it was being said, and ran exactly `done`. Nil when the sentence does not come to that.
    private func coordinator(after done: [String], in sentence: String) -> LiveSpeechCoordinator? {
        var live = coordinator(), left = done.map { LiveSpeechTokens($0).words }[...]
        let said = LiveSpeechTokens(SpokenImperatives.canonical(sentence))
        for index in said.tokens.indices where !left.isEmpty {
            var next = live
            let ran = orders(next.atRest(transcript(said.text(of: 0..<(index + 1))))).map { LiveSpeechTokens($0).words }
            guard !ran.isEmpty, left.starts(with: ran) else { continue }
            (live, left) = (next, left.dropFirst(ran.count))
        }
        return left.isEmpty ? live : nil
    }

    private func coordinator() -> LiveSpeechCoordinator {
        LiveSpeechCoordinator(fastPath: fastPath, applicationNames: applicationNames, createsAfterPause: false)
    }

    private func transcript(_ text: String, isFinal: Bool = false) -> Transcript {
        let now = Date()
        return Transcript(id: UUID(), text: text, isFinal: isFinal, locale: locale, startedAt: now, updatedAt: now,
                          providerID: LiveSpeechCoordinator.clauseProviderID, origin: .wakePhrase)
    }
}
