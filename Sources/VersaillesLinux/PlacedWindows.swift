import Foundation
import Synchronization
import VersaillesCore

/// A window that was put in its place right after its program opened. It is placed as soon as it shows, and the program may still take the size it
/// had the last time: it is then put there again, once, as `AXWindowMover.keep` does on the Mac. Behind the request, which does not wait for it.
///
/// One that the person touched is theirs from then on, and nothing is done once `limit` has passed.
final class PlacedWindows: Sendable {
    static let shared = PlacedWindows()

    private struct State {
        /// The last window that a request opened.
        var opened: (window: UInt64, at: ContinuousClock.Instant)?
        var look: Task<Void, Never>?
    }
    private let state = Mutex(State())
    private let limit: Duration
    /// How long a program that is changing its window is waited for.
    private let rest: Duration

    init(limit: Duration = .seconds(6), rest: Duration = .milliseconds(100)) { (self.limit, self.rest) = (limit, rest) }

    func opened(_ window: UInt64) { state.withLock { $0.opened = (window, .now) } }

    private func hasJustOpened(_ window: UInt64) -> Bool {
        state.withLock { $0.opened.map { $0.window == window && $0.at.duration(to: .now) < .seconds(15) } == true }
    }

    /// `window` is in its place now. `put` takes it there again.
    func keep(_ window: ShellWindow, by shell: GnomeShell, put: @escaping @Sendable () async -> Void) {
        guard hasJustOpened(window.id) else { return }
        let (news, heard) = AsyncStream<ShellMessage.Event>.makeStream()
        let isTouched = OSAllocatedUnfairLock(initialState: false)
        let subscription = shell.events { message in
            if case .input = message.event { isTouched.withLock { $0 = true } }
            heard.yield(message.event)
        }
        LinuxInputDriver.watchWindows(true)
        let end = Task { [limit] in
            try? await Task.sleep(for: limit)
            heard.finish()
        }
        let look = Task { [rest] in
            defer {
                end.cancel()
                LinuxInputDriver.watchWindows(false)
                withExtendedLifetime(subscription) {}
            }
            for await event in news {
                switch event {
                case .input, .presence(.some): return
                case .window(.closed, window.id, _): return
                case let .window(_, window.id, now?) where !Self.isThere(now, as: window):
                    // It may still be on its way to that size.
                    try? await Task.sleep(for: rest)
                    guard !Task.isCancelled, !isTouched.withLock({ $0 }) else { return }
                    await put()
                    return
                default: continue
                }
            }
        }
        state.withLock { state in
            state.look?.cancel()
            state.look = look
        }
    }

    /// The person said to stop, or asks for something else of a window.
    func forget() { state.withLock { $0.look.take() }?.cancel() }

    /// For the tests.
    func settled() async { await state.withLock { $0.look }?.value }

    private static func isThere(_ window: ShellWindow, as placed: ShellWindow) -> Bool {
        zip([window.frame.minX, window.frame.minY, window.frame.size.width, window.frame.size.height],
            [placed.frame.minX, placed.frame.minY, placed.frame.size.width, placed.frame.size.height]).allSatisfy { abs($0 - $1) <= 2 }
    }
}
