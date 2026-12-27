/// Why nothing on the screen can be seen or touched now. Only the person can change it, so they are told.
public enum ScreenOutOfReach: String, Error, Hashable, Sendable, CaseIterable {
    case locked
    /// A window of the system that asks for a permission or a password. It is for the person alone, and nothing else
    /// answers while it is open.
    case systemWindow
    /// Windows could not confirm the session, desktop or owner of a foreground window.
    case unknownScreen
    /// Keyboard input needs a destination even on an unlocked desktop.
    case noForegroundWindow
}

/// A screen refusal after some clicks, wheel turns or text blocks were already sent.
package struct PartialInput: Error, Equatable {
    package let reason: ScreenOutOfReach
    package let sent: Int
    package let total: Int

    package init(reason: ScreenOutOfReach, sent: Int, total: Int) {
        self.reason = reason
        self.sent = sent
        self.total = total
    }
}
