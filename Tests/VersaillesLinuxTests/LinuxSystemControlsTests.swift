import Synchronization
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesLinux

/// Wi-Fi and brightness against a NetworkManager and a Mutter of make-believe: nothing of the computer is touched. Light and dark are in
/// `DarkModeOnASettingsFileTests`.
@Suite struct LinuxSystemControlsTests {
    private final class Network: Sendable {
        struct State { var on = true, hardware = true, refuses = false, hasWiFi = true, written: [Bool] = [] }
        let state = Mutex(State())

        func service() -> FakeService {
            let manager = "/org/freedesktop/NetworkManager"
            let node = """
                <node><interface name="org.freedesktop.NetworkManager">
                  <method name="GetDevices"><arg type="ao" direction="out"/></method>
                  <property name="WirelessEnabled" type="b" access="readwrite"/>
                  <property name="WirelessHardwareEnabled" type="b" access="read"/>
                </interface></node>
                """
            let device = #"<node><interface name="org.freedesktop.NetworkManager.Device"><property name="DeviceType" type="u" access="read"/></interface></node>"#
            return FakeService([(manager, node), (manager + "/Devices/1", device), (manager + "/Devices/2", device)]) { [self] path, method, arguments in
                state.withLock { state in
                    switch (method, arguments[1]?.text) {
                    case ("GetDevices", _): "([objectpath '\(manager)/Devices/1', '\(manager)/Devices/2'],)"
                    // 1: a cable. 2: Wi-Fi.
                    case ("Get", "DeviceType"): "(<uint32 \(path.hasSuffix("2") && state.hasWiFi ? 2 : 1)>,)"
                    case ("Get", "WirelessEnabled"): "(<\(state.on)>,)"
                    case ("Get", "WirelessHardwareEnabled"): "(<\(state.hardware)>,)"
                    case ("Set", "WirelessEnabled") where !state.refuses:
                        { state.on = arguments[2]?.flag == true; state.written.append(state.on); return "()" }()
                    default: nil
                    }
                }
            }
        }

        var written: [Bool] { state.withLock { $0.written } }
        func change(_ work: @Sendable (inout State) -> Void) { state.withLock { work(&$0) } }
    }

    private func controls(_ network: FakeService) -> SystemControls {
        .linux(volume: ListeningVolume(), session: network.bus, system: network.bus)
    }

    @Test func turnsWiFiOffAndOnAndSaysWhenItAlreadyIs() async {
        let network = Network(), service = network.service(), wifi = controls(service)
        #expect(await wifi.isWiFiOn() == true)
        #expect(await wifi.setWiFi(false) == .changed)
        #expect(await wifi.setWiFi(false) == .already)
        #expect(await wifi.setWiFi(true) == .changed)
        #expect(network.written == [false, true])
    }

    @Test func aComputerWithNoAdapterIsNotWrittenTo() async {
        let network = Network()
        network.change { $0.hasWiFi = false }
        let service = network.service(), wifi = controls(service)
        #expect(await wifi.isWiFiOn() == nil)
        #expect(await wifi.setWiFi(false) == .unavailable)
        #expect(network.written.isEmpty)
    }

    @Test func aRefusalIsNotTakenForDone() async {
        let network = Network()
        network.change { $0.refuses = true }
        let service = network.service()
        #expect(await controls(service).setWiFi(false) == .failed)
    }

    @Test func aSwitchOnTheComputerKeepsItOff() async {
        let network = Network()
        network.change { ($0.on, $0.hardware) = (false, false) }
        let service = network.service()
        #expect(await controls(service).setWiFi(true) == .failed)
    }

    private final class Screen: Sendable {
        let value = Mutex(4)

        func service(_ screens: String? = nil) -> FakeService {
            let node = """
                <node><interface name="org.gnome.Mutter.DisplayConfig">
                  <method name="SetBacklight"><arg type="u" direction="in"/><arg type="s" direction="in"/><arg type="i" direction="in"/></method>
                  <property name="Backlight" type="(uaa{sv})" access="read"/>
                </interface></node>
                """
            return FakeService([("/org/gnome/Mutter/DisplayConfig", node)]) { [self] _, method, arguments in
                if method == "SetBacklight" {
                    guard arguments[0]?.whole == 7, arguments[1]?.text == "eDP-1", let wanted = arguments[2]?.whole else { return nil }
                    value.withLock { $0 = wanted }
                    return "()"
                }
                let laptop = "{'connector': <'eDP-1'>, 'active': <true>, 'min': <0>, 'max': <10>, 'value': <\(value.withLock { $0 })>}"
                return "(<(uint32 7, \(screens ?? "[\(laptop)]"))>,)"
            }
        }
    }

    @Test func setsTheBrightnessSaidAndGoesOneStep() async {
        let screen = Screen(), service = screen.service(), light = controls(service)
        #expect(await light.setBrightness(.percent(80)) == .changed)
        #expect(screen.value.withLock { $0 } == 8)
        #expect(await light.setBrightness(.percent(80)) == .already)
        #expect(await light.setBrightness(.up) == .changed)
        #expect(screen.value.withLock { $0 } == 9)
        #expect(await light.setBrightness(.down) == .changed)
        #expect(screen.value.withLock { $0 } == 8)
    }

    /// A desktop monitor: Mutter names it and tells nothing of its light.
    @Test(arguments: ["@aa{sv} []", "[{'connector': <'HDMI-1'>, 'active': <true>}]"])
    func aScreenWithNoBacklightSaysSo(_ screens: String) async {
        let service = Screen().service(screens)
        #expect(await controls(service).setBrightness(.percent(50)) == .unavailable)
        #expect(service.everythingAsked.contains("SetBacklight") == false)
    }
}
