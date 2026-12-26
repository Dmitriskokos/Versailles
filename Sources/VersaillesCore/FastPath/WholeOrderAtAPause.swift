import Foundation

/// What only the pause runs, never the middle of a sentence: known folders, pages of the settings, the sound, tabs and pages.
extension RequestAtAPause {
    /// What this computer does for some words, with no model and no screen.
    struct Order: Hashable {
        var actions: [Action]
        var intent: ScreenIntent?
    }

    /// Whether `request` is one of those, and is undone where it would run now: a page goes forward again, a closed tab comes back.
    func isWholeOrder(_ request: String) -> Bool {
        guard !SpokenSentence.stopsInTheMiddle(request), let order = wholeOrder(request) else { return false }
        guard case let .press(combo)? = order.actions.first else { return true }
        let front = fastPath.appResolver?.frontBundleID()
        return switch combo.key {
        case "w": front.map { KnownApplications.isBrowser($0) } == true
        case "tab": true
        default: PageHistory.isKept(by: front, showing: nil)
        }
    }

    /// What `request` does, when nothing goes on from its words: no longer name, no number, no amount.
    func wholeOrder(_ request: String) -> Order? {
        guard let order = reading(request) else { return nil }
        let words = TextNormalizer.words(TextNormalizer.normalize(request))
        let isWhole = switch order.intent {
        case nil: opensAPlace(order.actions) ? !isContinued(words) : Self.goesToAPage(order.actions, words)
        case .volume?, .mute?: words.count > 1 && !words.contains { Int($0) != nil }
        case let .media(command)?: switch command {
            case .next, .previous: !MediaCommands.mediaNouns.isDisjoint(with: words)
            // "Toca a música" may go on with its name.
            case .play: Self.resuming.contains(words[0]) || !MediaCommands.mediaNouns.isDisjoint(with: words) && !Self.playing.contains(words[0])
            case .pause, .playPause: false
            }
        // "Aba vinte… e três".
        case let .tab(.position(number))?: number < 20
        case .tab(.last)?, .tab(.secondToLast)?: true
        default: false
        }
        return isWhole ? order : nil
    }

    private static let resuming: Set<String> = ["despausa", "unpause"]
    private static let playing: Set<String> = ["toca", "toque", "play"]
    private static let pointing: Set<String> = ["esta", "essa", "this"]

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

    /// Another tab, the page before or after, or this tab closed. "Volta" may go on with "dez segundos", and "fecha a aba" with a name.
    private static func goesToAPage(_ actions: [Action], _ words: [String]) -> Bool {
        guard case let .press(combo)? = actions.first else { return false }
        if actions.allSatisfy({ TabCommands.isSwitchLine(try? $0.line) }) { return true }
        guard actions.count == 1, combo.modifiers == [.command] else { return false }
        return switch combo.key {
        case "left-bracket", "right-bracket": words.contains("pagina") || words.contains("page")
        case "w": TabCommands.namesOneTab(words: words) && !pointing.isDisjoint(with: words)
        default: false
        }
    }

    private func decision(for text: String) -> FastPathDecision {
        let now = Date()
        // As overheard speech, for the same reason as `LiveSpeechCoordinator`: half a sentence is no request then.
        return fastPath.evaluate(transcript: Transcript(id: UUID(), text: SpokenImperatives.canonical(text), isFinal: true, locale: locale, startedAt: now,
                                                        updatedAt: now, providerID: LiveSpeechCoordinator.clauseProviderID, origin: .openMicrophone),
                                 sessionOpen: true, snapshot: nil, lastActionLine: nil)
    }

    private func reading(_ text: String) -> Order? {
        let decision = decision(for: text)
        guard decision.route == .local, !decision.stop, decision.clarification == nil, decision.remainder == nil,
              !decision.actions.isEmpty || decision.intent != nil, decision.actions.isEmpty || decision.intent == nil else { return nil }
        return Order(actions: decision.actions, intent: decision.intent)
    }

    /// What is left of `sentence` once `order` ran. The whole of it, marked as going on with what was done, when its words say nothing alone.
    func rest(after order: Order, in sentence: String, opened: Bool) -> Rest {
        // What is to be done in that folder must not land in another window.
        if !opened, case .openApplication? = order.actions.first { return .request(sentence, continues: false) }
        let whole = reading(sentence)
        if whole == order { return .nothing }
        if case let .volume(done)? = order.intent, case let .volume(asked)? = whole?.intent, (done > 0) == (asked > 0) {
            return abs(asked) > abs(done) ? .request(volume(asked - done), continues: false) : .nothing
        }
        let said = LiveSpeechTokens(sentence), words = said.words
        var hasBegun = false
        // From the longest: "por favor" goes with what ran.
        for end in words.indices.dropFirst().reversed() where reading(said.text(of: 0..<end)) == order {
            hasBegun = true
            guard LiveSpeechSegmenter.connectors.contains(words[end]) || said.tokens[end - 1].punctuationAfter else { continue }
            guard let next = words[end...].firstIndex(where: { !LiveSpeechSegmenter.connectors.contains($0) }) else { return .nothing }
            let asked = said.text(from: next)
            // Nothing is left to stop.
            if StopPhrases.onlyStops(asked) { return .nothing }
            if LiveSpeechCoordinator.correctionWords.contains(words[next]) { break }
            // "Apaga tudo" may be said to anybody there, but not after an order.
            if LiveSpeechSegmenter.actionVerbs.contains(words[next]) || decision(for: asked).route != .ignore { return .request(said.text(from: end), continues: false) }
        }
        return .request(sentence, continues: hasBegun)
    }

    /// The request for `steps` presses of the volume key, each a sixteenth of the whole.
    private func volume(_ steps: Int) -> String {
        let percent = (abs(steps) * 100 - 50 + 15) / 16
        return locale.hasPrefix("en") ? "turn the volume \(steps > 0 ? "up" : "down") by \(percent) percent"
            : "\(steps > 0 ? "aumenta" : "abaixa") o volume em \(percent) por cento"
    }
}
