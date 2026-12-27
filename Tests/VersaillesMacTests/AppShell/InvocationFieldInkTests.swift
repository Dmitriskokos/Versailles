import AppKit
import Testing
import VersaillesRuntime
@testable import VersaillesMac

/// Ink-level proof: render the real panel's field into a bitmap at 1x and 2x.
/// (1) The first visible column of the field must carry no ink at all — the first
/// glyph starts after the line-fragment padding, never touching the cut.
/// (2) The placeholder ("Digite aqui…") and typed text share the same baseline
/// (within half a point), so the line does not jump when typing starts.
@Suite(.enabled(if: TestEnvironment.realDesktop, TestEnvironment.realDesktopOnly), .serialized) @MainActor
struct InvocationFieldInkTests {
    private func textView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let text = view as? NSTextView, text.isEditable { return text }
        for sub in view.subviews { if let f = textView(in: sub) { return f } }
        return nil
    }

    private func catalog() -> InstalledAppsCatalog {
        InstalledAppsCatalog(initialApps: [
            InstalledApp(displayName: "Calculadora", bundleID: "com.apple.calculator", path: "/System/Applications/Calculator.app"),
            InstalledApp(displayName: "Safari", bundleID: "com.apple.Safari", path: "/Applications/Safari.app"),
        ])
    }

    /// Renders the document view at `scale`x (the scroll/clip views do not
    /// draw their document outside a real display cycle). Returns luminance
    /// rows in document coordinates, top row first; callers add the visible
    /// offset (document frame origin minus clip bounds origin) to locate ink
    /// relative to the field's visible left edge.
    private func render(_ scroll: NSScrollView, scale: CGFloat) throws -> (rows: [[CGFloat]], pointsPerPixel: CGFloat) {
        let view = scroll.documentView ?? scroll
        let size = NSSize(width: ceil(view.bounds.width * scale), height: ceil(view.bounds.height * scale))
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bitmapFormat: [], bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = NSSize(width: view.bounds.width, height: view.bounds.height)
        let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.setFillColor(NSColor.white.cgColor)
        ctx.cgContext.fill(CGRect(origin: .zero, size: view.bounds.size))
        view.draw(NSRect(origin: .zero, size: view.bounds.size))
        NSGraphicsContext.restoreGraphicsState()

        var rows: [[CGFloat]] = []
        let h = rep.pixelsHigh
        let w = rep.pixelsWide
        for y in 0..<h {
            var row: [CGFloat] = []
            row.reserveCapacity(w)
            for x in 0..<w {
                let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceGray)
                row.append(c?.whiteComponent ?? 1)
            }
            rows.append(row) // bitmap row 0 is the top row already
        }
        return (rows, 1 / scale)
    }

    private func inkColumns(_ rows: [[CGFloat]], topLines: Int) -> [Int] {
        // columns that have any ink (dark pixel) in the first `topLines` rows from the top of the text
        var cols: [Int] = []
        guard let first = rows.first else { return cols }
        for x in 0..<first.count {
            var has = false
            for y in 0..<min(topLines, rows.count) where rows[y][x] < 0.85 { has = true; break }
            if has { cols.append(x) }
        }
        return cols
    }

    private func inkBottomRow(_ rows: [[CGFloat]]) -> Int {
        // lowest row (from top) with ink — the descenderless baseline neighbourhood; compare empty vs typed
        for y in stride(from: rows.count - 1, through: 0, by: -1) {
            if rows[y].contains(where: { $0 < 0.85 }) { return y }
        }
        return -1
    }

    /// Ink x in document coordinates lands this many points right of the
    /// visible left edge: document frame origin in the clip, minus the clip's
    /// own bounds origin. Negative means the glyph is cropped by the cut.
    private func visibleOffsetX(_ text: NSTextView) -> CGFloat {
        guard let scroll = text.enclosingScrollView else { return 0 }
        return text.frame.origin.x - scroll.contentView.bounds.origin.x
    }

    @Test(arguments: [1.0, 2.0])
    func firstColumnHasNoInkAndBaselinesMatch(scale: CGFloat) async throws {
        let model = InvocationPanelModel(installedApplications: catalog())
        let window = InvocationPanelWindow(model: model)
        _ = NSApplication.shared
        NSApp.appearance = NSAppearance(named: .aqua)
        model.update(phase: .typing, mode: .unified, announcement: nil, audioLevel: 0)
        model.offerTalk(hint: TalkHint.line(shortcut: ShortcutRules.written("Option+Space")), talk: {})
        window.show(focus: true, onKey: {}, onCancel: {})
        try? await Task.sleep(for: .milliseconds(900))
        let text = try #require(textView(in: window.panelForTesting.contentView))
        window.panelForTesting.appearance = NSAppearance(named: .aqua)
        text.textColor = .black
        // The placeholder is gray by design; make its ink readable on white for the bitmap comparison.
        text.typingAttributes = [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.black]
        let scroll = try #require(text.enclosingScrollView)
        let ppp = 1 / scale // points per pixel

        // Empty: placeholder ink must not touch the first visible column.
        let (emptyRows, _) = try render(scroll, scale: scale)
        let eCols = inkColumns(emptyRows, topLines: emptyRows.count)
        let offset = visibleOffsetX(text)
        #expect(!eCols.isEmpty, "[\(scale)x] empty: placeholder drew no ink in the bitmap")
        if let first = eCols.first {
            let visiblePt = CGFloat(first) * ppp + offset
            #expect(visiblePt >= 1.0, "[\(scale)x] empty: ink starts at visible \(visiblePt)pt (doc column \(first), offset \(offset)) — touches the cut")
        }
        let emptyBottom = inkBottomRow(emptyRows)
        let minLum = emptyRows.flatMap { $0 }.min() ?? -1
        print("INKEMPTY scale=\(scale) minLum=\(minLum) rows=\(emptyRows.count) cols=\(emptyRows.first?.count ?? 0) emptyFirst=\(eCols.first ?? -1)")

        // Typed: each leading letter must keep a clear first column.
        for word in ["Abre", "Vem", "Joga", "Toca", "Digite", "Wisc"] {
            // reset
            text.setSelectedRange(NSRange(location: 0, length: text.string.count))
            text.insertText("", replacementRange: text.selectedRange())
            text.insertText(word, replacementRange: text.selectedRange())
            try? await Task.sleep(for: .milliseconds(250))
            let (rows, _) = try render(scroll, scale: scale)
            let cols = inkColumns(rows, topLines: rows.count)
            #expect(!cols.isEmpty, "[\(scale)x] '\(word)…': typed text drew no ink in the bitmap")
            if let f = cols.first {
                let visiblePt = CGFloat(f) * ppp + visibleOffsetX(text)
                #expect(visiblePt >= 1.0, "[\(scale)x] '\(word)…': ink starts at visible \(visiblePt)pt (doc column \(f)) — touches the cut")
            }
            // Baseline: the placeholder's ink band and the typed band share the
            // layout baseline. Only a word with a descender ("Digite", the 'g')
            // reaches the placeholder's bottom row; descender-free words sit
            // higher by the descender depth, so compare against that reference.
            let bottom = inkBottomRow(rows)
            if word == "Digite" {
                #expect(abs(CGFloat(bottom - emptyBottom) * ppp) <= 0.5,
                        "[\(scale)x] typed baseline: bottom ink row \(bottom) vs placeholder \(emptyBottom) — line jumps")
            }
            print("INK [\(scale)x] \(word) firstColPt=\(cols.first.map { CGFloat($0) * ppp } ?? -1) bottom=\(bottom) emptyFirst=\(eCols.first.map { CGFloat($0) * ppp } ?? -1) emptyBottom=\(emptyBottom)")
        }
        window.hide()
    }
}
