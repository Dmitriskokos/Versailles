import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// "Escreve bom dia no editor": people call a program by the start of its name. Over the catalog the app itself uses, with the programs as each
/// system names them.
@Suite("A program called by the start of its name")
struct ProgramByTheStartOfItsNameTests {
    private static func app(_ name: String, _ id: String, _ others: [String] = []) -> InstalledApp {
        InstalledApp(displayName: name, bundleID: id, path: "/Applications/\(id)", alternateNames: others)
    }

    /// The names of the text editor of GNOME as its Linux catalog gives them, in a session of each language.
    private static let editorPortuguese = app("Editor de Texto", "org.gnome.TextEditor", ["Text Editor", "Bloco de notas", "gedit", "Notepad"])
    private static let editorEnglish = app("Text Editor", "org.gnome.TextEditor", ["Editor de texto", "Bloco de notas", "gedit", "Notepad"])
    private static let writer = app("LibreOffice Writer", "libreoffice-writer", ["Writer", "Word", "Processador de texto"])
    private static let kate = app("Editor de Texto Avançado", "org.kde.kate", ["Kate"])
    private static let dconf = app("Editor de configurações", "ca.desrt.dconf-editor")
    private static let textEdit = app("Editor de Texto", "com.apple.TextEdit", ["TextEdit"])
    private static let libreOfficeWriterOfWindows = app("LibreOffice Writer", #"c:\program files\libreoffice\program\soffice.exe"#)

    private static func engine(_ apps: [InstalledApp], on system: HostSystem = .linux, open: Set<String> = []) -> FastPathEngine {
        let resolver = DefaultBrowserApplicationResolver(
            base: InstalledAppsCatalog(initialApps: apps, aliases: [:]), defaultBrowser: { nil }, isRunning: { open.contains($0) })
        return FastPathEngine(appResolver: resolver, system: system)
    }

    @Test("The words go to it, and the place is not written", arguments: [
        ("escreve bom dia no editor", "bom dia"), ("Escreve bom dia no editor.", "bom dia"), ("por favor escreve bom dia no editor, por favor", "bom dia"),
        ("no editor, escreve comprar pão", "comprar pão"), ("abre o editor e escreve comprar pão", "comprar pão"),
        ("muda para o editor e escreve comprar pão", "comprar pão"),
    ])
    func portuguese(_ text: String, _ words: String) {
        let place = Self.engine([Self.editorPortuguese, Self.writer, Self.dconf]).textPlace(in: text)
        #expect(place?.application?.bundleID == "org.gnome.TextEditor" && place?.content == .words(words), "\(text): \(String(describing: place))")
        #expect(place?.isOnlyInApplication == true, "\(text)")
    }

    @Test("In English too", arguments: [
        ("write good morning in the editor", "good morning"), ("type good morning into the editor.", "good morning"),
        ("in the editor, type good morning", "good morning"), ("switch to the editor and write good morning", "good morning"),
    ])
    func english(_ text: String, _ words: String) {
        let place = Self.engine([Self.editorEnglish, Self.writer]).textPlace(in: text)
        #expect(place?.application?.bundleID == "org.gnome.TextEditor" && place?.content == .words(words), "\(text): \(String(describing: place))")
    }

    @Test("On the Mac and on Windows")
    func otherSystems() {
        let mac = Self.engine([Self.textEdit], on: .mac).textPlace(in: "escreve bom dia no editor")
        #expect(mac?.application?.bundleID == "com.apple.TextEdit" && mac?.content == .words("bom dia"), "\(String(describing: mac))")
        let windows = Self.engine([Self.libreOfficeWriterOfWindows], on: .windows).textPlace(in: "escreve bom dia no libreoffice")
        #expect(windows?.content == .words("bom dia"), "\(String(describing: windows))")
    }

    @Test("What only looks like the start of a name stays in the text", arguments: [
        "escreve te vejo no escritório", "escreve te vejo no bloco", "escreve o erro está no processador", "escreve bom dia no edit",
        "escreve bom dia no editor de vídeo", "escreve bom dia no editor da revista", "escreve falei com o pessoal no editor de",
        "write see you at the office", "write good morning in the editor of the paper",
    ])
    func stillText(_ text: String) {
        let place = Self.engine([Self.editorPortuguese, Self.editorEnglish, Self.writer]).textPlace(in: text)
        #expect(place == nil, "\(text): \(String(describing: place))")
    }

    @Test("Of two programs that begin so, the one that is open; with both or neither, the words stay as they were said")
    func twoBeginSo() {
        let apps = [Self.editorPortuguese, Self.kate]
        let open = Self.engine(apps, open: ["org.kde.kate"]).textPlace(in: "escreve bom dia no editor")
        #expect(open?.application?.bundleID == "org.kde.kate", "\(String(describing: open))")
        #expect(Self.engine(apps).textPlace(in: "escreve bom dia no editor") == nil)
        #expect(Self.engine(apps, open: ["org.kde.kate", "org.gnome.TextEditor"]).textPlace(in: "escreve bom dia no editor") == nil)
    }

    @Test("A program that shows the name comes before one that only also answers to it")
    func shownName() {
        let other = Self.app("Kate", "org.kde.kate", ["Editor de código"])
        let place = Self.engine([Self.editorPortuguese, other]).textPlace(in: "escreve bom dia no editor")
        #expect(place?.application?.bundleID == "org.gnome.TextEditor", "\(String(describing: place))")
    }
}
