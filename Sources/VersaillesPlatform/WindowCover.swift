import VersaillesCore

/// The windows drawn over the window of an element, as the system's own list has them. Only those that take the mouse:
/// one that lets it through covers nothing.
public struct WindowCover: Sendable, Equatable {
    public struct Window: Sendable, Equatable {
        public var frame: Rect
        /// Who it belongs to; nil when the system does not say.
        public var app: AppRef?
        /// A dialog, a sheet or a panel that waits for an answer, or one that may be: nothing goes around it.
        public var asksForAnAnswer: Bool

        public init(frame: Rect, app: AppRef?, asksForAnAnswer: Bool = false) {
            (self.frame, self.app, self.asksForAnAnswer) = (frame, app, asksForAnAnswer)
        }
    }

    /// The window that holds the element.
    public var home: Rect
    /// The ones in front of it, front to back.
    public var windows: [Window]

    public init(home: Rect, windows: [Window]) {
        (self.home, self.windows) = (home, windows)
    }
}

/// The window the mouse would reach at a point, by the system's own list: nothing is asked of its application.
public struct WindowReached: Sendable, Equatable {
    /// The system's number for the window; 0 when no window is there (the desktop, the menu bar of a Mac).
    public var id: UInt64
    public var pid: Int32
    public var frame: Rect

    public init(id: UInt64, pid: Int32, frame: Rect) {
        self.id = id
        self.pid = pid
        self.frame = frame
    }

    public static let nothing = WindowReached(id: 0, pid: 0, frame: Rect(x: 0, y: 0, width: 0, height: 0))

    /// The same window, wherever it was moved to.
    public func isSameWindow(as other: WindowReached) -> Bool { id == other.id && pid == other.pid }
}
