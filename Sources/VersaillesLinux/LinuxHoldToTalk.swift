import VersaillesPlatform
import VersaillesRuntime

/// Hold the shortcut to talk, tap it to type. The rule is the Mac's (`ShortcutHold`), and the microphone and the bar follow it as on
/// Windows (`WindowsHoldToTalk`, `WindowsInvocation`): here only the keys arrive, from the extension.
final class LinuxHoldToTalk: Sendable {
    private let isDown = OSAllocatedUnfairLock(initialState: false)
    /// The keys are down, and nobody listens yet: a call by the name would take the microphone from them.
    var isPressed: Bool { isDown.withLock { $0 } }
    func isHeard() { isDown.withLock { $0 = false } }

    /// `at`: when the keys moved, on the clock of `MicrophoneTail`: what was said from the press on is in the request.
    func keys(_ phase: ShortcutPhase, at time: UInt64, for host: WindowsUIHost) {
        isDown.withLock { $0 = phase == .pressed }
        host.onShortcut?(phase, time)
    }
}
