import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// The words of a setting that this computer cannot change, by the same session that changes one it can.
@Suite struct LinuxSystemControlsSessionTests {
    private func assembly(_ overlay: any Overlay, _ bench: Bench, controls: SystemControls) -> WindowsSessionAssembly {
        let assembly = WindowsSessionAssembly(overlay: overlay, secrets: bench.secrets, transport: MockHTTPTransport(), configurationStore: bench.store)
        assembly.voiceModels = bench.voice
        assembly.test = .init(observer: EditorInFront(), controls: controls)
        return assembly
    }

    @Test func aScreenWithNoBrightnessControlSaysSo() async throws {
        let bench = try Bench(), overlay = FakeOverlay()
        defer { bench.end() }
        var controls = SystemControls()
        controls.setBrightness = { _ in .unavailable }
        let assembly = assembly(overlay, bench, controls: controls)
        await assembly.setSilentMode(true)
        await assembly.start()
        await assembly.submitText("aumenta o brilho")
        await assembly.stop()
        let message = appText("Essa tela não tem controle de brilho.", "This screen has no brightness control.")
        #expect(overlay.recordedStates().contains {
            $0.state == .error && $0.detail == message
        })
    }

    @Test func aComputerWithNoWiFiSaysSo() async throws {
        let bench = try Bench(), overlay = FakeOverlay()
        defer { bench.end() }
        var controls = SystemControls()
        controls.isWiFiOn = { nil }
        controls.setWiFi = { _ in .unavailable }
        let assembly = assembly(overlay, bench, controls: controls)
        await assembly.setSilentMode(true)
        await assembly.start()
        await assembly.submitText("desliga o Wi-Fi")
        await assembly.stop()
        let message = appText("Este computador não tem Wi-Fi.", "This computer has no Wi-Fi.")
        #expect(overlay.recordedStates().contains {
            $0.state == .error && $0.detail == message
        })
    }

    @Test func theWiFiWarningIsShownBeforeTheRadioIsWritten() async throws {
        let bench = try Bench(), events = LockedEvents(), overlay = RecordingOverlay(events)
        defer { bench.end() }
        var controls = SystemControls()
        controls.isWiFiOn = { true }
        controls.hearsWithoutNetwork = { true }
        controls.setWiFi = { on in
            await events.append("write \(on)")
            return .changed
        }
        let assembly = assembly(overlay, bench, controls: controls)
        assembly.test.recognizer = FakeSpeechToText(script: [])
        await assembly.setSilentMode(true)
        await assembly.start()
        await assembly.submitText("desliga o Wi-Fi")
        await assembly.stop()
        let warning = appText("Vou desligar o Wi-Fi. Sem internet, faço só os pedidos que não usam a IA.",
                              "I'm turning Wi-Fi off. Without internet, I can only do requests that don't use AI.")
        let relevant = events.values.filter { $0 == "show \(warning)" || $0.hasPrefix("write ") }
        #expect(relevant == ["show \(warning)", "write false"])
    }
}

private final class LockedEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    var values: [String] { lock.withLock { recorded } }
    func append(_ event: String) async { lock.withLock { recorded.append(event) } }
}

private final class RecordingOverlay: Overlay, @unchecked Sendable {
    private let events: LockedEvents
    init(_ events: LockedEvents) { self.events = events }
    func show(state: AgentState, detail: String?) async {
        if let detail { await events.append("show \(detail)") }
    }
    func highlight(_ rect: Rect, style: HighlightStyle) async {}
    func showPointerIntent(at point: Point) async {}
    func requestConfirmation(_ request: ConfirmationRequest) async -> Bool { false }
    func hide() async {}
}
