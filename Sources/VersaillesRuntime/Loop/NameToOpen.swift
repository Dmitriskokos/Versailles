import VersaillesCore

/// What the name a model sends to be opened stands for, settled before the step is judged: the question, the gate, the
/// journal and the step then speak of one application, by its whole name, and the executor stays exact.
enum NameToOpen {
    case asWritten
    case completed(String)
    case several([FastPathApplication])
    /// The name it was asked for by, without the "app do" before it.
    case unknown(String)

    init(_ name: String, in resolver: (any FastPathApplicationResolving)?, system: HostSystem) {
        // As written: what the executor opens already (an installed app by its exact name, a folder or a page of Windows,
        // a running application or one not listed, by its identifier).
        guard let resolver, resolver.resolveExactApplication(named: name) == nil,
              system != .windows || !FastPathConfig.windowsSystemFolders.values.contains(name)
                && FastPathConfig.windowsSettingsPage(named: name) == nil,
              resolver.isApplicationRunning(bundleID: name) != true else { self = .asWritten; return }
        let engine = FastPathEngine(appResolver: resolver, system: system)
        let found = engine.applications(named: name)
        if found.count > 1 { self = .several(found); return }
        if let app = found.first { self = .completed(app.displayName); return }
        self = name.contains(".") && !name.contains(where: \.isWhitespace) ? .asWritten : .unknown(engine.withoutApplicationOf(name))
    }

    /// What the model is told after a name that no application answers to, with those that sound like it. Apart from the
    /// step's reason, which goes to the log: that one takes no name of an installed application.
    static func note(after reason: String, in resolver: (any FastPathApplicationResolving)?) -> String? {
        guard reason.hasPrefix(ApplicationOpenFailure.notFoundPrefix) else { return nil }
        let name = String(reason.dropFirst(ApplicationOpenFailure.notFoundPrefix.count))
        let similar = (resolver?.similarApplications(to: name) ?? []).map { "“\($0.displayName)”" }.joined(separator: ", ")
        return "No installed application answers to “\(name)”: do not open that name again."
            + (similar.isEmpty ? "" : " Installed with a similar name: \(similar).")
    }
}
