import AppKit
import SwiftUI
@testable import VersaillesMac

/// The overlays a test made, and their windows. Other suites show pills at the same time, a refusal that stays 3 s
/// among them: looking at any pill on screen, a test reads or times somebody else's.
@MainActor
final class OwnOverlay {
    private var made: [OverlayPanel] = []

    func callAsFunction(_ make: () -> NotchOverlay) -> NotchOverlay {
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        let overlay = make()
        made += NSApp.windows.compactMap { $0 as? OverlayPanel }.filter { !before.contains(ObjectIdentifier($0)) }
        return overlay
    }

    /// Lets the windows go with their overlay.
    func forget() { made = [] }

    var panels: [OverlayPanel] { made.filter(\.isVisible) }
    var pill: DobraPill? { panels.compactMap { ($0.contentView as? NSHostingView<DobraPill>)?.rootView }.first }
    var interactive: OverlayPanel? { panels.first { !$0.ignoresMouseEvents } }
}
