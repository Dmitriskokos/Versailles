import Foundation
import VersaillesPlatform
import VersaillesRuntime

/// The settings of the person, which Foundation keeps in one file. One it cannot read is for it an empty one: every setting is the one of the
/// factory again, and the next one saved erases the file. The factory leaves the microphone open after a request.
public enum SavedSettings {
    /// Once the app began, what the person wants of the conversation is always written. Not there, it could not be read.
    private static let areChecked = OSAllocatedUnfairLock(initialState: false)

    /// The settings, and the folder they are in, are the person's own to read: 0600 and 0700.
    static let filePermissions = 0o600
    static let folderPermissions = 0o700

    /// Files created from now on are born closed (0600 under a 022 umask would be 0644); an older one is
    /// closed again when it is opened. Nothing else of this program's needs a more open creation.
    static func bornClosed() { _ = umask(0o077) }

    /// Closes `file` and its folder to their owner alone. A file that is not there is left alone.
    static func close(_ file: URL) {
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.setAttributes([.posixPermissions: folderPermissions], ofItemAtPath: folder.path)
        if FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.setAttributes([.posixPermissions: filePermissions], ofItemAtPath: file.path)
        }
    }

    static var configFolder: URL {
        let environment = ProcessInfo.processInfo.environment
        let chosen = environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        return chosen ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
    }

    /// Before anything reads or saves a setting.
    public static func check() {
        bornClosed()
        let file = configFolder.appendingPathComponent(ProcessInfo.processInfo.processName + ".plist")
        check(file, .standard)
        close(file)
        areChecked.withLock { $0 = true }
    }

    /// Puts aside a `file` that cannot be read, and closes the microphone after each request until the person opens it again in Settings.
    static func check(_ file: URL, _ defaults: UserDefaults, now: Date = Date()) {
        close(file)
        let isBroken = FileManager.default.fileExists(atPath: file.path) && !isReadable(file)
        if isBroken {
            let aside = file.deletingPathExtension().path + "-unreadable-\(Int(now.timeIntervalSince1970)).plist"
            let isKept = (try? FileManager.default.moveItem(atPath: file.path, toPath: aside)) != nil
            WindowsTrace.log("settings: the file could not be read, and \(isKept ? "was put aside" : "could not be put aside")")
        }
        if isBroken || defaults.object(forKey: WakeSettings.followUpEnabledKey) == nil {
            defaults.set(!isBroken && WakeSettings.defaultFollowUpEnabled, forKey: WakeSettings.followUpEnabledKey)
        }
    }

    private static func isReadable(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file) else { return false }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any]
    }

    /// For the microphone that opens by itself after a request.
    static func conversation(from defaults: UserDefaults = .standard, areChecked: Bool = areChecked.withLock { $0 }) -> WakeSettings {
        var settings = WakeSettings.load(from: defaults)
        if areChecked, defaults.object(forKey: WakeSettings.followUpEnabledKey) == nil { settings.followUpEnabled = false }
        return settings
    }
}
