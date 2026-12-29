import VersaillesCore

/// Tracks whether every completed action of a turn happened in one application without opening or creating
/// anything inside it, so "fecha ele" said next only quits the program when the person meant the program.
struct TurnProgram: Sendable {
    private var app: AppRef?
    private var mixed = false
    private var closed = false
    private var openedSomethingInside = false

    private static let openingRoles: Set<ElementRole> = [.link, .row, .cell, .tab, .menuItem, .menu]
    private static let openingRawRoles: Set<String> = ["AXLink", "AXRow", "AXCell", "AXTab", "AXMenuItem", "AXMenu", "AXDockItem"]
    private static let finderFolderKeys: Set<String> = ["a", "c", "d", "f", "g", "h", "i", "k", "l", "o", "r", "s", "u"]

    mutating func record(
        _ action: Action,
        resultApp: AppRef?,
        front: AppRef?,
        element: ScreenElement? = nil,
        system: HostSystem = .current
    ) {
        switch action {
        case .wait:
            return
        case .openURL:
            openedSomethingInside = true
            return
        case let .openApplication(name):
            if name.lowercased().hasPrefix("shell:") || FastPathConfig.windowsSystemFolders.values.contains(name) {
                openedSomethingInside = true
                return
            }
            guard let opened = resultApp else { mixed = true; return }
            note(opened)
            return
        case let .activate(activated):
            note(activated)
            return
        case let .press(combo):
            if combo.isQuitCommand {
                closed = true
                return
            }
            var context = TargetContext(app: front, element: element)
            context.system = system
            let meaning = combo.meaning(at: context)
            if meaning.modifiers.contains(.command) && ["t", "n", "o"].contains(meaning.key)
                || KnownApplications.isFileManager(front?.bundleID) && Self.opensFolderOrItem(meaning) {
                openedSomethingInside = true
                return
            }
        case .click, .performElementAction:
            guard let element,
                  !Self.openingRoles.contains(element.role),
                  !Self.openingRawRoles.contains(element.rawRole) else {
                openedSomethingInside = true
                return
            }
        case .moveMouse, .drag, .scroll, .typeText, .setValue:
            break
        }
        guard let target = resultApp ?? front else { mixed = true; return }
        note(target)
    }

    private static func opensFolderOrItem(_ combo: KeyCombo) -> Bool {
        if combo.modifiers == [.command] && combo.key == "down" { return true }
        if combo.modifiers == [.command, .option] && combo.key == "l" { return true }
        return combo.modifiers == [.command, .shift] && finderFolderKeys.contains(combo.key)
    }

    mutating func recordPlacement(in front: AppRef?) {
        guard let front else { mixed = true; return }
        note(front)
    }

    var single: AppRef? { mixed || closed || openedSomethingInside ? nil : app }

    private mutating func note(_ candidate: AppRef) {
        if let app {
            if !SessionCoordinator.sameApplication(app, candidate) { mixed = true }
        } else {
            app = candidate
        }
    }
}
