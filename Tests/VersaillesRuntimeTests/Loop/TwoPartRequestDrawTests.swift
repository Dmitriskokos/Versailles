import Foundation
import Testing
import VersaillesCore
import VersaillesTestSupport
@testable import VersaillesRuntime

/// Drawn requests of two parts ("abre X e escreve Y", "switch to X and write Y"), with and without the final period, heard in pieces that
/// come late. Whatever the cut, the second part is done, reaches the text model, or the person reads something about it.
@Suite("Two-part requests, drawn")
struct TwoPartRequestDrawTests {
    private struct Draw: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    struct Language: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var locale: String, openings: [String], joiners: [String], seconds: [String]
    }

    static let languages = [
        Language(testDescription: "Portuguese", locale: "pt-BR",
                 openings: ["abre o Notas", "abre as Notas", "muda para o Notas", "vai pro Notas", "abre o Editor de Texto", "muda para o Editor de Texto",
                            "abre o Finder", "abre o Ardia"],
                 joiners: [" e ", ", e ", " e depois ", ", depois ", " e então ", ". ", ", ", " "],
                 seconds: ["escreve bom dia", "digita comprar pão", "escreve um poema sobre o mar", "cria uma nota", "cria uma nota e escreve oi",
                           "pesquisa gatos", "clica em Salvar", "rola para baixo", "manda uma mensagem para a Ana", "abre a pasta Downloads", "aperta enter",
                           "fecha a aba", "copia o texto", "aumenta o volume", "pausa a música", "coloca em tela cheia", "abre o Terminal",
                           "me diz que horas são", "apaga a última linha", "salva como rascunho"]),
        Language(testDescription: "English", locale: "en-US",
                 openings: ["open Notes", "switch to Notes", "go to Notes", "open Text Edit", "switch to Text Edit", "open TextEdit", "open Finder",
                            "open Ardia"],
                 joiners: [" and ", ", and ", " and then ", ", then ", " then ", ". ", ", ", " "],
                 seconds: ["write good morning", "type buy bread", "write a poem about the sea", "create a note", "create a note and write hello",
                           "search for cats", "click Save", "scroll down", "send a message to Ana", "open the Downloads folder", "press enter",
                           "close the tab", "copy the text", "turn up the volume", "pause the music", "make it full screen", "open Terminal",
                           "tell me what time it is", "delete the last line", "save it as a draft"]),
    ]

    struct Heard: Sendable { var opening: String, joiner: String, second: String, pieces: [(at: Int, text: String)] }

    private static func drawn(_ language: Language, _ draw: inout Draw) -> Heard {
        let opening = language.openings.randomElement(using: &draw)!, joiner = language.joiners.randomElement(using: &draw)!
        var second = language.seconds.randomElement(using: &draw)!
        if joiner == ". " { second = second.prefix(1).uppercased() + second.dropFirst() }
        var sentence = opening + joiner + second
        sentence = sentence.prefix(1).uppercased() + sentence.dropFirst()
        let words = sentence.split(separator: " ").map(String.init)
        var cuts = Set<Int>()
        for _ in 0..<Int.random(in: 0...4, using: &draw) { cuts.insert(Int.random(in: 1..<words.count, using: &draw)) }
        var at = 500, pieces: [(at: Int, text: String)] = []
        for cut in cuts.sorted() {
            pieces.append((at, words[..<cut].joined(separator: " ")))
            at += [20, 400, 900, 2_000].randomElement(using: &draw)!
        }
        let final = sentence + (Bool.random(using: &draw) ? "." : "")
        pieces.append((at, final))
        return Heard(opening: opening, joiner: joiner, second: second, pieces: pieces)
    }

    private static var apps: [ItemMac.App] {
        var editor = ItemMac.editor("Editor de Texto", "com.apple.TextEdit", pid: 605, menu: "Novo")
        (editor.pages, editor.cursor) = (["rascunho"], 0)
        return [ItemMac.browser, ItemMac.notes, editor, ItemMac.finder, ItemMac.terminal]
    }

    private struct Outcome: Sendable { var done: [String], typed: String, said: [String], asked: String }

    private static func run(_ pieces: [(at: Int, text: String)], locale: String, textModel: Bool) async -> Outcome {
        let apps = apps
        let room = ItemRoom(ItemMac(front: "Ardia", apps), installed: apps, plans: Array(repeating: "done", count: 8), probes: true,
                            textModel: textModel, decision: FakeDecisionProvider(answers: [:]), asInApp: true)
        await room.replay(pieces, locale: locale)
        return Outcome(done: room.mac.done, typed: room.mac.allTyped, said: await room.said() + room.shown(),
                       asked: room.model.requests.map(WritingByVoiceTests.Model.says).joined(separator: "\n"))
    }

    /// How the pill starts when an application asked for is not installed, in the language of the tests' run.
    private static let notFound = String(SpokenMessages.clarification(.applicationNotFound(name: "\u{1}")).prefix { $0 != "\u{1}" })

    private static func plain(_ text: String) -> String { TextNormalizer.words(TextNormalizer.normalize(text)).joined(separator: " ") }

    /// The words asked to be written word for word, when the second part is that.
    private static func dictated(_ second: String) -> String? {
        for verb in ["escreve ", "digita ", "write ", "type "] where second.lowercased().hasPrefix(verb) {
            let text = String(second.dropFirst(verb.count))
            return text.hasPrefix("um poema") || text.hasPrefix("a poem") ? nil : text
        }
        return nil
    }

    @Test(arguments: languages, [true, false])
    func theSecondPartNeverGoesMissing(_ language: Language, textModel: Bool) async {
        var draw = Draw(state: textModel ? 17 : 71), lost: [String] = [], alone: [String: Outcome] = [:]
        for _ in 0..<250 {
            let heard = Self.drawn(language, &draw)
            let whole = await Self.run(heard.pieces, locale: language.locale, textModel: textModel)
            let only = heard.opening.prefix(1).uppercased() + heard.opening.dropFirst()
            if alone[only] == nil { alone[only] = await Self.run([(500, only)], locale: language.locale, textModel: textModel) }
            let first = alone[only]!
            let reached = Self.plain(whole.asked).contains(Self.plain(heard.second))
            // Every opening drawn is installed: "not found" means a sentence was taken for a name, which tells the person nothing.
            let told = !whole.said.isEmpty && !whole.said.contains { $0.contains(Self.notFound) }
            let isDone: Bool
            if let text = Self.dictated(heard.second) {
                isDone = Self.plain(whole.typed).contains(Self.plain(text))
            } else {
                isDone = whole.done.contains { !first.done.contains($0) }
            }
            let kept = first.done.allSatisfy(whole.done.contains) || Self.plain(whole.asked).contains(Self.plain(heard.opening))
            if !(reached || told || isDone) || !(kept || told) {
                lost.append("\(heard.pieces.map { "\($0.at):\($0.text)" }.joined(separator: " | ")) -> \(whole.done)")
            }
        }
        #expect(lost.isEmpty, "\(lost.count) of 250 lost:\n\(lost.prefix(12).joined(separator: "\n"))")
    }
}
