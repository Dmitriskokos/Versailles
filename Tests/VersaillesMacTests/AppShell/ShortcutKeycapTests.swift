import AppKit
import SwiftUI
import Testing
import VersaillesCore
@testable import VersaillesMac

@MainActor struct ShortcutKeycapTests {
    @Test func roomForTheCalculatorBelowTheTwoLineFnNotice() {
        let row = ShortcutKeyRow(keys: ["Fn", "Control"], pressed: false, optionDown: false, reduced: true)
        let host = NSHostingView(rootView: row.frame(width: 816))
        // The scroll area has 408 pt. The card, button, spacing and insets take 267.
        #expect(host.fittingSize.height <= 141)
    }

    @Test func clickingThePictureKeepsTheResponderAndLeavesTheOtherKeyUp() throws {
        var time = 0.0
        let preview = ShortcutKeyPreview(now: { time })
        preview.show(["Fn", "Control"])
        let host = NSHostingView(rootView: ShortcutKeyRow(keys: ["Fn", "Control"], reduced: true, preview: preview))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 144), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let responder = window.firstResponder
        func send(_ type: NSEvent.EventType, x: CGFloat) throws {
            window.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 72),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)))
        }
        try send(.leftMouseDown, x: 99)
        #expect(preview.down == ["Fn"])
        time = 1
        try send(.leftMouseDragged, x: 201)
        #expect(preview.down.isEmpty)
        try send(.leftMouseUp, x: 201)
        try send(.leftMouseDown, x: 201)
        #expect(preview.down == ["⌃"])
        time = 2
        try send(.leftMouseUp, x: 201)
        #expect(preview.down.isEmpty)
        #expect(window.firstResponder === responder)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VERSAILLES_KEYCAP_FRAMES"] != nil))
    func pressAndRelease() throws {
        let folder = try #require(ProcessInfo.processInfo.environment["VERSAILLES_KEYCAP_FRAMES"])
        let times = [0, 12, 35, 90, 130, 180, 270, 390]
        for scheme in [ColorScheme.light, .dark] {
            let dark = scheme == .dark
            let strip = HStack(spacing: 0) {
                ForEach(times, id: \.self) { ms in
                    let t = Double(ms) / 1000
                    let duration = ShortcutKeyPresses.pressDuration
                    let amount = t <= duration ? ShortcutKeyFace.press.value(at: t / duration)
                        : 1 - ShortcutKeyFace.release.value(target: 1.0, time: t - duration)
                    VStack(spacing: 8) {
                        HStack(spacing: 14) {
                            ShortcutKeyFace(legend: "Fn", compact: false, reduced: false, progress: amount)
                            ShortcutKeyFace(legend: "⌃", compact: false, reduced: false, progress: 0)
                        }.frame(width: 222, height: 130)
                        Text("\(ms) ms").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 14)
            .background(Color(dobra: dark ? 0x262c3a : 0xf2f4f8))
            .environment(\.colorScheme, scheme)
            let host = NSHostingView(rootView: strip)
            let size = host.fittingSize
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.contentView = host
            defer { window.contentView = nil }
            let image = try SetupContrastTests.draw(host, size: size, scale: 1)
            let data = try #require(image.representation(using: .png, properties: [:]))
            try data.write(to: URL(filePath: folder).appending(path: dark ? "escuro.png" : "claro.png"))
        }
    }
}
