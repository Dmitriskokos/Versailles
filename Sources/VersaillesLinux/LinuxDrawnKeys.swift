import VersaillesCore
import VersaillesRuntime

/// Visual-only state for the keycaps in the Linux settings window.
struct LinuxDrawnKeys {
    private(set) var names: [String] = []
    private var presses = ShortcutKeyPresses(keys: [])
    private var consumed = ShortcutKeyPresses(keys: [])

    mutating func show(_ names: [String]) {
        self.names = names
        presses = ShortcutKeyPresses(keys: Set(names))
        consumed = ShortcutKeyPresses(keys: Set(names))
    }

    mutating func key(_ name: String, source: String, down: Bool, at now: Double) {
        let source: ShortcutKeyPresses.Source? = switch source {
        case "keyboard": .keyboard
        case "left": .left
        case "right": .right
        case "pointer": .pointer
        default: nil
        }
        guard let source else { return }
        presses.set(name, source: source, down: down, at: now)
    }

    mutating func pointer(_ index: Int, down: Bool, at now: Double) {
        guard names.indices.contains(index) else { return }
        presses.set(names[index], source: .pointer, down: down, at: now)
    }

    /// GNOME consumes the registered chord before GTK receives it. It is independent of ordinary keys heard by GTK.
    mutating func shortcut(_ phase: ShortcutPhase, at now: Double) {
        let down = phase == .pressed
        for name in names { consumed.set(name, source: .keyboard, down: down, at: now) }
    }

    mutating func advance(to now: Double) {
        presses.advance(to: now)
        consumed.advance(to: now)
    }

    mutating func reset() {
        presses.reset()
        consumed.reset()
    }

    var down: UInt32 {
        let local = presses.down, global = consumed.down
        return names.indices.reduce(0) { result, index in
            local.contains(names[index]) || global.contains(names[index]) ? result | (1 << UInt32(index)) : result
        }
    }

    var nextRelease: Double? {
        [presses.nextRelease, consumed.nextRelease].compactMap { $0 }.min()
    }
}
