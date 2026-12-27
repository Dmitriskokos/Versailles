import Foundation

/// What a desktop program needs of the session, and nothing the app put there for itself.
///
/// A program the app opens — an application, a link, a file, the Settings window's own helper — is started with
/// only these names: the person's session (`PATH`, `HOME`, `USER`, the language, the display, the session bus),
/// never a variable this app set for its own use. The extension already declines to pass its socket and its
/// package name on (`ShellChannel` unsets them); this is the rule for everything else, in one place.
enum ChildEnvironment {
    /// The names a desktop program may inherit: the session's, not the app's.
    static let names: Set<String> = [
        "PATH", "HOME", "USER", "LOGNAME", "SHELL",
        "LANG", "LANGUAGE", "LC_ALL", "LC_ADDRESS", "LC_COLLATE", "LC_CTYPE", "LC_IDENTIFICATION",
        "LC_MEASUREMENT", "LC_MESSAGES", "LC_MONETARY", "LC_NAME", "LC_NUMERIC", "LC_PAPER", "LC_TELEPHONE", "LC_TIME",
        "DISPLAY", "WAYLAND_DISPLAY", "XDG_SESSION_TYPE", "XDG_CURRENT_DESKTOP", "XDG_SESSION_DESKTOP",
        "DBUS_SESSION_BUS_ADDRESS", "XAUTHORITY",
    ]

    /// Whether `name` is a name a desktop program may inherit: one of the session's, or a person's `XDG_*`,
    /// `GTK_*` or `QT_*` variable.
    static func passes(_ name: String) -> Bool {
        names.contains(name)
            || name.hasPrefix("XDG_") || name.hasPrefix("GTK_") || name.hasPrefix("QT_")
    }

    /// The environment `source` leaves for a child: only what passes. `extra` is what the caller means to add,
    /// and is kept whole — it is the caller's own, chosen on purpose.
    static func environment(from source: [String: String] = ProcessInfo.processInfo.environment,
                            extra: [String: String] = [:]) -> [String: String] {
        source.filter { passes($0.key) } .merging(extra) { _, new in new }
    }

    /// Sets this process's own environment for the children it starts, so a child that reads ours directly —
    /// a library that spawns one, say — sees the same filtered list `environment(from:)` would give it.
    /// Called once, at the start, before anything is opened.
    static func applyToSelf(_ set: (String, String?) -> Void = { name, value in
        if let value { setenv(name, value, 1) } else { unsetenv(name) }
    }) {
        for name in ProcessInfo.processInfo.environment.keys where !passes(name) {
            set(name, nil)
        }
    }
}
