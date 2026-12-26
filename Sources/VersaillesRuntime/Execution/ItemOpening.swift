import Foundation
import VersaillesCore

/// "Abre a nota Compras", "open the Contract document": the only thing called so in the lists of the window in front, opened as a person does. With
/// two of them, none in sight, or a name that the reading hides (a file in a list of the Finder), the request goes on as before.
enum ItemOpening {
    static func action(for request: String, on screen: AccessibilitySnapshot) -> Action? {
        guard let clicks = clicks(in: screen.app), let thing = AskedToOpen.thing(in: request), !screen.elements.contains(where: ItemButtonFinder.isDialog) else { return nil }
        let lists = ItemLists(screen, iconsUnchosen: KnownApplications.isFileManager(screen.app.bundleID))
        // "A pasta de fotos" is no "Fotos da viagem": of a folder, the whole name.
        guard let found = lists.only(named: thing.name, inPart: thing.kind != .called("folder")), lists.maySay(thing, of: found.row), !lists.hasAnother(than: found.row, for: thing),
              // Another one, out of sight, may be the one meant.
              found.isWhole || !screen.truncated && screen.offscreenLeftOut != true,
              isInSight(found.row, on: screen),
              // One click opens a line of a list, and only chooses a picture in a gallery.
              clicks == 2 || [.row, .cell].contains(found.row.role) && !lists.isHeading(found.row),
              !saysTheFormat(thing) || lists.name(of: found.row).flatMap({ ItemLists.ending(of: $0) }) != nil else { return nil }
        return .click(target: .element(found.row.id), button: .left, count: clicks)
    }

    /// A file opens with two, and what a list of notes has chosen is open beside it. Nil where nobody knows.
    private static func clicks(in app: AppRef) -> Int? {
        if KnownApplications.isFileManager(app.bundleID) { return 2 }
        guard AskedDeletion.Kind.listed(by: app) == .called("note") else { return nil }
        // Each note of Sticky Notes is a window of its own.
        return app.bundleID?.lowercased().hasSuffix("microsoft.notes.exe") == true ? 2 : 1
    }

    /// "O PDF do contrato" may not be the "Contrato" whose ending is hidden.
    private static func saysTheFormat(_ thing: AskedDeletion.Thing) -> Bool { thing.said.contains { ["pdf", "planilha", "spreadsheet"].contains($0) } }

    /// What was scrolled away is not where a click would land.
    private static func isInSight(_ row: ScreenElement, on screen: AccessibilitySnapshot) -> Bool {
        guard let middle = row.frame?.center else { return false }
        return ScreenTree(screen).holders(of: row).allSatisfy { !["AXScrollArea", "AXWindow"].contains($0.rawRole) || $0.frame?.contains(middle) != false }
    }
}
