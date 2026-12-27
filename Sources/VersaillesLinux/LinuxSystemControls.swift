import CLinux
import VersaillesCore
import VersaillesPlatform

extension SystemSettingKind {
    /// What this desktop keeps a choice for. A request for the rest goes to the model, as before.
    static var onThisLinux: Set<SystemSettingKind> { versailles_dark_mode() < 0 ? [.volume] : [.volume, .darkMode] }
}

extension SystemControls {
    /// The settings of this computer. None of them asks for a password.
    static func linux(volume: ListeningVolume) -> SystemControls {
        var controls = volume.controls
        controls.setDarkMode = { on in
            await SystemControls.settle({ $0 == (on ? 1 : 0) }, read: {
                let dark = versailles_dark_mode()
                return dark < 0 ? nil : dark
            }, write: { versailles_set_dark_mode(on ? 1 : 0) != 0 })
        }
        return controls
    }
}
