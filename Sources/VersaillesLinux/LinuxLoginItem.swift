import CLinux
import Foundation
import VersaillesRuntime

struct LinuxLoginItem: LoginItemSystem {
    private let file: URL
    private let program = "/usr/lib/versailles/VersaillesLinuxApp"

    init(config: URL = SavedSettings.configFolder) {
        file = config.appendingPathComponent("autostart/dev.versailles.Versailles.desktop")
    }

    func status() throws -> LoginItem.Status {
        guard FileManager.default.fileExists(atPath: file.path) else { return .off }
        let entry = g_key_file_new()
        defer { g_key_file_free(entry) }
        guard g_key_file_load_from_file(entry, file.path, GKeyFileFlags(rawValue: 0), nil) != 0 else {
            throw CocoaError(.fileReadUnknown)
        }
        func value(_ key: String) -> String? {
            guard let text = g_key_file_get_string(entry, "Desktop Entry", key, nil) else { return nil }
            defer { g_free(text) }
            return String(cString: text)
        }
        guard value("Type") == "Application", value("Exec") == program + " --quiet",
              value("Hidden") != "true", value("X-GNOME-Autostart-enabled") != "false" else { return .off }
        return .on
    }

    func setEnabled(_ enabled: Bool) throws {
        if !enabled {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        let entry = """
        [Desktop Entry]
        Type=Application
        Name=Versailles
        TryExec=\(program)
        Exec=\(program) --quiet
        StartupNotify=false

        """
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try entry.write(to: file, atomically: true, encoding: .utf8)
    }
}
