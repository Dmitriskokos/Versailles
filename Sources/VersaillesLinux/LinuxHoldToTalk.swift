import VersaillesPlatform
import VersaillesRuntime

/// Hold the shortcut to talk, tap it to type. The rule is the Mac's (`ShortcutHold`), and the microphone and the bar follow it as on
/// Windows (`WindowsHoldToTalk`, `WindowsInvocation`): here only the keys arrive, from the extension.
final class LinuxHoldToTalk: Sendable {
    private struct Queue {
        var down = false, delivering = false
        var waiting: [(ShortcutPhase, @Sendable () -> Void)] = []
        var work: [@Sendable () async -> Void] = []
        var running = false
    }
    private let queue = OSAllocatedUnfairLock(initialState: Queue())
    var isPressed: Bool { queue.withLock { $0.down } }
    func isHeard() { queue.withLock { $0.down = false } }

    /// Keep the original capture time even when the previous tap is still closing.
    func keys(_ phase: ShortcutPhase, at time: UInt64, for host: WindowsUIHost,
              follows: @escaping @Sendable () -> Bool = { true }) {
        queue.withLock { queue in
            queue.waiting.append((phase, { [self] in
                guard follows() else { return }
                self.queue.withLock { $0.down = phase == .pressed }
                host.onShortcut?(phase, time)
            }))
        }
        deliver()
    }

    /// A release or cancellation belongs to the opening in progress. Only a new press waits for its work to finish.
    private func deliver() {
        guard queue.withLock({ if $0.delivering { return false }; $0.delivering = true; return true }) else { return }
        while let send = queue.withLock({ queue -> (@Sendable () -> Void)? in
            guard let next = queue.waiting.first, !queue.running || next.0 != .pressed else {
                queue.delivering = false
                return nil
            }
            return queue.waiting.removeFirst().1
        }) { send() }
    }

    func enqueue(_ operation: @escaping @Sendable () async -> Void) {
        let start = queue.withLock {
            $0.work.append(operation)
            guard !$0.running else { return false }
            $0.running = true
            return true
        }
        guard start else { return }
        Task {
            while let next = queue.withLock({ queue -> (@Sendable () async -> Void)? in
                guard !queue.work.isEmpty else { queue.running = false; return nil }
                return queue.work.removeFirst()
            }) { await next() }
            deliver()
        }
    }
}
