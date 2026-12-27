import Foundation
import Testing
@testable import VersaillesCore

/// "Aumenta o volume" runs at the first pause, and what is said after it still ends where the whole sentence would.
@Suite struct LiveSpeechVolumeTests {
    private struct Catalog: FastPathApplicationResolving {
        static let names = ["Notas", "Spotify", "Mail"]
        func resolveExactApplication(named name: String) -> FastPathApplication? {
            Self.names.first { TextNormalizer.normalize($0) == TextNormalizer.normalize(name) }.map { FastPathApplication(displayName: $0, bundleID: "com.example.\($0)") }
        }
        func resolveApplication(named name: String) -> FastPathApplication? { resolveExactApplication(named: name) }
    }
    private final class TestClock: @unchecked Sendable { var instant = ContinuousClock.now }

    /// A volume of 0 to 16 keys, and everything else that was asked for.
    private struct Computer: Equatable { var volume: Double = 8, isMuted = false, others: [String] = [] }
    /// At the ends the key moves nothing, and any key gives the sound back.
    private static let beginnings = [Computer(), Computer(volume: 8, isMuted: true), Computer(volume: 16, isMuted: true), Computer(volume: 0, isMuted: true), Computer(volume: 1), Computer(volume: 15)]

    private struct Speech {
        let clock = TestClock(), engine = FastPathEngine(appResolver: Catalog()), locale: String
        var live: LiveSpeechCoordinator, computer = Computer()

        init(_ locale: String, _ computer: Computer = Computer()) {
            let clock = clock
            (self.locale, self.computer) = (locale, computer)
            live = LiveSpeechCoordinator(fastPath: engine, applicationNames: { Catalog.names }, now: { clock.instant })
        }

        private func transcript(_ text: String, final: Bool = false, paused: Bool = false) -> Transcript {
            Transcript(id: UUID(), text: text, isFinal: final, locale: locale, startedAt: Date(), updatedAt: Date(), providerID: "parakeet-local",
                       origin: .shortcut, endsSegment: paused)
        }

        /// The words of the turns left for the end.
        var finals: [String] = []
        /// How the volume was before each turn that ran early.
        private var before: [UUID: Computer] = [:]
        /// A stop drops what was asked for with it, as the queue does.
        private mutating func run(_ requests: [LiveSpeechRequest]) {
            let stop = requests.lastIndex { if case .stop = $0.kind { true } else { false } } ?? -1
            for request in requests[(stop + 1)...] {
                guard case let .immediate(order) = request.kind else {
                    if case let .takeBack(turn) = request.kind, let was = before[turn] { (computer.volume, computer.isMuted) = (was.volume, was.isMuted) }
                    if case let .clauseTurn(order) = request.kind { ask(order.text) } else if case let .finalTurn(order) = request.kind {
                        finals.append(order.text)
                        ask(order.text)
                    }
                    continue
                }
                before[order.id] = computer
                ask(order.text)
            }
        }

        private mutating func ask(_ text: String) {
            // "Para 50 e abre o Notas" goes whole to the session, which tells the two apart.
            for joint in [" e ", " and "] where !Set(LiveSpeechTokens(text).words).isDisjoint(with: ["volume", "som"]) {
                if let cut = text.range(of: joint) {
                    ask(String(text[..<cut.lowerBound]))
                    return ask(String(text[cut.upperBound...]))
                }
            }
            let decision = engine.evaluate(transcript: transcript(text, final: true), sessionOpen: true, snapshot: nil, lastActionLine: nil)
            if case let .volume(steps)? = decision.intent {
                (computer.volume, computer.isMuted) = (min(16, max(0, computer.volume + Double(steps))), false)
                return
            }
            if case let .press(combo)? = decision.actions.first, case let .volume(percent)? = combo.systemSetting, decision.actions.count == 1 {
                (computer.volume, computer.isMuted) = (Double(percent) * 16 / 100, percent > 0 ? false : computer.isMuted)
                return
            }
            let words = LiveSpeechTokens(text).words.drop { LiveSpeechSegmenter.connectors.contains($0) }
            computer.others.append(words.joined(separator: " "))
        }

        mutating func pause(after text: String) {
            run(live.ingest(transcript(text, paused: true)) + live.poll())
            clock.instant += .milliseconds(400)
        }
        mutating func goOn(_ text: String) {
            run(live.ingest(transcript(text)))
            clock.instant += LiveSpeechSegmenter.stabilityDelay
            run(live.poll())
        }
        mutating func rest(_ text: String) {
            goOn(text)
            clock.instant += LiveSpeechSegmenter.pauseDelay
            run(live.poll())
        }
        mutating func end(_ text: String) { run(live.ingest(transcript(text, final: true))) }
    }

    private static let portuguese = [
        "para 50", "pra 30 por cento", "para zero", "para 0", "para 50 e abre o Notas", "em 10", "em 10 por cento", "em 20 por cento", "10 por cento", "um pouco",
        "só um pouco", "um pouquinho", "bastante", "mais", "mais um pouco", "do vídeo", "do computador", "do Spotify", "da televisão", "por favor", "agora", "não", "no máximo",
        "até o máximo", "e pausa a música", "e abre o Notas", "abre o Notas", "cancela", "deixa pra lá", "do alarme e abre o Notas", "um pouco e abre o Notas",
        "quando eu chegar", "daqui a dez minutos", "de novo",
    ]
    private static let english = [
        "to 50", "to 30 percent", "to 50 and open Notas", "by 10 percent", "by 20 percent", "a bit", "a little", "a lot", "of the video", "on Spotify", "please", "now",
        "and pause the music", "and open Notas", "cancel", "never mind", "in ten minutes", "a bit and open Notas",
    ]
    static let sentences: [(half: String, rest: String, locale: String)] =
        ["Aumenta o volume", "Abaixa o volume", "Diminui o som", "Aumenta um pouco o volume", "Abaixa bastante o som"].flatMap { half in portuguese.map { (half, $0, "pt-BR") } }
        + ["Turn up the volume", "Turn the volume down", "Volume up", "Lower the volume"].flatMap { half in english.map { (half, $0, "en-US") } }

    @Test(arguments: ["Aumenta o volume", "Abaixa o volume", "Diminui o som", "Aumenta um pouco o volume", "Abaixa o som do vídeo", "Turn up the volume", "Turn the volume down", "Volume up"])
    func theFirstPauseIsEnough(_ said: String) {
        var speech = Speech(said.contains("olume ") && said.first == "T" || said.hasPrefix("V") ? "en-US" : "pt-BR")
        speech.pause(after: said)
        #expect(speech.computer.volume != 8)
        let there = speech.computer
        speech.end(said + ".")
        #expect(speech.computer == there, "once only")
    }

    @Test(arguments: ["Aumenta o volume do", "Aumenta o volume em 10", "Aumenta o volume em", "Tira o som", "Aumenta"])
    func theseStillWait(_ said: String) {
        var speech = Speech("pt-BR")
        speech.pause(after: said)
        #expect(speech.computer == Computer())
    }

    /// With the pause, and without it, the computer ends the same.
    @Test(arguments: sentences, [" ", ", ", ". "])
    func whatComesAfterEndsAsTheWholeSentence(_ said: (half: String, rest: String, locale: String), joint: String) {
        let whole = said.half + joint + said.rest
        for beginning in Self.beginnings {
            var today = Speech(said.locale, beginning)
            today.goOn(whole)
            today.end(whole + ".")
            var read = Speech(said.locale, beginning)
            read.pause(after: said.half)
            #expect(read.computer != beginning, "it did not run early: \(whole)")
            read.goOn(whole)
            read.end(whole + ".")
            #expect(read.computer == today.computer, "\(whole), from \(beginning)")
            // The final comes with no partial of the rest.
            var short = Speech(said.locale, beginning)
            short.pause(after: said.half)
            short.end(whole + ".")
            #expect(short.computer == today.computer, "no partial: \(whole), from \(beginning)")
        }
    }

    /// "E o brilho" says nothing without the verb before it. `rest`: what the end of the sentence asks for, whole or not.
    @Test(arguments: [
        ("Aumenta o volume", "e o brilho", true), ("Aumenta o volume", "e 20%", true), ("Abaixa o som", "e o brilho pela metade", true),
        ("Turn up the volume", "and the brightness", true), ("Aumenta o volume", "e não o brilho", true),
        ("Aumenta o volume", "e minimiza a janela", false), ("Aumenta o volume", "e clica em entrar", false), ("Aumenta o volume", "e depois minimiza a janela", false),
        ("Turn up the volume", "and minimize the window", false), ("Aumenta o volume", "e abre o Notas", false),
    ])
    func whatNeedsTheVerbTakesTheWholeSentence(_ said: (half: String, rest: String, isWhole: Bool)) {
        for hearsTheRest in [true, false] {
            let whole = said.half + " " + said.rest
            var speech = Speech(said.half.hasPrefix("Turn") ? "en-US" : "pt-BR")
            speech.pause(after: said.half)
            guard speech.computer.volume != 8 else { continue }
            if hearsTheRest {
                for end in whole.indices where end > said.half.endIndex && whole[end] == " " { speech.goOn(String(whole[..<end])) }
                speech.goOn(whole)
            }
            speech.end(whole + ".")
            #expect(speech.finals.allSatisfy { ($0 == whole + ".") == said.isWhole }, "\(speech.finals)")
            #expect(!said.isWhole || speech.finals.count == 1)
        }
    }

    /// The model wrote "baixa o volume" at the pause, and "Abaixa o volume? Não." at the end.
    @Test(arguments: [("baixa", "Abaixa"), ("Aumenta", "Aumente"), ("Abaixa", "Abaixe")], portuguese)
    func aVerbWrittenAnotherWayInTheFinalIsTheSameStep(_ verb: (atThePause: String, final: String), rest: String) {
        for joint in [" ", ", ", ". ", "? "] {
            let whole = verb.final + " o volume" + joint + rest
            var today = Speech("pt-BR")
            today.goOn(whole)
            today.end(whole + ".")
            var early = Speech("pt-BR")
            early.pause(after: verb.atThePause + " o volume")
            #expect(early.computer.volume != 8)
            early.end(whole + ".")
            #expect(early.computer == today.computer, "\(whole)")
        }
    }

    @Test func theFinalMayWriteItWithOtherWords() {
        for (final, volume) in [("Aumente o volume para 50.", 8.0), ("Abaixa o volume.", 6), ("Aumente o volume.", 10)] {
            var speech = Speech("pt-BR")
            speech.pause(after: "Aumenta o volume")
            speech.end(final)
            #expect(speech.computer == Computer(volume: volume), "\(final)")
        }
    }

    @Test func theWayBackNamesTheTurnItUndoes() throws {
        var live = LiveSpeechCoordinator(fastPath: FastPathEngine())
        func heard(_ text: String) -> Transcript {
            Transcript(id: UUID(), text: text, isFinal: false, locale: "pt-BR", startedAt: Date(), updatedAt: Date(), providerID: "parakeet-local", origin: .shortcut, endsSegment: true)
        }
        let step = try #require((live.ingest(heard("Aumenta o volume")) + live.poll()).first)
        guard case let .immediate(ran) = step.kind else { return #expect(Bool(false)) }
        var end = heard("Aumenta o volume, cancela.")
        end.isFinal = true
        let after = live.ingest(end)
        #expect(after.dropFirst().first?.kind == .takeBack(ran.id))
        guard case .stop? = after.first?.kind else { return #expect(Bool(false), "the stop goes first") }
    }
}
