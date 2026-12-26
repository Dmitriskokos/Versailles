import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// What the Window menu does on the Mac for the window in front: the shell does it here, for any program. As keys, F11 is a
/// switch that could enter instead of leaving, and Esc takes few programs out of full screen.
struct LinuxWindowCommand: MenuCommandPressing {
    private let shell = GnomeShell()
    private struct FullScreen: Encodable, Sendable { var id: UInt64, on: Bool, byKey: Bool }

    func pressMenuItem(titledAnyOf titles: [String], in app: AppRef, timeout: Duration) async -> MenuCommandOutcome {
        guard let on = Self.entersFullScreen(titles), let window = try? await shell.state().front, window.pid == app.pid,
              (try? await shell.call(
                "FullScreen", FullScreen(id: window.id, on: on, byKey: KnownApplications.isBrowser(app.bundleID)), as: Bool.self)) == true
        else { return .notPressed }
        return .pressed
    }

    /// Nil when the item is another one: no program has a menu bar to look for it in.
    static func entersFullScreen(_ titles: [String]) -> Bool? {
        [true, false].first { ScreenIntentResolver.fullScreenMenuTitles(enter: $0) == titles }
    }

    func pressMenuItem(
        titledAnyOf titles: [String], inSubmenuTitledAnyOf submenus: [String], in app: AppRef, timeout: Duration
    ) async -> MenuCommandOutcome {
        guard let side = ["Left", "Right"].first(where: titles.contains)?.lowercased() else { return .notPressed }
        do {
            let front = try await shell.state().front
            guard front?.pid == app.pid else {
                WindowsTrace.log("window: not put on the \(side), another one is in front (\(front?.pid ?? 0), and not \(app.pid))")
                return .notPressed
            }
            let keys = KeyCombo(key: side, modifiers: [.control, .function])
            try await shell.call("Keys", LinuxInputDriver.Keys(symbols: try LinuxInputDriver.symbols(for: keys)))
        } catch {
            WindowsTrace.log("window: not put on the \(side): \(error)")
            return .notPressed
        }
        return .pressed
    }
}
