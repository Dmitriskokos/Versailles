import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime
@testable import VersaillesLinux

/// "Escreve bom dia no Editor de Texto" and the other forms the Mac and Windows take, with programs as their desktop files name them.
@Suite struct LinuxDictationInAnApplicationTests {
    /// Identifier, name, name in Portuguese, the kind of program in each, and categories, as their desktop files have them.
    static let programs = [
        ("org.gnome.TextEditor", "Text Editor", "Editor de texto", "", "", "GNOME;GTK;Utility;TextEditor;"),
        ("org.gnome.gedit", "gedit", "gedit", "", "", "GNOME;GTK;Utility;TextEditor;"),
        ("org.kde.kate", "Kate", "Kate", "", "", "Qt;KDE;Utility;TextEditor;"),
        ("libreoffice-writer", "LibreOffice Writer", "LibreOffice Writer", "", "", "Office;WordProcessor;"),
        ("obsidian", "Obsidian", "Obsidian", "", "", "Office;"),
        ("org.gnome.Nautilus", "Files", "Arquivos", "", "", "GNOME;GTK;Utility;Core;FileManager;"),
        ("org.gnome.Ptyxis", "Terminal", "Terminal", "", "", "System;TerminalEmulator;"),
        // What a person installs, which no table knows.
        ("org.xfce.mousepad", "Mousepad", "Mousepad", "Text Editor", "Editor de texto", "Utility;TextEditor;GTK;"),
        ("featherpad", "FeatherPad", "FeatherPad", "Text Editor", "", "Qt;Utility;TextEditor;"),
        ("abiword", "AbiWord", "AbiWord", "Word Processor", "", "Office;WordProcessor;GNOME;GTK;X-Red-Hat-Base;"),
        ("code", "Visual Studio Code", "Visual Studio Code", "Text Editor", "", "TextEditor;Development;IDE;"),
        // Vim is typed into a terminal: what is written there may run.
        ("vim", "Vim", "Vim", "Text Editor", "", "Utility;TextEditor;"),
    ]

    private static func engine(_ language: String = "pt-BR") throws -> FastPathEngine {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("versailles-programs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (id, name, portuguese, kind, kindInPortuguese, categories) in programs {
            try "[Desktop Entry]\nType=Application\nName=\(name)\nName[pt_BR]=\(portuguese)\nGenericName=\(kind)\nGenericName[pt_BR]=\(kindInPortuguese)\nCategories=\(categories)\nTerminal=\(id == "vim")\n"
                .write(to: folder.appendingPathComponent(id + ".desktop"), atomically: true, encoding: .utf8)
        }
        let apps = LinuxApplicationController.applications(DesktopEntries(folders: [folder.path]).all, languages: [language])
        return FastPathEngine(appResolver: InstalledAppResolver(apps: apps, aliases: LinuxApplicationController.aliases), system: .linux)
    }

    static let names = [
        ("Editor de Texto", "org.gnome.TextEditor"), ("Text Editor", "org.gnome.TextEditor"), ("Bloco de Notas", "org.gnome.TextEditor"),
        ("gedit", "org.gnome.gedit"), ("Kate", "org.kde.kate"), ("Writer", "libreoffice-writer"), ("LibreOffice Writer", "libreoffice-writer"),
        ("Obsidian", "obsidian"), ("Mousepad", "org.xfce.mousepad"), ("FeatherPad", "featherpad"), ("AbiWord", "abiword"),
    ]

    static let forms = [
        ("escreve bom dia no %", "bom dia"), ("Escreve bom dia no %.", "bom dia"), ("por favor escreve bom dia no %, por favor", "bom dia"),
        ("no %, escreve bom dia", "bom dia"), ("digita teste 123 no %", "teste 123"),
        ("write good morning in %", "good morning"), ("in %, type good morning", "good morning"), ("type see you soon into %", "see you soon"),
        ("muda para o % e escreve bom dia", "bom dia"), ("vai pro % e digita bom dia", "bom dia"), ("volta para o % e anota comprar leite", "comprar leite"),
        ("troca pro % e escreve oi", "oi"), ("switch to % and write good morning", "good morning"), ("go to % and type good morning", "good morning"),
        ("go back to % and write call John", "call John"), ("abre o % e escreve comprar pão", "comprar pão"), ("open % and type draft", "draft"),
    ]

    @Test(arguments: forms)
    func theWordsGoToTheProgramNamed(_ form: (said: String, words: String)) throws {
        let engine = try Self.engine()
        for (name, id) in Self.names {
            let said = form.said.replacingOccurrences(of: "%", with: name)
            let place = engine.textPlace(in: said)
            #expect(place?.application?.bundleID == id && place?.isOnlyInApplication == true && place?.content == .words(form.words),
                    "\(said): \(String(describing: place))")
        }
    }

    /// The session in English, the words in either language. The kind another editor calls itself does not take the name of GNOME's.
    @Test(arguments: [("Editor de Texto", "org.gnome.TextEditor"), ("Text Editor", "org.gnome.TextEditor"), ("Mousepad", "org.xfce.mousepad")])
    func bothLanguagesServeASessionInEnglish(name: String, identifier: String) throws {
        let place = try Self.engine("en-US").textPlace(in: "escreve bom dia no \(name)")
        #expect(place?.application?.bundleID == identifier, "\(String(describing: place))")
    }

    /// "Abre o Mousepad" already opened it while the rest was being said.
    @Test func theRestOfARequestGoesToTheProgramItOpened() throws {
        let app = AppRef(bundleID: "org.xfce.mousepad", name: "Mousepad", pid: 7)
        let place = try Self.engine().textPlace(in: app, after: "escreve bom dia", wasInFront: false)
        #expect(place?.content == .words("bom dia"), "\(String(describing: place))")
    }

    @Test(arguments: ["escreve bom dia no Arquivos", "digita ls no Terminal", "muda para o Terminal e escreve ls", "escreve um poema no Editor de Texto",
                      "escreve bom dia no Visual Studio Code", "digita dd no Vim", "muda para o Vim e escreve bom dia"])
    func whatIsForTheModelStaysThere(_ said: String) throws {
        let place = try Self.engine().textPlace(in: said)
        #expect(place.map { if case .words = $0.content { false } else { true } } != false, "\(said): \(String(describing: place))")
    }
}
