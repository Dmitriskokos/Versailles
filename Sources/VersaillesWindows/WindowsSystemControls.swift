import CWinNative
import VersaillesPlatform

extension SystemControls {
    /// The settings of this computer. None of them asks for an administrator.
    static func windows(volume: ListeningVolume) -> SystemControls {
        var controls = volume.controls
        controls.setBrightness = { change in
            await SystemControls.brightness(change, read: {
                let level = versailles_win_brightness()
                return level >= 0 ? level : nil
            }, write: { versailles_win_set_brightness($0) != 0 })
        }
        controls.setDarkMode = { on in
            await SystemControls.settle({ $0 == (on ? 1 : 0) }, read: { versailles_win_dark_mode() },
                                        write: { versailles_win_set_dark_mode(on ? 1 : 0) != 0 })
        }
        return controls
    }
}
