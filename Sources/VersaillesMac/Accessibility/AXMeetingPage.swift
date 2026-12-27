import AppKit
import ApplicationServices
import Foundation
import VersaillesPlatform

/// Whether a browser has the page of a meeting open, by the titles of its windows and tabs (`MeetingPage`). They are compared and
/// forgotten.
///
/// Only the frame of each window is read, never the page, and all of it is over by `limit`. What could not be read in time shows no meeting.
enum AXMeetingPage {
    static let limit: Duration = .milliseconds(150)
    /// A question looks many times a second at what plays, and a meeting does not come and go like that.
    static let lasts: Duration = .seconds(2)
    /// The frame of a window: the toolbar, the tabs and their groups.
    static let mostElements = 200

    private static let known = MacLockedState<(isOpen: Bool, until: ContinuousClock.Instant)?>(nil)

    /// `browsers`: how the identifiers of the ones to look at begin.
    static func isOpen(inBrowsers browsers: [String]) -> Bool {
        let now = ContinuousClock.now
        if let known = known.read({ $0 }), now < known.until { return known.isOpen }
        guard AXIsProcessTrusted() else { return false }
        let deadline = now.advanced(by: limit)
        let isOpen = NSWorkspace.shared.runningApplications.contains { application in
            guard let id = application.bundleIdentifier?.lowercased(), application.activationPolicy == .regular,
                  browsers.contains(where: id.hasPrefix) else { return false }
            let element = AXUIElementCreateApplication(application.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.05)
            return isOpen(in: elements(element, kAXWindowsAttribute), title: { string($0, kAXTitleAttribute) },
                          isTab: { string($0, kAXSubroleAttribute) == "AXTabButton" }, isPage: { string($0, kAXRoleAttribute) == "AXWebArea" },
                          children: { elements($0, kAXChildrenAttribute) }, isPastDeadline: { ContinuousClock.now >= deadline })
        }
        known.withValue { $0 = (isOpen, ContinuousClock.now.advanced(by: lasts)) }
        return isOpen
    }

    /// The windows first, whose title is that of the tab in front, and then the tabs behind it.
    static func isOpen<Element>(in windows: [Element], title: (Element) -> String?, isTab: (Element) -> Bool, isPage: (Element) -> Bool,
                                children: (Element) -> [Element], isPastDeadline: () -> Bool) -> Bool {
        func isAMeeting(_ element: Element) -> Bool { title(element).map(MeetingPage.isTitled) == true }
        if windows.contains(where: { !isPastDeadline() && isAMeeting($0) }) { return true }
        var next = windows, index = 0
        while index < min(next.count, mostElements), !isPastDeadline() {
            defer { index += 1 }
            if index >= windows.count {
                if isTab(next[index]) {
                    if isAMeeting(next[index]) { return true }
                    continue
                }
                if isPage(next[index]) { continue }
            }
            next += children(next[index])
        }
        return false
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? { value(element, attribute) as? String }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        (value(element, attribute) as? [AnyObject] ?? []).compactMap { found in
            CFGetTypeID(found) == AXUIElementGetTypeID() ? unsafeDowncast(found, to: AXUIElement.self) : nil
        }
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }
}
