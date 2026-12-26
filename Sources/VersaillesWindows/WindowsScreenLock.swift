import Foundation
import CWinNative

/// What the two Windows sources say about a locked screen.
enum ScreenLockAnswer: Equatable, Sendable {
    case locked, unlocked, unknown
}

/// The one place that decides whether Windows is showing a locked or secure screen.
///
/// The session query and the active input desktop are asked separately. One that says "locked" wins; when one
/// cannot answer, the other's answer stands. Only when neither can does the app stop acting, and say so.
/// Every failure of either source is counted and written to the trace.
enum WindowsScreenLock {
    /// A three-way reading of one source: `-1` could not answer, `0` unlocked, `1` locked.
    typealias Probe = @Sendable () -> Int32

    struct Report: Equatable, Sendable {
        var decision: ScreenLockAnswer
        var session: ScreenLockAnswer
        var desktop: ScreenLockAnswer
        var sessionFailures: Int
        var desktopFailures: Int
    }

    /// Process-wide: a source that keeps failing must show over time, not start again at each reading.
    private static let failures = Failures()
    private final class Failures: @unchecked Sendable {
        private let lock = NSLock()
        private var session = 0, desktop = 0
        func note(session: Bool, desktop: Bool) -> (Int, Int) {
            lock.withLock {
                if session { self.session += 1 }
                if desktop { self.desktop += 1 }
                return (self.session, self.desktop)
            }
        }
    }

    static func decide(
        session: Probe = { versailles_win_session_locked() },
        desktop: Probe = { versailles_win_desktop_locked() }
    ) -> Report {
        let sessionAnswer = read(session)
        let desktopAnswer = read(desktop)
        let failed = (sessionAnswer == .unknown, desktopAnswer == .unknown)
        let (sessionFailures, desktopFailures) = failures.note(session: failed.0, desktop: failed.1)
        if failed.0 || failed.1 {
            WindowsTrace.log("screen lock source failed session=\(sessionFailures) desktop=\(desktopFailures)")
        }
        return Report(decision: resolve(session: sessionAnswer, desktop: desktopAnswer),
                      session: sessionAnswer, desktop: desktopAnswer,
                      sessionFailures: sessionFailures, desktopFailures: desktopFailures)
    }

    static func resolve(session: ScreenLockAnswer, desktop: ScreenLockAnswer) -> ScreenLockAnswer {
        if session == .locked || desktop == .locked { return .locked }
        if session == .unlocked || desktop == .unlocked { return .unlocked }
        return .unknown
    }

    private static func read(_ probe: Probe) -> ScreenLockAnswer {
        switch probe() {
        case 1: return .locked
        case 0: return .unlocked
        default: return .unknown
        }
    }
}
