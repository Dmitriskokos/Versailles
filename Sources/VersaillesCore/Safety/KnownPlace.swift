import Foundation

/// The pages of the system's settings and the folders of the person's that this app opens from tables of its own. Opening one only
/// shows it, so it needs no question whoever spoke. What is changed there has its own rules.
enum KnownPlace {
    /// Whether the local grammar opens it by an address of the tables. The whole address counts: one with anything more, or written
    /// by a model or by the screen, may be of another place. And only when nothing else was asked for: more words may be about what is there.
    static func isOpenedByTheGrammar(_ step: ActionStep) -> Bool {
        guard step.origin == .fastPath, step.isAllThatWasAsked, case let .openURL(url) = step.action else { return false }
        return settingsPages.contains(url.absoluteString) || folders.contains(url.absoluteString)
    }

    /// A planner has no grammar marker. Match the whole destination in the request to the same tables.
    static func opensAsAsked(_ step: ActionStep, requestText: String?) -> Bool {
        guard case let .openURL(url) = step.action else { return false }
        if isOpenedByTheGrammar(step) { return true }
        guard settingsPages.contains(url.absoluteString) || folders.contains(url.absoluteString),
              let requestText, RequestIntent(requestText).asksToOpen else { return false }
        let words = TextNormalizer.words(TextNormalizer.normalize(requestText))
        guard let verb = words.firstIndex(where: ActionVerbs.open.contains) else { return false }
        let name = words.dropFirst(verb + 1).drop { ["a", "as", "o", "os", "the"].contains($0) }
        if let subject = FastPathConfig.settingsSubject(of: Array(name)),
           let page = FastPathConfig.macSettingsPages[subject.joined(separator: " ")] {
            return url.absoluteString == FastPathConfig.macSettingsScheme + page
        }
        let folder = name.filter { !["pasta", "folder"].contains($0) }.joined(separator: " ")
        return folderAddresses[folder] == url.absoluteString
    }

    /// Whether it opens a page of the settings of the system, which on Windows is opened by its name, like an application.
    static func isASettingsPage(_ action: Action, on system: HostSystem) -> Bool {
        switch action {
        case let .openURL(url): settingsPages.contains(url.absoluteString)
        case let .openApplication(name): system == .windows && FastPathConfig.windowsSettingsPage(named: name) != nil
        default: false
        }
    }

    private static let settingsPages = Set(FastPathConfig.macSettingsPages.values.map { FastPathConfig.macSettingsScheme + $0 })
    private static let folderAddresses = FastPathConfig.macSystemFolders(home: FileManager.default.homeDirectoryForCurrentUser)
    private static let folders = Set(folderAddresses.values)
}
