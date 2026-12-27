import Foundation
import Synchronization
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// What the Window menu does on the Mac for the window in front: the shell does it here, for any program. As keys, F11 is a
/// switch that could enter instead of leaving, Esc takes few programs out of full screen, and the ones that tile a window may be turned
/// off, or be an arrow typed in it while the shortcut is held.
final class LinuxWindowCommand: MenuCommandPressing {
    let shell: GnomeShell
    let placed: PlacedWindows
    /// Why the last placement failed, for the router to say it as it happened: a window that fitted and ran out of time is
    /// not one that refused.
    private let failure = Mutex<WindowPlacementFailure?>(nil)

    init(shell: GnomeShell = GnomeShell(), placed: PlacedWindows = .shared) { (self.shell, self.placed) = (shell, placed) }

    private struct FullScreen: Encodable, Sendable { var id: UInt64, on: Bool, byKey: Bool }
    /// `part`: x, y, width and height, from 0 to 1, of what is free in the screen of the window. `byKey` leaves a browser's
    /// full screen with F11, as `FullScreen` does.
    private struct Place: Encodable, Sendable { var id: UInt64, part: [Double], byKey: Bool }
    /// What the shell answers: `true` from an older extension, or why the window did not go.
    private enum PlaceAnswer: Decodable, Equatable {
        case placed, saidRefused, saidTimedOut, saidTaken
        init(from decoder: Decoder) throws {
            let one = try decoder.singleValueContainer()
            if let went = try? one.decode(Bool.self) { self = went ? .placed : .saidRefused; return }
            self = switch try one.decode(String.self) {
            case "timeout": .saidTimedOut
            case "taken": .saidTaken
            default: .saidRefused
            }
        }

        var failure: WindowPlacementFailure? {
            switch self {
            case .placed: nil
            case .saidRefused: .refused
            case .saidTimedOut: .timedOut
            case .saidTaken: .taken
            }
        }
    }

    func pressMenuItem(titledAnyOf titles: [String], in app: AppRef, timeout: Duration) async throws -> MenuCommandOutcome {
        placed.forget()
        guard let on = Self.entersFullScreen(titles), let window = try await shell.state().front, window.pid == app.pid,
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
    ) async throws -> MenuCommandOutcome {
        failure.withLock { $0 = nil }
        guard let place = WindowPlace.allCases.first(where: { $0.itemTitles.first.map(titles.contains) == true }) else { return .notPressed }
        // The common account of the places, on a screen of 1000, gives the fractions the shell takes.
        let unit = place.frame(in: Rect(x: 0, y: 0, width: 1000, height: 1000))
        let part = [unit.minX, unit.minY, unit.size.width, unit.size.height].map { $0 / 1000 }
        do {
            guard let front = try await shell.state().front, front.pid == app.pid else {
                WindowsTrace.log("window: not put in place \(place.rawValue), another one is in front")
                return .notPressed
            }
            let answer = try await shell.call(
                "Place", Place(id: front.id, part: part, byKey: KnownApplications.isBrowser(app.bundleID)), as: PlaceAnswer.self)
            failure.withLock { $0 = answer.failure }
            guard answer == .placed else {
                WindowsTrace.log("window: did not go to place \(place.rawValue): \(answer)")
                return .notPressed
            }
            placed.wasPlaced(front.id, on: part)
        } catch let reason as ScreenOutOfReach {
            throw reason
        } catch {
            WindowsTrace.log("window: not put in place \(place.rawValue): \(error)")
            return .notPressed
        }
        return .pressed
    }

    /// Whatever is asked of a window next, the one before is not taken back to its place.
    func mayPlaceWindow(of app: AppRef) async -> Bool {
        placed.forget()
        return true
    }

    func forgetWindows() async { placed.forget() }

    func watchWindow(of app: AppRef, goingTo place: WindowPlace) async { placed.keep(by: shell) }

    func lastPlacementFailure() async -> WindowPlacementFailure? { failure.withLock { $0 } }
}
