import Foundation
import Synchronization
import VersaillesCore

/// A window that was put in its place right after its program opened. It is placed as soon as it shows, and the program may still take the size it
/// had the last time: once it stops changing, it is put there again. Behind the request, which does not wait for it.
///
/// Only that window is ever moved, by its own number, and one that the person touched is theirs from then on. Here it is seen as it is told;
/// the extension looks once more right before it moves the window (`PlaceAgain`), so what the person does meanwhile wins too.
final class PlacedWindows: Sendable {
    static let shared = PlacedWindows()

    private struct State {
        /// The last window that a request opened, and the last one put in a place.
        var opened: (window: UInt64, at: DispatchTime)?
        var placed: (window: UInt64, part: [Double])?
        var attempt: UInt64 = 0
        var look: (task: Task<Void, Never>, leave: @Sendable () -> Void)?
    }
    private struct Again: Encodable, Sendable { var id: UInt64, part: [Double], since: UInt64, attempt: UInt64, seen: [Double] = [] }
    private struct Left: Encodable, Sendable { var attempt: UInt64 }
    private enum Answer: String, Decodable { case there, changing, put, left }
    private enum News: Sendable { case told(ShellMessage.Event), calm(Int) }

    private let state = Mutex(State())
    private let limit: Duration
    /// How long the window has to stay as it is before it is looked at: a program may change it more than once in a row.
    private let rest: Duration
    /// A program that changes it once more after it was put back gets one more. Any more would be to fight over it.
    static let most = 2

    init(limit: Duration = .seconds(6), rest: Duration = .milliseconds(250)) { (self.limit, self.rest) = (limit, rest) }

    func opened(_ window: UInt64) { state.withLock { $0.opened = (window, .now()) } }
    func wasPlaced(_ window: UInt64, on part: [Double]) { state.withLock { $0.placed = (window, part) } }

    /// Keeps the window that was just placed where it is, when it is the one that was just opened.
    func keep(by shell: GnomeShell) {
        guard !Task.isCancelled else { return }
        state.withLock { state in
            guard let opened = state.opened, let placed = state.placed, opened.window == placed.window,
                  DispatchTime.now().uptimeNanoseconds - opened.at.uptimeNanoseconds < 15_000_000_000 else { return }
            state.attempt += 1
            let window = Again(id: placed.window, part: placed.part, since: opened.at.uptimeNanoseconds / 1000, attempt: state.attempt)
            state.look?.task.cancel()
            state.look = (watch(window, by: shell), { shell.send("LeavePlaced", Left(attempt: window.attempt)) })
        }
    }

    private func watch(_ window: Again, by shell: GnomeShell) -> Task<Void, Never> {
        let (news, heard) = AsyncStream<News>.makeStream()
        let subscription = shell.events { heard.yield(.told($0.event)) }
        LinuxInputDriver.watchWindows(true)
        return Task { [limit, rest] in
            let end = Task {
                try? await Task.sleep(for: limit)
                heard.finish()
            }
            defer {
                end.cancel()
                LinuxInputDriver.watchWindows(false)
                withExtendedLifetime(subscription) {}
            }
            // The first change told is that of being put in its place.
            var frame: Rect?, changes = 0, times = 0
            for await event in news {
                switch event {
                case .told(.input), .told(.presence(.some)), .told(.window(.closed, window.id, _)): return
                case let .told(.focus(other?, _)) where other != window.id: return
                case let .told(.window(_, window.id, now?)) where now.frame != frame:
                    frame = now.frame
                    changes += 1
                    Task { [changes] in
                        try? await Task.sleep(for: rest)
                        heard.yield(.calm(changes))
                    }
                case .calm(changes):
                    guard !Task.isCancelled, let frame else { return }
                    var window = window
                    window.seen = [frame.minX, frame.minY, frame.size.width, frame.size.height]
                    switch try? await shell.call("PlaceAgain", window, as: Answer.self) {
                    case .there, .changing: continue
                    case .put: times += 1
                    case .left, nil: return
                    }
                    WindowsTrace.log("window put again")
                    if times == Self.most { return }
                default: continue
                }
            }
        }
    }

    /// The person said to stop, or asks for something else of a window. The shell is told too: it may be about to move it.
    func forget() {
        let look = state.withLock { state in
            state.placed = nil
            return state.look.take()
        }
        look?.task.cancel()
        look?.leave()
    }

    /// For the tests.
    func settled() async { await state.withLock { $0.look?.task }?.value }
}
