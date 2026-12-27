import Foundation

/// Whether moving the mouse, clicking or typing stops the request under way. Esc, the voice and the shortcut stop it either way.
/// Read at each event, so a change in the settings counts at once, in the middle of a request too.
public enum StopOnUserInput {
    public static let key = "stopsOnUserInput"

    /// On until the person turns it off, so whoever updates keeps what they had.
    public static func isOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    public static func set(_ isOn: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(isOn, forKey: key)
    }
}
