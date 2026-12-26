import Foundation
import VersaillesCore

/// Whether an answer that went on by name (`StepByName`) may go on, on the screen that came. The model wrote it before that screen was there, so
/// it must be the one it expected: changed by the step before it, of the application or the page that step opened, whole, at rest, and with
/// no question open over it. Anything else is for the model to see first, as it always was.
enum NamesAhead {
    static func mayLook(on now: AccessibilitySnapshot, after last: RepeatedStepGuard.Worked?, leaving before: AccessibilitySnapshot?, opened: AppRef?) -> Bool {
        guard let last, last.changedScreen, let before, isAnother(now, than: before), !now.truncated, !now.elements.contains(where: DialogText.isDialog),
              !WaitingAnswers.isLoading(now, since: before) else { return false }
        switch last.action {
        case .openApplication: return opened?.pid == now.app.pid
        case let .activate(app): return app.pid == now.app.pid
        case let .openURL(url): return KnownApplications.isBrowser(now.app.bundleID) && SeenDone.isPage(url, on: now)
        default: return before.app.pid == now.app.pid
        }
    }

    /// `changedScreen` takes any movement of the picture for a change, and a cursor that blinks is one: here what is on it has to be another.
    /// Words alone do not tell: a clock and a "1 min ago" change by themselves.
    private static func isAnother(_ now: AccessibilitySnapshot, than before: AccessibilitySnapshot) -> Bool {
        func focused(_ screen: AccessibilitySnapshot) -> ScreenElement? { screen.elements.first { $0.id == screen.focusedElement } }
        func withoutWords(_ screen: AccessibilitySnapshot) -> Int {
            var screen = screen
            screen.elements.removeAll { $0.role == .staticText }
            return ContinuousScreenChange.fingerprint(screen)
        }
        let (new, old) = (focused(now), focused(before))
        return withoutWords(now) != withoutWords(before)
            || new?.role != old?.role || new?.label != old?.label || new?.title != old?.title || new?.frame != old?.frame
    }
}
