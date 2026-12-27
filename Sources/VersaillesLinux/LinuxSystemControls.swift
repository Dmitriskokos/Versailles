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
            await SystemControls.brightness(change, levels: Backlight.read(session)?.levels ?? [], read: { Backlight.read(session)?.level },
                                            write: { Backlight.set($0, on: session) })
        }
        controls.isWiFiOn = { WiFi.isOn(system) }
        controls.setWiFi = { on in
            await SystemControls.settle({ $0 == on }, read: { WiFi.isOn(system) }, write: { WiFi.set(on, on: system) })
        }
        controls.showWiFiSettings = {
            struct Program: Encodable { var app = "gnome-wifi-panel.desktop" }
            return (try? await GnomeShell().call("Open", Program())) != nil
        }
        return controls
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
    static func read(_ bus: SessionBus) -> Backlight? {
        let property = bus.callNow(name, path, "org.freedesktop.DBus.Properties", "Get", [.text(name), .text("Backlight")])?[0]
        guard let serial = property?[0]?.whole else { return nil }
        for screen in property?[1]?.list ?? [] where screen["active"]?.flag != false {
            guard let connector = screen["connector"]?.text, let value = screen["value"]?.whole,
                  let lowest = screen["min"]?.whole, let highest = screen["max"]?.whole, highest > lowest else { continue }
            return Backlight(serial: UInt32(clamping: serial), connector: connector, value: value, lowest: lowest, highest: highest)
        }
        return nil
    }

    static func set(_ level: Float, on bus: SessionBus) -> Bool {
        guard let screen = read(bus) else { return false }
        let value = screen.lowest + Int((max(0, min(1, level)) * Float(screen.highest - screen.lowest)).rounded())
        return bus.callNow(name, path, name, "SetBacklight", [.unsigned(screen.serial), .text(screen.connector), .int(Int32(value))]) != nil
    }
}

/// The Wi-Fi radio, as NetworkManager keeps it: the switch of GNOME writes the same.
private enum WiFi {
    private static let name = "org.freedesktop.NetworkManager", path = "/org/freedesktop/NetworkManager"

    private static func value(_ property: String, of object: String, _ interface: String, on bus: SessionBus) -> BusValue? {
        bus.callNow(name, object, "org.freedesktop.DBus.Properties", "Get", [.text(interface), .text(property)])?[0]
    }

    /// Nil on a computer with no Wi-Fi adapter.
    static func isOn(_ bus: SessionBus) -> Bool? {
        // 2: an adapter of Wi-Fi.
        guard let devices = bus.callNow(name, path, name, "GetDevices", [])?[0]?.list,
              devices.contains(where: { $0.text.flatMap { value("DeviceType", of: $0, name + ".Device", on: bus) }?.whole == 2 }),
              let on = value("WirelessEnabled", of: path, name, on: bus)?.flag else { return nil }
        // A switch on the computer may keep it off whatever is written here.
        return on && value("WirelessHardwareEnabled", of: path, name, on: bus)?.flag != false
    }

    static func set(_ on: Bool, on bus: SessionBus) -> Bool {
        bus.callNow(name, path, "org.freedesktop.DBus.Properties", "Set", [.text(name), .text("WirelessEnabled"), .boxed(.flag(on))]) != nil
    }
}
