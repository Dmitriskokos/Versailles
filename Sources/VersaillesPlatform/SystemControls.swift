import VersaillesCore

/// The result after reading the system back, including controls a device lacks.
public enum SettingResult: Sendable, Equatable {
    case changed, already, unavailable, failed
}

/// The settings of this computer a request can change. One with no adapter is `unavailable`.
public struct SystemControls: Sendable {
    public var setVolume: @Sendable (Int) async -> SettingResult
    public var setBrightness: @Sendable (BrightnessChange) async -> SettingResult
    public var setDarkMode: @Sendable (Bool) async -> SettingResult

    public init(setVolume: @escaping @Sendable (Int) async -> SettingResult = { _ in .unavailable },
                setBrightness: @escaping @Sendable (BrightnessChange) async -> SettingResult = { _ in .unavailable },
                setDarkMode: @escaping @Sendable (Bool) async -> SettingResult = { _ in .unavailable }) {
        (self.setVolume, self.setBrightness, self.setDarkMode) = (setVolume, setBrightness, setDarkMode)
    }

    /// Writes only what differs, and counts as done only what is read back. A system may take a while to show a change.
    public static func settle<Value>(_ isWanted: (Value) -> Bool, read: () -> Value?, write: () -> Bool,
                                     pause: () async -> Void = { try? await Task.sleep(for: .milliseconds(100)) }) async -> SettingResult {
        guard let before = read() else { return .unavailable }
        if isWanted(before) { return .already }
        guard !Task.isCancelled, write() else { return .failed }
        for attempt in 0..<30 {
            if attempt > 0 { await pause() }
            guard !Task.isCancelled else { break }
            if let now = read(), isWanted(now) { return .changed }
        }
        return .failed
    }

    /// Light or dark. One that changes by itself is not yet the one asked for, even when it looks like it.
    public static func appearance(_ dark: Bool, read: () -> (isDark: Bool, isAutomatic: Bool)?, write: (Bool) -> Void,
                                  pause: () async -> Void = { try? await Task.sleep(for: .milliseconds(100)) }) async -> SettingResult {
        await settle({ $0 == (dark, false) }, read: read, write: {
            write(dark)
            return true
        }, pause: pause)
    }

    /// Brightness from 0 to 1. One step is one press of the key of a Mac, a sixteenth.
    public static func brightness(_ change: BrightnessChange, read: () -> Float?, write: (Float) -> Bool,
                                  pause: () async -> Void = { try? await Task.sleep(for: .milliseconds(100)) }) async -> SettingResult {
        guard let before = read() else { return .unavailable }
        let wanted: Float = switch change {
        case .up: min(1, before + 1 / 16)
        case .down: max(0, before - 1 / 16)
        case let .percent(value): Float(value) / 100
        }
        // A screen keeps its own steps: within one percent of what was asked is what was asked.
        return await settle({ abs($0 - wanted) <= 0.01 }, read: read, write: { write(wanted) }, pause: pause)
    }
}
