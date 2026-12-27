import AppKit
import SwiftUI

/// Only this mouse path can respond to a prompt. There is no target/action or AXPress fallback.
struct ConfirmationClick: NSViewRepresentable {
    /// A button that went down before this moment (`NSEvent.timestamp`) answers nothing, whenever it comes up.
    var notBefore: @MainActor () -> TimeInterval = { 0 }
    let action: () -> Void

    func makeNSView(context: Context) -> ClickView { ClickView() }

    func updateNSView(_ view: ClickView, context: Context) {
        view.action = action
        view.notBefore = notBefore
    }

    final class ClickView: NSView {
        fileprivate var action: (() -> Void)?
        fileprivate var notBefore: @MainActor () -> TimeInterval = { 0 }
        /// Only the tests change it: an event they make never counts as the person's.
        var isFromPerson: (CGEvent) -> Bool = { ConfirmationClick.isUserInput($0) }
        private var pressedAt: TimeInterval?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            pressedAt = accepts(event, type: .leftMouseDown) ? event.timestamp : nil
        }

        override func mouseDragged(with event: NSEvent) {
            if !accepts(event, type: .leftMouseDragged) { pressedAt = nil }
        }

        override func mouseUp(with event: NSEvent) {
            let wentDown = pressedAt
            pressedAt = nil
            guard let wentDown, wentDown >= notBefore(), accepts(event, type: .leftMouseUp) else { return }
            action?()
        }

        private func accepts(_ event: NSEvent, type: NSEvent.EventType) -> Bool {
            guard let window, window.isVisible, event.window === window, event.type == type,
                  let source = event.cgEvent, isFromPerson(source) else { return false }
            let radius = bounds.height / 2
            return NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
                .contains(convert(event.locationInWindow, from: nil))
        }
    }

    static func isUserInput(_ event: CGEvent) -> Bool {
        isUserInput(sourceState: event.getIntegerValueField(.eventSourceStateID),
                    sourceProcess: event.getIntegerValueField(.eventSourceUnixProcessID),
                    userData: event.getIntegerValueField(.eventSourceUserData),
                    appProcess: Int64(getpid()))
    }

    /// The rule apart from the event: making an event asks the window server, which may not answer.
    static func isUserInput(sourceState: Int64, sourceProcess: Int64, userData: Int64, appProcess: Int64) -> Bool {
        userData != CGInputMapping.defaultAgentEventTag
            && sourceState == Int64(CGEventSourceStateID.hidSystemState.rawValue)
            && sourceProcess != appProcess
    }
}
