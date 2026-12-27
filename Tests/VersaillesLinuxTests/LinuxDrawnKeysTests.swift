import Testing
@testable import VersaillesLinux

@Suite struct LinuxDrawnKeysTests {
    private func row(_ names: String...) -> LinuxDrawnKeys {
        var row = LinuxDrawnKeys()
        row.show(names)
        return row
    }

    @Test func eachKeyMovesAndAKeyNotDrawnDoesNothing() {
        var keys = row("Ctrl", "Alt", "Espaço")
        keys.key("Ctrl", source: "left", down: true, at: 0)
        #expect(keys.down == 0b001)
        keys.key("Ctrl", source: "right", down: true, at: 1)
        keys.key("Ctrl", source: "left", down: false, at: 2)
        #expect(keys.down == 0b001)
        keys.key("Ctrl", source: "right", down: false, at: 3)
        #expect(keys.down == 0)
        keys.key("F1", source: "keyboard", down: true, at: 4)
        #expect(keys.down == 0)
    }

    @Test func aFastClickStaysUntilTheCommonPressDurationEnds() {
        var keys = row("F9")
        keys.pointer(0, down: true, at: 1)
        keys.pointer(0, down: false, at: 1.01)
        #expect(keys.down == 1)
        let next = keys.nextRelease
        #expect(next == 1.09)
        keys.advance(to: 1.09)
        #expect(keys.down == 0 && keys.nextRelease == nil)
    }

    @Test func theConsumedShortcutMovesEveryDrawnKeyAndReleaseLeavesLocalPressesAlone() {
        var keys = row("Ctrl", "Alt", "Space")
        keys.key("Ctrl", source: "left", down: true, at: 0)
        keys.shortcut(.pressed, at: 0)
        #expect(keys.down == 0b111)
        keys.shortcut(.released, at: 1)
        #expect(keys.down == 0b001)
        keys.key("Ctrl", source: "left", down: false, at: 2)
        #expect(keys.down == 0)
    }

    @Test func releasingTheConsumedShortcutDoesNotReleaseAnOrdinaryKeyHeldLocally() {
        var keys = row("Ctrl", "Alt", "Space")
        keys.shortcut(.pressed, at: 0)
        keys.key("Space", source: "keyboard", down: true, at: 0.01)
        keys.shortcut(.released, at: 1)
        #expect(keys.down == 0b100)
        keys.key("Space", source: "keyboard", down: false, at: 2)
        #expect(keys.down == 0)
    }

    @Test func changingThePageResetsEverySource() {
        var keys = row("Ctrl", "Alt")
        keys.key("Ctrl", source: "left", down: true, at: 0)
        keys.pointer(1, down: true, at: 0)
        keys.reset()
        #expect(keys.down == 0 && keys.nextRelease == nil)
        keys.show(["Shift"])
        #expect(keys.down == 0)
    }
}
