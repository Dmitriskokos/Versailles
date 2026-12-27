import CLinux
import Foundation
import Glibc
import Synchronization
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesLinux

/// Wi-Fi and brightness against a NetworkManager and a Mutter of make-believe: nothing of the computer is touched. Light and dark are in
/// `DarkModeOnASettingsFileTests`.
@Suite struct LinuxSystemControlsTests {
    final class Network: Sendable {
        struct State {
            var on = true, hardware = true, refuses = false, hasWiFi = true, written: [Bool] = []
            /// Calls left unanswered from here on, the first calls left unanswered, and whether a write ends all answers,
            /// its own among them or not.
            var isMute = false, mutedCalls = 0, mutesAfterAWrite = false, answersTheWrite = false
            /// The cable: NetworkManager's state of the device (100: connected) and what it reaches (4: the whole internet).
            var cableState = 20, cableReaches = 1
        }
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
            let device = """
                <node><interface name="org.freedesktop.NetworkManager.Device">
                  <property name="DeviceType" type="u" access="read"/><property name="State" type="u" access="read"/>
                  <property name="Ip4Connectivity" type="u" access="read"/><property name="Ip6Connectivity" type="u" access="read"/>
                </interface></node>
                """
            return FakeService([(manager, node), (manager + "/Devices/1", device), (manager + "/Devices/2", device)]) { [self] path, method, arguments in
                state.withLock { state in
                    if state.mutedCalls > 0 { state.mutedCalls -= 1; return FakeService.silence }
                    if state.isMute { return FakeService.silence }
                    return switch (method, arguments[1]?.text) {
                    case ("GetDevices", _): "([objectpath '\(manager)/Devices/1', '\(manager)/Devices/2'],)"
                    // 1: a cable. 2: Wi-Fi.
                    case ("Get", "DeviceType"): "(<uint32 \(path.hasSuffix("2") && state.hasWiFi ? 2 : 1)>,)"
                    case ("Get", "State"): "(<uint32 \(path.hasSuffix("1") ? state.cableState : 100)>,)"
                    case ("Get", "Ip4Connectivity"): "(<uint32 \(path.hasSuffix("1") ? state.cableReaches : 4)>,)"
                    case ("Get", "Ip6Connectivity"): "(<uint32 1>,)"
                    case ("Get", "WirelessEnabled"): "(<\(state.on)>,)"
                    case ("Get", "WirelessHardwareEnabled"): "(<\(state.hardware)>,)"
                    case ("Set", "WirelessEnabled") where !state.refuses:
                        {
                            state.written.append(arguments[2]?.flag == true)
                            guard !state.mutesAfterAWrite else { state.isMute = true; return state.answersTheWrite ? "()" : FakeService.silence }
                            state.on = arguments[2]?.flag == true
                            return "()"
                        }()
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

    @Test func turnsWiFiOffAndOnAndSaysWhenItAlreadyIs() async throws {
        let network = Network(), service = network.service(), wifi = controls(service)
        #expect(try await wifi.isWiFiOn() == true)
        #expect(await wifi.setWiFi(false) == .changed)
        #expect(await wifi.setWiFi(false) == .already)
        #expect(await wifi.setWiFi(true) == .changed)
        #expect(network.written == [false, true])
    }

    @Test func aComputerWithNoAdapterIsNotWrittenTo() async throws {
        let network = Network()
        network.change { $0.hasWiFi = false }
        let service = network.service(), wifi = controls(service)
        #expect(try await wifi.isWiFiOn() == nil)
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

    @Test func aNetworkThatDoesNotAnswerIsNotSaidToBeNoWiFi() async {
        let network = Network()
        network.change { $0.isMute = true }
        let service = network.service(), wifi = controls(service)
        await #expect(throws: (any Error).self) { try await wifi.isWiFiOn() }
        #expect(await wifi.setWiFi(false) == .unanswered)
        #expect(network.written.isEmpty)
    }

    /// NetworkManager that hangs once written to: it used to be asked thirty times, a second each.
    @Test(arguments: [true, false])
    func aNetworkThatHangsAfterTheWriteIsNotWaitedFor(_ answersTheWrite: Bool) async {
        let network = Network()
        network.change { ($0.mutesAfterAWrite, $0.answersTheWrite) = (true, answersTheWrite) }
        let service = network.service()
        #expect(await controls(service).setWiFi(false) == .unanswered)
        let asked = service.everythingAsked, after = asked.drop { $0 != "Set" }.dropFirst()
        #expect((1...3).contains(after.count), "\(asked)")
    }

    @Test(arguments: [(100, 4, true), (100, 1, false), (100, 3, false), (30, 4, false), (20, 1, false)])
    func onlyACableThatReachesTheInternetKeepsIt(_ cableState: Int, _ reaches: Int, _ keeps: Bool) async throws {
        let network = Network()
        network.change { ($0.cableState, $0.cableReaches) = (cableState, reaches) }
        let service = network.service()
        #expect(try await controls(service).keepsInternetWithoutWiFi() == keeps)
    }

    @Test func aScreenThatDoesNotAnswerIsNotSaidToHaveNoBrightness() async {
        let service = Screen().service(FakeService.silence)
        #expect(await controls(service).setBrightness(.percent(50)) == .unanswered)
        #expect(await controls(service).setBrightness(.up) == .unanswered)
    }

    /// No sound server answers at this address: a socket that takes the call and says nothing.
    @Test func aSoundServerThatDoesNotAnswerIsNotSaidToHaveNoVolume() async {
        await #expect(processExitsWith: .success) {
            let path = NSTemporaryDirectory() + "versailles-mute-\(getpid())"
            let listener = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8.prefix($0.count - 1)) }
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            #expect(bound == 0 && listen(listener, 8) == 0)
            defer { unlink(path) }
            setenv("PULSE_SERVER", "unix:" + path, 1)
            #expect(await ListeningVolume().controls.setVolume(30) == .unanswered)
        }
    }

    final class Screen: Sendable {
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
                if screens == FakeService.silence { return FakeService.silence }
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
