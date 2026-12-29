import Synchronization
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesLinux

@Suite("The players that tell of themselves")
struct LinuxPlayersTests {
    /// A bus where each name has a desktop entry and a status, and remembers who was told to play.
    private final class Bus: Sendable {
        let players: [String: (entry: String?, status: String)]
        let told = Mutex<[String]>([])
        init(_ players: [String: (entry: String?, status: String)]) { self.players = players }

        var asked: LinuxPlayers {
            LinuxPlayers { [self] destination, _, _, method, arguments in
                switch method {
                case "ListNames": return .list([.list((["org.gnome.Shell"] + players.keys).map(BusValue.text))])
                case "Get":
                    guard case let .text(property) = arguments[1], let player = players[destination],
                          let value = property == "PlaybackStatus" ? player.status : player.entry
                    else { throw VersaillesError.unsupported("No such property") }
                    return .list([.text(value)])
                default:
                    told.withLock { $0.append(destination) }
                    return .list([])
                }
            }
        }
    }

    private static let mpris = "org.mpris.MediaPlayer2."

    @Test func aMissingPlayerIsNotARefusal() async {
        let bus = Bus([:])
        #expect(await bus.asked.play() == .unavailable)
    }

    @Test func anUnknownStatusIsNotStopped() async {
        let bus = Bus([Self.mpris + "vlc": ("vlc", "Unknown")])
        #expect(await bus.asked.openPlayer() != .stopped)
        _ = await bus.asked.play()
        #expect(bus.told.withLock { $0 }.isEmpty)
    }

    @Test func thePausedPlayerIsToldToPlay() async {
        let bus = Bus([Self.mpris + "rhythmbox": ("org.gnome.Rhythmbox3", "Stopped"), Self.mpris + "spotify": ("spotify", "Paused"),
                       Self.mpris + "firefox.instance_1": ("firefox", "Paused")])
        #expect(await bus.asked.openPlayer() == .stopped)
        #expect(await bus.asked.play() == .started)
        #expect(bus.told.withLock { $0 } == [Self.mpris + "spotify"])
    }

    @Test func oneWithNoDesktopEntryIsKnownByItsName() async {
        let bus = Bus([Self.mpris + "vlc.instance42": (nil, "Stopped")])
        #expect(await bus.asked.play() == .started)
        #expect(bus.told.withLock { $0 } == [Self.mpris + "vlc.instance42"])
    }

    @Test func nobodyIsToldWhileOnePlays() async {
        let bus = Bus([Self.mpris + "spotify": ("spotify", "Playing"), Self.mpris + "vlc": ("vlc", "Paused")])
        #expect(await bus.asked.openPlayer() == .playing)
        #expect(await bus.asked.play() == .alreadyPlaying)
        #expect(bus.told.withLock { $0 }.isEmpty)
    }

    /// The video of a page is no player of the person's.
    @Test func aBrowserIsLeftAlone() async {
        let bus = Bus([Self.mpris + "chromium.instance7": ("google-chrome", "Paused"), Self.mpris + "firefox": (nil, "Paused")])
        #expect(await bus.asked.openPlayer() == nil)
        #expect(await bus.asked.play() == .unavailable)
    }
}
