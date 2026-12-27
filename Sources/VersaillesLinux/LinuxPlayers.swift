import Foundation
import VersaillesCore
import VersaillesPlatform

/// The players that are open, as they tell of themselves on the bus (MPRIS). Browsers tell there too, and are left out: going on
/// with "continua" must not play the video of a page nobody is looking at.
struct LinuxPlayers: PlayerTelling {
    /// Asks a program of the session something.
    typealias Ask = @Sendable (_ destination: String, _ path: String, _ interface: String, _ method: String, _ arguments: [BusArgument]) async throws -> BusValue

    private static let prefix = "org.mpris.MediaPlayer2."
    private static let path = "/org/mpris/MediaPlayer2"
    private static let player = "org.mpris.MediaPlayer2.Player"
    private let ask: Ask

    init(ask: @escaping Ask = { try await SessionBus.session.call($0, $1, $2, $3, $4, timeout: .milliseconds(500)) }) { self.ask = ask }

    func openPlayer() async -> OpenPlayer? {
        let found = await known()
        if found.contains(where: { $0.status == "Playing" }) { return .playing }
        return found.isEmpty ? nil : .stopped
    }

    func play() async -> PlayResult {
        let found = await known()
        if found.contains(where: { $0.status == "Playing" }) { return .alreadyPlaying }
        // The one that is paused was left halfway; one that is only stopped may have nothing to go on with.
        guard let one = found.first(where: { $0.status == "Paused" }) ?? found.first,
              (try? await ask(one.name, Self.path, Self.player, "Play", [])) != nil else { return .failed }
        return .started
    }

    /// The known players and what each says it does.
    private func known() async -> [(name: String, status: String)] {
        let names = (try? await ask("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ListNames", []))?[0]?.list ?? []
        var found: [(name: String, status: String)] = []
        for name in names.compactMap(\.text).filter({ $0.hasPrefix(Self.prefix) }).sorted() {
            // Its desktop entry says which program it is; without one, its name on the bus does ("vlc.instance42").
            let entry = await value("DesktopEntry", of: "org.mpris.MediaPlayer2", at: name)
            let own = name.dropFirst(Self.prefix.count).components(separatedBy: ".instance").first
            guard [entry, own].contains(where: { KnownApplications.isPlayer($0, on: .linux) }),
                  let status = await value("PlaybackStatus", of: Self.player, at: name) else { continue }
            found.append((name, status))
        }
        return found
    }

    private func value(_ property: String, of interface: String, at name: String) async -> String? {
        (try? await ask(name, Self.path, "org.freedesktop.DBus.Properties", "Get", [.text(interface), .text(property)]))?[0]?.text
    }
}
