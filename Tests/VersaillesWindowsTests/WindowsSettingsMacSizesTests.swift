import Foundation
import Testing
import VersaillesCore
import WinSDK
@testable import VersaillesWindows

// Sizes and places that come from the Mac's own code: the row of the keys, choices side by side, fields, and the list of models over the page.

private let models = (1...10).map { SettingsLine.Choice(value: "m\($0)", title: "model-\($0)") }

/// A field of a model with its button, and the search that the button opens.
private func editor(open: Bool) -> [SettingsLine] {
    let search: [SettingsLine] = open ? [.search("search", value: "m2", hint: "Buscar modelos", of: "de", none: "Nenhum modelo encontrado.", clear: "Limpar busca", models)] : []
    return [
        .page(.providers, title: "Provedores"), .row("Um provedor"),
        .row("", on: .joined), .text("model", value: "m2", width: 260, hint: "Modelo", name: "Modelo"), .button("list", "Listar modelos"),
    ] + search + [.row(""), .button("save", "Salvar", .main)]
}

private extension HiddenSettings {
    func pixels(_ points: Int) -> LONG { LONG(points) * LONG(GetDpiForWindow(window)) / 96 }
    func rect(_ control: HWND) -> RECT { var r = RECT(); GetWindowRect(control, &r); return r }
    func named(_ words: String, _ kind: String) throws -> HWND { try #require(controls(kind).first { text($0) == words }, "\(words)") }
    func shown(_ control: HWND) -> Bool { GetWindowLongW(control, GWL_STYLE) & WS_VISIBLE != 0 }
    var searchField: HWND { controls("EDIT")[1] }
    var list: HWND { controls("LISTBOX")[0] }
}

@Suite struct SettingsMacWordsTests {
    @Test(arguments: [("pt-BR", ["Se o app não aceitar", "Traz o app para", "o app vem para", "de uma vez, sem alterar"], "programa"),
                      ("en-US", ["If an app won't take it", "Brings the app to", "the app comes to"], "program")])
    func theActionsPageSaysAppAsTheMacDoes(_ language: String, _ says: [String], _ never: String) async throws {
        let bench = try Bench(languages: [language])
        defer { bench.end() }
        await bench.settings.show(welcome: false)
        let lines = SettingsLine.encode(await bench.settings.lines)
        let from = try #require(lines.range(of: "\npage\tactions\t")), rest = lines[from.upperBound...]
        let actions = rest[..<(rest.range(of: "\npage\t")?.lowerBound ?? rest.endIndex)]
        for words in says { #expect(actions.contains(words), "\(words)") }
        #expect(!actions.contains(never))
    }
}

/// Whether a control draws anything, and whether what it draws still goes on at its last line, where it would be cut.
private func ends(_ control: HWND) -> (drawn: Bool, cut: Bool) {
    var r = RECT()
    GetClientRect(control, &r)
    let screen = GetDC(nil), dc = CreateCompatibleDC(screen), bitmap = CreateCompatibleBitmap(screen, r.right, r.bottom)
    defer { DeleteDC(dc); DeleteObject(bitmap); ReleaseDC(nil, screen) }
    SelectObject(dc, bitmap)
    SendMessageW(control, UINT(WM_PRINTCLIENT), WPARAM(UInt(bitPattern: dc)), LPARAM(PRF_CLIENT | PRF_ERASEBKGND))
    let page = GetPixel(dc, 0, 0)
    let line = { (y: LONG) in (0..<r.right).contains { GetPixel(dc, $0, y) != page } }
    return ((0..<r.bottom).contains(where: line), line(r.bottom - 1))
}

extension WindowsPillTests {
    @Test(arguments: [96, 144]) func theRowOfTheKeysIsAsHighAsTheMacs(_ scale: Int) throws {
        let keys = SettingsLine.keys(["Ctrl", "Alt", "Espaço"])
        let settings = HiddenSettings([.page(.shortcut, title: "Atalho"), keys, .row("Um nome")])
        defer { settings.host.stop() }
        settings.size(760, 560, scale: scale)
        // The control is the row and 8 points under it, where the shadow goes; what comes next starts from the row.
        // The window only hears of the scale: what Windows says of it stays, so `pixels` is not used here.
        func pixels(_ points: Int) -> LONG { LONG(points * scale / 96) }
        func high() throws -> LONG { let r = try settings.rect(settings.named("Ctrl + Alt + Espaço", "STATIC")); return r.bottom - r.top - pixels(8) }
        #expect(try high() == pixels(128))
        #expect(try ends(settings.named("Ctrl + Alt + Espaço", "STATIC")) == (drawn: true, cut: false))
        // Where the guide tries the voice, the Mac gives them more room.
        settings.open([.page(.shortcut, title: "Atalho"), keys, .row("Ouvindo…", "Continue", mark: .microphone, on: .heard)])
        #expect(try high() == pixels(156))
    }

    @Test func theChoicesGoSideBySideAsOnTheMac() throws {
        let settings = HiddenSettings([
            .page(.providers, title: "Provedores"),
            .row("Pago com", "A nota.", on: .inline),
            .tabs("plan", value: "balance", [.init(value: "balance", title: "Saldo"), .init(value: "go", title: "Plano Go")]),
            .row("", "Modelo", on: .inline),
            .tabs("model", value: "a", [.init(value: "a", title: "Haiku"), .init(value: "b", title: "Sonnet"), .init(value: "c", title: "Opus")]),
        ])
        defer { settings.host.stop() }
        settings.size(760, 560, scale: 96)
        func places(_ words: [String]) throws -> [RECT] { try words.map { settings.rect(try settings.button($0)) } }
        let (plan, claude) = try (places(["Saldo", "Plano Go"]), places(["Haiku", "Sonnet", "Opus"]))
        for group in [plan, claude] {
            #expect(Set(group.map(\.top)).count == 1, "on one line")
            #expect(zip(group, group.dropFirst()).allSatisfy { $1.left == $0.right + settings.pixels(1) }, "side by side")
        }
        let (label, note) = try (settings.rect(settings.named("Pago com", "STATIC")), settings.rect(settings.named("A nota.", "STATIC")))
        #expect(label.right < plan[0].left && plan[1].right < note.left, "words, choices, note")
        #expect(claude[0].left == label.left + settings.pixels(4), "nothing before them")
        #expect(!settings.controls("STATIC").contains { settings.text($0) == "Modelo" && settings.shown($0) }, "not seen")
        let read = try settings.read()
        #expect(read.contains("RadioButton | Haiku | Modelo | chosen"), "but said: \(read)")
        try settings.click("Sonnet")
        #expect(settings.heard() == ["model=b"])
    }

    @Test func aFieldIsAsHighAsTheMacs() throws {
        let settings = HiddenSettings([.page(.providers, title: "Provedores"), .row("Um provedor")]
            + ["a", "b", "c"].flatMap { [SettingsLine.row("", on: .joined), .text($0, value: $0, width: 260, hint: $0, name: $0)] })
        defer { settings.host.stop() }
        settings.size(760, 560, scale: 96)
        let fields = settings.controls("EDIT").map(settings.rect)
        // Between the fields of a card there are 9 points: the rest is the field.
        #expect(fields[2].top - fields[1].top == settings.pixels(34 + 9))
    }

    @Test func theListOfModelsOpensOverThePageAndMovesNothing() throws {
        let settings = HiddenSettings(editor(open: false))
        defer { settings.host.stop() }
        settings.size(760, 640, scale: 96)
        #expect(settings.popover == nil)
        let before = try ["Listar modelos", "Salvar"].map { settings.rect(try settings.button($0)) }
        settings.update(editor(open: true))
        let after = try ["Listar modelos", "Salvar"].map { settings.rect(try settings.button($0)) }
        #expect(zip(before, after).allSatisfy { $0.top == $1.top && $0.left == $1.left }, "nothing made room for it")
        let popover = settings.rect(try #require(settings.popover)), button = after[0]
        // The Mac's: 360 wide, 12 around, a field of 36, 8, and up to 7 lines of 32. Under its button, 8 below it.
        #expect(popover.right - popover.left == settings.pixels(360) && popover.bottom - popover.top == settings.pixels(12 + 36 + 8 + 7 * 32 + 12))
        #expect(popover.top == button.bottom - settings.pixels(4) + settings.pixels(8), "the button has 4 of its ring around it")
        #expect(popover.top < after[1].bottom && after[1].top < popover.bottom, "and it is over what is under it")
        let list = settings.rect(settings.list)
        #expect(list.left == popover.left + settings.pixels(12) && list.right == popover.right - settings.pixels(12) && list.bottom == popover.bottom - settings.pixels(12))
        #expect(SendMessageW(settings.list, UINT(LB_GETITEMHEIGHT), 0, 0) == LRESULT(settings.pixels(32)))
        #expect(settings.controls("STATIC").map(settings.text).contains("10"))
    }

    @Test func theListOfModelsGoesWhenThePersonTurnsElsewhere() throws {
        let settings = HiddenSettings(editor(open: true))
        defer { settings.host.stop() }
        let popover = try #require(settings.popover), page = try #require(settings.pageWindow)
        settings.enter(settings.searchField)
        SendMessageW(popover, UINT(WM_LBUTTONDOWN), 0, 0)
        settings.settle()
        #expect(settings.heard().isEmpty, "inside it stays")
        SendMessageW(page, UINT(WM_LBUTTONDOWN), 0, LPARAM(8 << 16 | 8))
        settings.settle()
        #expect(settings.heard() == ["search.close="], "a click beside it")
        settings.enter(settings.controls("EDIT")[0])
        settings.settle()
        #expect(settings.heard() == ["search.close="], "the keyboard went to another field")
    }

    @Test func theFieldOfTheListIsEmptiedByItsCrossAndTabStaysInside() throws {
        let settings = HiddenSettings(editor(open: true))
        defer { settings.host.stop() }
        let (field, list, cross) = try (settings.searchField, settings.list, settings.button("Limpar busca"))
        #expect(!settings.shown(cross), "with nothing typed there is nothing to empty")
        settings.enter(field)
        settings.press(VK_TAB)
        #expect(settings.focused == list)
        settings.press(VK_TAB)
        #expect(settings.focused == field)
        settings.type("model-1", in: field)
        #expect(settings.shown(cross) && settings.controls("STATIC").map(settings.text).contains("2 de 10"))
        settings.press(VK_TAB)
        #expect(settings.focused == cross)
        settings.press(VK_TAB)
        #expect(settings.focused == list)
        try settings.click("Limpar busca")
        settings.settle()
        #expect(settings.text(field).isEmpty && settings.focused == field && !settings.shown(cross))
        #expect(settings.heard().isEmpty)
    }
}
