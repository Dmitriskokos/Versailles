import Foundation
import Testing
@testable import VersaillesCore

/// A fixed-seed draw of 450 sentences of two orders, each cut at one word: whatever the partial hands over early, the
/// model is never given both it and the final.
@Suite("Two orders: the partial and the final never both go to the model")
struct TwoOrdersDrawTests {
    private static let engine = FastPathEngine(system: .mac)

    /// SplitMix64: the same draw on every machine.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let portuguese = (
        local: ["rola pra baixo", "rola pra cima", "vai pro topo", "próxima aba", "aba anterior", "fecha a aba", "nova aba",
                "volta", "recarrega a página", "aumenta o volume", "abaixa o volume", "muta o som", "pausa o vídeo",
                "próxima música", "tela cheia", "minimiza a janela", "aperta escape", "desfaz"],
        model: ["manda um e-mail pra Ana", "resume a página de vendas", "traduz isso para inglês", "me diz que horas são"],
        joints: [" e ", " e depois ", " aí ", ", "]
    )
    private static let english = (
        local: ["scroll down", "scroll up", "go to the top", "next tab", "previous tab", "close the tab", "new tab",
                "go back", "reload the page", "turn the volume up", "turn the volume down", "mute the sound",
                "pause the video", "next song", "full screen", "minimize the window", "press escape", "undo"],
        model: ["send an email to Ana", "summarize the sales page", "translate this into French", "tell me the time"],
        joints: [" and ", " and then ", " then ", ", "]
    )

    private static func transcript(_ text: String, final: Bool, origin: RequestOrigin) -> Transcript {
        let now = Date(timeIntervalSince1970: 0)
        return Transcript(id: UUID(), text: text, isFinal: final, locale: "pt-BR", startedAt: now, updatedAt: now,
                          providerID: "test", origin: origin)
    }

    /// The requests the session would give to the model, of the partial held still and then of the final.
    private static func givenToTheModel(_ partial: String, _ sentence: String, origin: RequestOrigin) -> [String] {
        var live = LiveSpeechCoordinator(fastPath: engine)
        var requests = live.atRest(transcript(partial, final: false, origin: origin))
        requests += live.ingest(transcript(sentence, final: true, origin: origin))
        return requests.compactMap { request in
            let given: Transcript
            switch request.kind {
            case let .immediate(sent), let .clauseTurn(sent), let .finalTurn(sent): given = sent
            default: return nil
            }
            let read = engine.evaluate(transcript: given, sessionOpen: true, snapshot: nil, lastActionLine: nil)
            return read.route == .planner ? given.text : nil
        }
    }

    @Test func draw() {
        var random = Seeded(state: 956)
        var drawn: Set<String> = [], twice: [String] = []
        while drawn.count < 450 {
            let language = Bool.random(using: &random) ? Self.portuguese : Self.english
            var first = language.local.randomElement(using: &random)!
            var second = (Int.random(in: 0..<3, using: &random) == 0 ? language.model : language.local).randomElement(using: &random)!
            guard first != second else { continue }
            if Bool.random(using: &random) { swap(&first, &second) }
            let wake = Int.random(in: 0..<4, using: &random) == 0 ? "Versailles, " : ""
            let sentence = wake + first + language.joints.randomElement(using: &random)! + second
            guard drawn.insert(sentence).inserted else { continue }
            let words = sentence.split(separator: " ")
            let partial = words.prefix(Int.random(in: 2..<words.count, using: &random)).joined(separator: " ")
            for origin in [RequestOrigin.shortcut, .openMicrophone] {
                let given = Self.givenToTheModel(partial, sentence, origin: origin)
                if given.count > 1 { twice.append("\(partial) | \(sentence) (\(origin)): \(given)") }
            }
        }
        #expect(twice.isEmpty, "\(twice.count) given to the model twice:\n\(twice.joined(separator: "\n"))")
    }
}
