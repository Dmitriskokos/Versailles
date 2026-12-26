import AppKit
import ApplicationServices
import VersaillesCore

/// Puts a window in its place where no item of a menu does: macOS 14, an application with no Window menu, an item that is greyed.
///
/// The size goes before the place and again after it: a window near the edge of the screen does not grow past it until it is moved. A browser or an
/// Electron application whose tree is on (`AXEnhancedUserInterface`) slides there instead of jumping, and may stop halfway; turning that off would
/// take its page away from the reader (`WebEngineAccessibility`). So the window itself is read until it rests, and told again where it went wrong.
enum AXWindowMover {
    /// `limit`: how long the window has to get there. Nothing waits for it to pass once the window is there.
    static func move<Window: MovableWindow>(
        _ window: Window, to place: WindowPlace, in area: Rect, isPastDeadline: () -> Bool, pause: () -> Void
    ) -> Bool {
        let wanted = place.frame(in: area)
        window.resize(to: wanted.size)
        window.move(to: wanted.origin)
        window.resize(to: wanted.size)
        var last: Rect?, rested = 0, corrections = 0
        while let now = window.frame {
            // One of a fixed size leans on the same edges as it is.
            let home = place.frame(in: area, keeping: now.size)
            let isHome = abs(now.minX - home.minX) <= tolerance && abs(now.minY - home.minY) <= tolerance
            let hasTheSize = abs(now.size.width - wanted.size.width) <= tolerance && abs(now.size.height - wanted.size.height) <= tolerance
            if isHome, hasTheSize { return true }
            rested = now == last ? rested + 1 : 0
            if rested >= 2 {
                if isHome { return true }
                guard corrections < 3 else { return false }
                (corrections, rested) = (corrections + 1, 0)
                window.move(to: home.origin)
            }
            guard !isPastDeadline() else { return isHome }
            last = now
            pause()
        }
        return false
    }

    private static let tolerance = 2.0

    /// The part of the screen `window` is on that the menu bar and the Dock leave free, from the top left of the main screen, as Accessibility counts.
    /// `screens`: as AppKit gives them, from the bottom left, the main one first.
    static func area(for window: Rect, screens: [(frame: CGRect, visible: CGRect)]) -> Rect? {
        guard let top = screens.first?.frame.maxY else { return nil }
        func flipped(_ rect: CGRect) -> Rect { Rect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height) }
        func shared(_ frame: CGRect) -> Double { flipped(frame).intersection(window).map { $0.size.width * $0.size.height } ?? 0 }
        let most = screens.max { shared($0.frame) < shared($1.frame) }
        return most.flatMap { shared($0.frame) > 0 ? $0 : screens.first }.map { flipped($0.visible) }
    }
}

/// What moving a window needs of it.
protocol MovableWindow {
    /// From the top left of the main screen; nil when it no longer answers.
    var frame: Rect? { get }
    func move(to origin: Point)
    func resize(to size: Size)
}

struct AXMovableWindow: MovableWindow {
    let element: AXUIElement

    /// The window `pid` has in front. Nil for none, and for one that fills a screen of its own or is in the Dock.
    init?(inFrontOf pid: pid_t) {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Self.answerLimit)
        let found = [kAXFocusedWindowAttribute, kAXMainWindowAttribute].lazy.compactMap { name -> AXUIElement? in
            guard let value = Self.value(name as String, of: application), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return unsafeDowncast(value, to: AXUIElement.self)
        }.first
        guard let found else { return nil }
        AXUIElementSetMessagingTimeout(found, Self.answerLimit)
        guard !["AXFullScreen", kAXMinimizedAttribute as String].contains(where: { Self.value($0, of: found) as? Bool == true }) else { return nil }
        element = found
    }

    private static let answerLimit: Float = 0.25

    var frame: Rect? {
        var origin = CGPoint.zero, size = CGSize.zero
        guard let place = Self.value(kAXPositionAttribute as String, of: element), CFGetTypeID(place) == AXValueGetTypeID(),
              let extent = Self.value(kAXSizeAttribute as String, of: element), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(place, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(extent, to: AXValue.self), .cgSize, &size) else { return nil }
        return Rect(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }

    func move(to origin: Point) {
        var point = CGPoint(x: origin.x, y: origin.y)
        if let value = AXValueCreate(.cgPoint, &point) { AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) }
    }

    func resize(to size: Size) {
        var extent = CGSize(width: size.width, height: size.height)
        if let value = AXValueCreate(.cgSize, &extent) { AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) }
    }

    private static func value(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}

extension AXMenuCommand {
    /// A second at most, and as soon as the window is there.
    public func moveWindow(of app: AppRef, to place: WindowPlace) async -> Bool {
        guard app.pid > 0, AXIsProcessTrusted() else { return false }
        let screens = await MainActor.run { NSScreen.screens.map { (frame: $0.frame, visible: $0.visibleFrame) } }
        let pid = app.pid, started = ContinuousClock.now
        let isThere: Bool = await withCheckedContinuation { continuation in
            Self.queue.async {
                guard let window = AXMovableWindow(inFrontOf: pid), let area = window.frame.flatMap({ AXWindowMover.area(for: $0, screens: screens) }) else {
                    continuation.resume(returning: false)
                    return
                }
                let deadline = ContinuousClock.now.advanced(by: .seconds(1))
                continuation.resume(returning: AXWindowMover.move(window, to: place, in: area, isPastDeadline: { ContinuousClock.now >= deadline },
                                                                  pause: { usleep(10_000) }))
            }
        }
        let took = started.duration(to: ContinuousClock.now).components
        ShortcutTrace.log("window moved place=\(place.rawValue) there=\(isThere) took=\(took.seconds * 1000 + took.attoseconds / 1_000_000_000_000_000)ms")
        return isThere
    }
}
