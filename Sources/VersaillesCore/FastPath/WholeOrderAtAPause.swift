import Foundation

/// What only the pause runs, never the middle of a sentence: known folders, pages of the settings, the sound and the tab beside this one.
extension RequestAtAPause {
    /// What this computer does for some words, with no model and no screen.
    struct Order: Hashable {
        var actions: [Action]
        var intent: ScreenIntent?
    }

    /// Whether `request` is one of those, and nothing goes on from its words: no longer name, no number, no amount.
    func isWholeOrder(_ request: String) -> Bool {
        guard !SpokenSentence.stopsInTheMiddle(request), let order = reading(request) else { return false }
        let words = TextNormalizer.words(TextNormalizer.normalize(request))
        return switch order.intent {
        case nil: opensAPlace(order.actions) ? !isContinued(words) : order.actions.count == 1 && TabCommands.isSwitchLine(try? order.actions[0].line)
        case .volume?, .mute?: words.count > 1 && !words.contains { Int($0) != nil }
        default: false
        }
    }

    func opensAPlace(_ request: String) -> Bool { reading(request).map { opensAPlace($0.actions) } == true }

    /// A page of the settings, or a folder this computer knows by name.
    private func opensAPlace(_ actions: [Action]) -> Bool {
        let folders = fastPath.config.systemFolders.values
        switch actions.first {
        case let .openURL(url)?: return actions.count == 1 && (url.scheme == "x-apple.systempreferences" || folders.contains(url.absoluteString))
        case let .openApplication(name)?:
            if fastPath.system == .windows {
                return actions.count == 1 && (folders.contains(name) || FastPathConfig.windowsSystemFolders.values.contains(name)
                    || FastPathConfig.windowsSettingsPage(named: name) != nil)
            }
            // Its identifier, and not its name, is what a folder opens it by.
            return actions.count == 2 && name == CommandGrammar.fileManagerBundleID
        default: return false
        }
    }

    /// An installed application may have a longer name that begins so.
    private func isContinued(_ words: [String]) -> Bool {
        fastPath.isApplicationNameContinued(TextNormalizer.stripLeadingArticle(words.dropFirst().joined(separator: " "))) == true
    }

    /// What `text` alone does, all of it. Nil when a model or the screen has a part in it.
    func reading(_ text: String) -> Order? {
        let now = Date()
        // As overheard speech, for the same reason as `LiveSpeechCoordinator`: half a sentence is no request then.
        let decision = fastPath.evaluate(transcript: Transcript(id: UUID(), text: SpokenImperatives.canonical(text), isFinal: true, locale: locale, startedAt: now,
                                                                updatedAt: now, providerID: LiveSpeechCoordinator.clauseProviderID, origin: .openMicrophone),
                                         sessionOpen: true, snapshot: nil, lastActionLine: nil)
        guard decision.route == .local, !decision.stop, decision.clarification == nil, decision.remainder == nil,
              !decision.actions.isEmpty || decision.intent != nil, decision.actions.isEmpty || decision.intent == nil else { return nil }
        return Order(actions: decision.actions, intent: decision.intent)
    }

    /// The request said after `done` in `sentence`. What follows may as well be a name, an amount, a condition or a denial, or tell that all of
    /// it was a talk: anything that is not surely a request of its own takes back what ran. The recognizer writes a comma at a pause, so
    /// a comma tells nothing.
    func anotherRequest(after done: String, in sentence: String) -> Rest {
        let known = LiveSpeechTokens(done).words
        // "Pausa" alone reads as a stop, and with nothing to stop it pauses, as "pausa o vídeo" does.
        let order = reading(done) ?? (known.count == 1 && isAPause(done) ? Order(actions: [], intent: .media(.pause)) : nil)
        if let order, reading(sentence) == order { return .nothing }
        let said = LiveSpeechTokens(sentence), words = said.words
        // From the longest: "por favor" goes with what ran.
        for end in words.indices.dropFirst().reversed() where !LiveSpeechSegmenter.connectors.contains(words[end - 1]) {
            guard words[..<end].elementsEqual(known) || order != nil && reading(said.text(of: 0..<end)) == order else { continue }
            guard let next = words[end...].firstIndex(where: { !LiveSpeechSegmenter.connectors.contains($0) }) else { continue }
            if isARequest(said.text(from: next), isJoined: next > end) { return .request(said.text(from: end), continues: false) }
        }
        return .instead(sentence)
    }

    /// `isJoined`: "e", "depois" or the like came before it.
    private func isARequest(_ text: String, isJoined: Bool) -> Bool {
        let hasVerb = LiveSpeechTokens(text).words.first.map(LiveSpeechSegmenter.actionVerbs.contains) == true
        if isJoined, hasVerb { return true }
        // "Documentos" alone opens the folder, and here it may be the end of a name.
        guard let order = reading(text) else { return false }
        return switch order.actions.first {
        case .openApplication?, .openURL?: hasVerb
        default: true
        }
    }
}
