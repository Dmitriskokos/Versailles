import CLinux
import VersaillesCore
import VersaillesPlatform

extension SystemSettingKind {
    /// What a request can change here. Without a choice of light or dark in the desktop, that one goes to the model, as before. A screen with
    /// no backlight and a computer with no Wi-Fi are said when asked.
    static var onThisLinux: Set<SystemSettingKind> { versailles_dark_mode() < 0 ? [.volume, .brightness, .wifi] : Set(allCases) }
}

extension SystemControls {
    /// The settings of this computer. None of them asks for a password.
    static func linux(volume: ListeningVolume, session: SessionBus = .session, system: SessionBus = .system) -> SystemControls {
        var controls = volume.controls
        controls.setDarkMode = { on in
            await SystemControls.settle({ $0 == (on ? 1 : 0) }, read: {
                let dark = versailles_dark_mode()
                return dark < 0 ? nil : dark
            }, write: { versailles_set_dark_mode(on ? 1 : 0) != 0 })
        }
        controls.setBrightness = { change in
            let screen = Patience()
            let levels = screen.ask { try Backlight.read(session) }?.levels ?? []
            guard !screen.isSilent else { return .unanswered }
            return screen.told(await SystemControls.brightness(
                change, levels: levels, read: { screen.ask { try Backlight.read(session) }?.level },
                write: { level in
                    // With no screen read there is nothing to write on, and nothing was written.
                    guard let light = screen.ask({ try Backlight.read(session) }) else { return false }
                    return screen.write { try light.set(level, on: session) }
                }, pause: { await screen.pause() }))
        }
        controls.isWiFiOn = { try WiFi.isOn(system) }
        // In doubt the cable does not count, and the warning is said.
        controls.keepsInternetWithoutWiFi = { (try? WiFi.hasInternetByCable(system)) ?? false }
        controls.setWiFi = { on in
            let network = Patience()
            return network.told(await SystemControls.settle(
                { $0 == on }, read: { network.ask { try WiFi.isOn(system) } }, write: { network.write { try WiFi.set(on, on: system) } },
                pause: { await network.pause() }))
        }
        controls.showWiFiSettings = {
            struct Program: Encodable { var app = "gnome-wifi-panel.desktop" }
            return (try? await GnomeShell().call("Open", Program())) != nil
        }
        return controls
    }
}

/// The service behind one change: once it stops answering it has what is left of 3 s, and its silence is not told as
/// "there is none" nor as done.
private final class Patience {
    private let end = ContinuousClock.now.advanced(by: .seconds(3))
    private(set) var isSilent = false
    private var isWriteUnheard = false
    private var isOver: Bool { isSilent && ContinuousClock.now >= end }

    func ask<Value>(_ question: () throws -> Value?) -> Value? {
        guard !isOver else { return nil }
        do {
            let answer = try question()
            isSilent = false
            return answer
        } catch {
            isSilent = true
            return nil
        }
    }

    /// With no answer it may still have been done: only what is read back tells.
    func write(_ order: () throws -> Bool) -> Bool {
        do {
            return try order()
        } catch SessionBus.NoAnswer.silent {
            isWriteUnheard = true
            return true
        } catch {
            return false
        }
    }

    func pause() async {
        if !isOver { try? await Task.sleep(for: .milliseconds(100)) }
    }

    func told(_ result: SettingResult) -> SettingResult {
        // A write nobody answered that did not show is no "already so", however close the screen was.
        if result == .changed { return result }
        return isWriteUnheard || isSilent && result != .already ? .unanswered : result
    }
}

/// The light behind the screen, which GNOME 50 keeps in Mutter (`org.gnome.Mutter.DisplayConfig`). A desktop monitor has none there.
private struct Backlight {
    private static let name = "org.gnome.Mutter.DisplayConfig", path = "/org/gnome/Mutter/DisplayConfig"

    var serial: UInt32
    var connector: String
    var value, lowest, highest: Int

    var level: Float { Float(value - lowest) / Float(highest - lowest) }
    /// Empty for a screen with so many that any one asked for is close to one of them.
    var levels: [Float] { highest - lowest > 256 ? [] : (0...(highest - lowest)).map { Float($0) / Float(highest - lowest) } }

    /// The first screen that is on and says how bright it is.
    static func read(_ bus: SessionBus) throws -> Backlight? {
        let property = try bus.ask(name, path, "org.freedesktop.DBus.Properties", "Get", [.text(name), .text("Backlight")])?[0]
        guard let serial = property?[0]?.whole else { return nil }
        for screen in property?[1]?.list ?? [] where screen["active"]?.flag != false {
            guard let connector = screen["connector"]?.text, let value = screen["value"]?.whole,
                  let lowest = screen["min"]?.whole, let highest = screen["max"]?.whole, highest > lowest else { continue }
            return Backlight(serial: UInt32(clamping: serial), connector: connector, value: value, lowest: lowest, highest: highest)
        }
        return nil
    }

    func set(_ level: Float, on bus: SessionBus) throws -> Bool {
        let value = lowest + Int((max(0, min(1, level)) * Float(highest - lowest)).rounded())
        return try bus.ask(Self.name, Self.path, Self.name, "SetBacklight", [.unsigned(serial), .text(connector), .int(Int32(value))]) != nil
    }
}

/// The Wi-Fi radio, as NetworkManager keeps it: the switch of GNOME writes the same.
private enum WiFi {
    private static let name = "org.freedesktop.NetworkManager", path = "/org/freedesktop/NetworkManager"

    private static func value(_ property: String, of object: String, _ interface: String, on bus: SessionBus) throws -> BusValue? {
        try bus.ask(name, object, "org.freedesktop.DBus.Properties", "Get", [.text(interface), .text(property)])?[0]
    }

    private static func hasDevice(on bus: SessionBus, where matches: (_ property: (String) throws -> Int?) throws -> Bool) throws -> Bool {
        let devices = try bus.ask(name, path, name, "GetDevices", [])?[0]?.list ?? []
        return try devices.compactMap(\.text).contains { device in
            try matches { try value($0, of: device, name + ".Device", on: bus)?.whole }
        }
    }

    /// Nil on a computer with no Wi-Fi adapter.
    static func isOn(_ bus: SessionBus) throws -> Bool? {
        // 2: an adapter of Wi-Fi.
        guard try hasDevice(on: bus, where: { try $0("DeviceType") == 2 }),
              let on = try value("WirelessEnabled", of: path, name, on: bus)?.flag else { return nil }
        // A switch on the computer may keep it off whatever is written here.
        return try on && value("WirelessHardwareEnabled", of: path, name, on: bus)?.flag != false
    }

    /// A cable that is connected and, by a check NetworkManager did make, reaches the internet by itself.
    static func hasInternetByCable(_ bus: SessionBus) throws -> Bool {
        // With its check off NetworkManager says "the whole internet" of any cable with a route, and tries nothing.
        guard try value("ConnectivityCheckEnabled", of: path, name, on: bus)?.flag == true else { return false }
        // 1: a cable. 100: connected. 4: the whole internet.
        return try hasDevice(on: bus) { property in
            try property("DeviceType") == 1 && property("State") == 100
                && (property("Ip4Connectivity") == 4 || property("Ip6Connectivity") == 4)
        }
    }

    static func set(_ on: Bool, on bus: SessionBus) throws -> Bool {
        try bus.ask(name, path, "org.freedesktop.DBus.Properties", "Set", [.text(name), .text("WirelessEnabled"), .boxed(.flag(on))]) != nil
    }
}
