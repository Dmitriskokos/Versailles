import Foundation
import Testing
@testable import VersaillesCore
@testable import VersaillesRuntime

/// A Mac in Portuguese with the browser in front, read by the resolver of the app.
private let applications = InstalledAppsCatalog(initialApps: [
    ("Ajustes do Sistema", "com.apple.systempreferences", ["System Settings"]), ("Finder", "com.apple.finder", []), ("Safari", "com.apple.Safari", []),
    ("Safari Technology Preview", "com.apple.SafariTechnologyPreview", []), ("Mail", "com.apple.mail", []), ("Notas", "com.apple.Notes", ["Notes"]),
    ("Calculadora", "com.apple.calculator", ["Calculator"]), ("Terminal", "com.apple.Terminal", []), ("1Password", "com.1password.1password", []),
    ("Utilitário de Disco", "com.apple.DiskUtility", ["Disk Utility"]),
].map { InstalledApp(displayName: $0.0, bundleID: $0.1, path: "/System/Applications/\($0.0).app", alternateNames: $0.2) })

private func rules(_ locale: String = "pt-BR", front: String? = "com.apple.Safari") -> RequestAtAPause {
    var config = FastPathConfig.default
    config.systemFolders = FastPathConfig.macSystemFolders(home: URL(fileURLWithPath: "/Users/ana", isDirectory: true))
    let known = DefaultBrowserApplicationResolver(base: applications, defaultBrowser: { nil }, frontBundleID: { front })
    return RequestAtAPause(fastPath: FastPathEngine(config: config, appResolver: known, system: .mac),
                           applicationNames: { applications.snapshot().map(\.displayName) }, locale: locale)
}

/// What a person who calls by name waits for: the short pause, or the silence that ends any sentence.
@Suite("Requests at the short pause")
struct ShortPauseTableTests {
    @Test("a whole request runs at the pause", arguments: [
        // Applications, by the names people give them.
        "abre a calculadora", "abre os ajustes do sistema", "Abre os Ajustes do Sistema.", "abre os ajustes", "abre as configurações",
        "abre as preferências do sistema", "abra os ajustes do sistema, por favor", "abre o Finder", "abre o utilitário de disco",
        // Pages of the Settings.
        "abre os ajustes de som", "Abre as configurações de som.", "abre os ajustes de bluetooth", "abre os ajustes do teclado",
        "abre as configurações de data e hora", "abre as configurações de privacidade e segurança",
        // Folders.
        "abre a pasta downloads", "Abre a pasta Downloads.", "abre a pasta de documentos", "abra a pasta aplicativos", "abre a pasta imagens",
        "abre a pasta mesa, por favor",
        // Pages and tabs.
        "volta a página", "volta para a página anterior", "avança uma página", "fecha esta aba", "fecha essa aba", "próxima aba",
        "aba anterior", "vai pra aba 4", "vai pra última aba", "terceira aba",
        // What plays.
        "aumenta o volume", "abaixa o som", "muta o som", "tira o som", "próxima música", "música anterior", "próximo vídeo", "pausa o vídeo",
        "continua o vídeo", "despausa",
    ])
    func runs(request: String) { #expect(rules().mayRun(request)) }

    @Test("a whole request runs at the pause, in English", arguments: [
        "open System Settings", "open the settings", "open Finder", "open Sound settings", "open the display settings", "open the Downloads folder",
        "open my Documents folder", "open the Pictures folder", "go back a page", "close this tab", "next tab", "previous tab", "turn the volume down",
        "next song", "resume the video", "pause the video",
    ])
    func runsInEnglish(request: String) { #expect(rules("en-US").mayRun(request)) }

    @Test("what may go on, is asked about or needs the screen waits for the silence", arguments: [
        // Half a name, and names that others go on from.
        "abre", "abre os", "abre os ajustes de", "abre os ajustes do", "abre o Safari", "abre a pasta", "abre a pasta de", "abre a pasta downloads do",
        "abre a pasta downloads e", "abre a pasta downloads,", "abre os ajustes de som e",
        // Not one of the known, or not known to be whole.
        "abre a pasta trabalho", "abre os ajustes do Safari", "abre os ajustes de foguete", "abre uma pasta nova", "abre o Terminal",
        // Asked back, denied, taken back.
        "abre os ajustes de som?", "não abre os ajustes", "abre a pasta downloads não", "não fecha essa aba", "abre os ajustes, não",
        // Only the screen tells what these are.
        "clica em caneca azul", "clica em enviar", "aba do Gmail", "vai pra aba do Gmail", "fecha a aba do YouTube",
        // They may be the start of something else.
        "volta", "avança", "volta dez", "fecha a aba", "próxima", "anterior", "vai pra aba", "vai pra aba 20", "muta", "toca", "toca a música",
        "aumenta", "aumenta o volume em", "aumenta o volume em 20", "coloca legenda",
        // Words to write, and what is not taken back.
        "escreve comprar pão e leite", "escreve", "manda um oi pra Ana", "apaga essa pasta", "fecha a janela", "fecha o Safari", "fecha todas as abas",
        "atualiza a página", "abre o 1Password", "cancela", "sim", "compra",
    ])
    func waits(request: String) { #expect(!rules().mayRun(request)) }

    @Test("what may go on waits for the silence, in English", arguments: [
        "open the", "open the settings for", "open the work folder", "go back", "go back to", "go forward", "close the tab", "close the window",
        "click buy now", "send it", "type hello", "play the song", "mute", "turn the volume", "don't close this tab", "open Safari settings",
    ])
    func waitsInEnglish(request: String) { #expect(!rules("en-US").mayRun(request)) }

    @Test("pages go back and tabs close early only where that is undone", arguments: ["com.apple.TextEdit", "com.apple.Terminal", nil] as [String?])
    func onlyInABrowser(front: String?) {
        for request in ["volta para a página anterior", "volta a página", "fecha essa aba", "fecha esta aba"] {
            #expect(!rules(front: front).mayRun(request), "\(request)")
        }
    }

    /// An application installed here may have a longer name.
    @Test func aNameThatAnotherGoesOnFromWaits() {
        let more = InstalledAppsCatalog(initialApps: applications.snapshot() + [
            InstalledApp(displayName: "Ajustes de Som Pro", bundleID: "dev.test.som", path: "/Applications/Ajustes de Som Pro.app"),
            InstalledApp(displayName: "Pasta Downloads Limpa", bundleID: "dev.test.pasta", path: "/Applications/Pasta Downloads Limpa.app"),
        ])
        let rules = RequestAtAPause(fastPath: FastPathEngine(appResolver: more, system: .mac), applicationNames: { more.snapshot().map(\.displayName) }, locale: "pt-BR")
        #expect(!rules.mayRun("abre os ajustes de som"))
        #expect(!rules.mayRun("abre a pasta downloads"))
        #expect(rules.mayRun("abre os ajustes de bluetooth"))
    }

    /// Nothing of the sentence is lost, and nothing is done twice: `whole` says that the model or the session is told what ran.
    @Test("the person went on after the pause", arguments: [
        ("abre a pasta downloads", "abre a pasta downloads e apaga tudo", RequestAtAPause.Rest.request("e apaga tudo", continues: false)),
        ("abre a pasta downloads", "Abre a pasta Downloads e abre o Mail.", .request("e abre o Mail.", continues: false)),
        ("abre a pasta downloads", "abre a pasta downloads, por favor", .nothing),
        ("Abre a pasta downloads.", "Abra a pasta Downloads", .nothing),
        ("abre a pasta downloads", "abre a pasta", .nothing),
        ("abre a pasta downloads", "abre a pasta downloads do servidor", .request("abre a pasta downloads do servidor", continues: true)),
        ("abre a pasta downloads", "abre a pasta downloads, não, a pasta documentos", .request("abre a pasta downloads, não, a pasta documentos", continues: true)),
        ("abre a pasta downloads", "abre a pasta downloads e a pasta documentos", .request("abre a pasta downloads e a pasta documentos", continues: true)),
        ("abre a pasta downloads", "abre a pasta downloads na direita", .request("abre a pasta downloads na direita", continues: true)),
        ("abre a pasta downloads", "não abre a pasta downloads", .request("não abre a pasta downloads", continues: false)),
        ("abre a pasta downloads", "abre a planilha downloads", .request("abre a planilha downloads", continues: false)),
        ("abre os ajustes", "abre os ajustes de som", .request("abre os ajustes de som", continues: false)),
        ("abre as configurações", "abre as configurações do Safari", .request("abre as configurações do Safari", continues: false)),
        ("abre os ajustes do sistema", "abre os ajustes do sistema e fecha o Mail", .request("e fecha o Mail", continues: false)),
        ("abre os ajustes do sistema", "abre os ajustes do sistema, não, o Mail", .request("abre os ajustes do sistema, não, o Mail", continues: false)),
        ("abre os ajustes do sistema", "abre os ajustes do sistema, por favor", .nothing),
        ("abre os ajustes de som", "abre os ajustes de som e áudio", .nothing),
        ("abre os ajustes de som", "abre os ajustes de som e aumenta o volume", .request("e aumenta o volume", continues: false)),
        ("aumenta o volume", "aumenta o volume um pouco", .nothing),
        ("aumenta o volume", "aumenta o volume da música", .nothing),
        ("aumenta o volume", "aumenta o volume e pausa a música", .request("e pausa a música", continues: false)),
        ("aumenta o volume", "aumenta o volume do Spotify", .request("aumenta o volume do Spotify", continues: true)),
        ("aumenta o volume", "aumenta o volume, não, abaixa o volume", .request("aumenta o volume, não, abaixa o volume", continues: true)),
        ("fecha essa aba", "fecha essa aba e abre o Mail", .request("e abre o Mail", continues: false)),
        ("fecha essa aba", "fecha essa aba do YouTube", .request("fecha essa aba do YouTube", continues: true)),
        ("fecha essa aba", "fecha essa aba e a outra", .request("fecha essa aba e a outra", continues: true)),
        ("fecha essa aba", "fecha essa aba, cancela", .nothing),
        ("volta a página", "volta a página 12", .request("volta a página 12", continues: true)),
        ("volta a página", "volta a página e rola pra baixo", .request("e rola pra baixo", continues: false)),
        ("próxima música", "próxima música e aumenta o volume", .request("e aumenta o volume", continues: false)),
        ("próxima aba", "próxima aba, próxima aba", .request("próxima aba", continues: false)),
        ("próxima aba", "próxima aba e fecha essa aba", .request("e fecha essa aba", continues: false)),
        ("vai pra aba 4", "vai pra aba 4 e clica em caneca azul", .request("e clica em caneca azul", continues: false)),
    ])
    func wentOn(done: String, sentence: String, rest: RequestAtAPause.Rest) {
        #expect(rules().mayRun(done))
        #expect(rules().rest(of: done, in: sentence) == rest)
    }

    @Test("the person went on after the pause, in English", arguments: [
        ("open the Downloads folder", "open the Downloads folder and delete everything", RequestAtAPause.Rest.request("and delete everything", continues: false)),
        ("open Sound settings", "open Sound settings and close Mail", .request("and close Mail", continues: false)),
        ("close this tab", "close this tab, please", .nothing),
        ("close this tab", "close this tab and the other one", .request("close this tab and the other one", continues: true)),
        ("turn the volume down", "turn the volume down a little", .nothing),
        ("next song", "next song on the album", .request("next song on the album", continues: true)),
    ])
    func wentOnInEnglish(done: String, sentence: String, rest: RequestAtAPause.Rest) {
        #expect(rules("en-US").mayRun(done))
        #expect(rules("en-US").rest(of: done, in: sentence) == rest)
    }

    /// The last tab took its window with it, and what is in front now has none.
    @Test func whatClosedIsNotClosedAgain() {
        #expect(rules(front: "com.apple.finder").rest(of: "fecha essa aba", in: "fecha essa aba, por favor, e abre o Mail") == .request("e abre o Mail", continues: false))
    }

    /// The folder did not come, and what is said next would land in another window.
    @Test func aFolderThatDidNotOpenIsAskedForAgain() {
        #expect(rules().rest(of: "abre a pasta downloads", in: "abre a pasta downloads e apaga tudo", opened: false)
            == .request("abre a pasta downloads e apaga tudo", continues: false))
    }

    /// Two presses ran at the pause, and "bastante" asks for four.
    @Test("how much, said after the pause, is only what is missing", arguments: [
        ("pt-BR", "aumenta o volume", "bastante", 4), ("pt-BR", "aumenta o volume", "em 50 por cento", 8), ("pt-BR", "abaixa o volume", "bastante", -4),
        ("en-US", "turn the volume up", "by 50 percent", 8),
    ])
    func howMuch(locale: String, done: String, more: String, steps: Int) throws {
        guard case let .request(rest, continues) = rules(locale).rest(of: done, in: done + " " + more) else { Issue.record("lost"); return }
        func volume(_ text: String) -> Int? {
            let now = Date()
            let decision = FastPathEngine(system: .mac).evaluate(
                transcript: Transcript(id: UUID(), text: text, isFinal: true, locale: locale, startedAt: now, updatedAt: now, providerID: "test", origin: .wakePhrase),
                sessionOpen: true, snapshot: nil, lastActionLine: nil)
            if case let .volume(steps)? = decision.intent { return steps }
            return nil
        }
        #expect(try #require(volume(done)) + #require(volume(rest)) == steps, "\(rest)")
        #expect(!continues)
    }

    /// While the person still speaks, only what already ran there does: these change the sound, close or go away from the page.
    @Test("nothing new runs in the middle of the voice", arguments: [
        "abre a pasta downloads e abre o", "abre os ajustes de som e abre o", "aumenta o volume e abre o", "fecha essa aba e abre o", "volta a página e abre o",
        "próxima aba e abre o", "próxima música e abre o",
    ])
    func stillBeingSaid(said: String) { #expect(rules().mayRunAlready(in: said, after: []) == nil) }

    // MARK: The clock

    private func firstStep(after request: String, early: Bool) async -> Duration? {
        let rules = rules()
        let mayRun: (@Sendable (String) -> Bool)? = early ? { @Sendable in rules.mayRun($0) } : nil
        let room = Room(voice: 0.12, soundPlaying: { false }, mayRunAtAPause: mayRun, sound: Room.fan(0.002))
        room.finalOnNextFrame = true
        await room.open()
        let end = room.say("Versailles " + request, at: .seconds(4))
        let calls = await room.live(until: end + .seconds(5))
        await room.listener.shutdown()
        #expect(calls.map(\.call.request) == [request], "\(room.story)")
        return calls.first.map { $0.at - end }
    }

    @Test("from the last word to the first step", arguments: [
        ("abre a calculadora", true), ("pause the video", true), ("abre os ajustes do sistema", true), ("abre a pasta downloads", true),
        ("clica em caneca azul", false), ("escreve comprar pão e leite", false),
    ])
    func theClock(request: String, isEarly: Bool) async throws {
        let now = try #require(await firstStep(after: request, early: true)), silence = try #require(await firstStep(after: request, early: false))
        print("CLOCK \(request): \(now) (silence: \(silence))")
        if isEarly {
            #expect(now <= .milliseconds(340) && silence - now >= .milliseconds(240), "\(now), \(silence)")
        } else {
            #expect(now <= silence && silence - now <= Room.step)
        }
    }

    @Test("no word is lost, whatever the pause", arguments: [200, 320, 440], [
        "abre a pasta downloads | e apaga tudo", "abre os ajustes | de som", "clica em caneca azul | escuro", "abre o Terminal | na direita", "fecha essa aba | do YouTube",
        "aumenta o volume | da música", "abre a pasta | downloads", "escreve comprar pão | e leite",
        "abre os ajustes do sistema | e abre o Mail", "abre as configurações de teclado | e abre o Mail",
    ])
    func noWordIsLost(length: Int, sentence: String) async {
        let rules = rules()
        let room = Room(voice: 0.12, soundPlaying: { false }, mayRunAtAPause: { rules.mayRun($0) }, sound: Room.fan(0.002))
        room.finalOnNextFrame = true
        await room.open()
        let end = room.say("Versailles " + sentence.replacing("|", with: "\(length)"), at: .seconds(4))
        let calls = await room.live(until: end + .seconds(5)).map(\.call)
        await room.listener.shutdown()
        #expect(calls.last?.request == sentence.replacing(" |", with: ""), "\(room.story)")
        #expect(calls.count == 1 || calls.count == 2 && calls[1].goesOnWith == calls[0].request && rules.mayRun(calls[0].request ?? ""), "\(calls.map(\.request))")
    }
}
