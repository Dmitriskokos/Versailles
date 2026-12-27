import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport
@testable import VersaillesRuntime

/// A yes is a stretch of speech, and all that is asked of it is asked of that stretch: that it began after the question was on the screen,
/// that nothing this computer played was in it, and that nobody refused from its beginning until it counts.
@Suite("One stretch of speech: every yes, however it comes", .timeLimit(.minutes(5)))
struct OneStretchOfSpeechTests {
    private typealias Bench = AnswerToItsOwnQuestionTests.Bench

    /// Where the words come from.
    enum Way: String, CaseIterable { case openMicrophone, byName, shortcut, heldAnswer, listener }
    /// How it is known when they began.
    enum Start: String, CaseIterable {
        case words, microphone, press, nobodyKnows
        /// The shortcut is known by when it went down, even with nothing else, but for a turn whose panel is gone.
        static func known(to way: Way) -> [Start] {
            switch way {
            case .openMicrophone, .byName, .listener: [.words, .microphone, .nobodyKnows]
            case .shortcut: allCases
            case .heldAnswer: [.words, .microphone, .press]
            }
        }
    }
    enum Sound: String, CaseIterable { case none, before, during }
    /// When somebody refused: before the yes began, while it was said, or while it was being weighed.
    enum When: String, CaseIterable { case before, during, after }
    enum Refusal: Equatable, CustomStringConvertible {
        case none, no(When), hesitation(When)
        static let all = [none] + When.allCases.flatMap { [no($0), hesitation($0)] }
        var when: When? { switch self { case .none: nil; case let .no(when), let .hesitation(when): when } }
        /// "Não, deixa eu ver" is no answer, but no yes said with it is sure.
        var words: String { if case .hesitation = self { "não, deixa eu ver" } else { "não" } }
        var description: String { when.map { "\(words) \($0)" } ?? "nobody refuses" }
    }
    enum Outcome: Equatable { case approved, asksAgain(AnswerSetAside), refused }

    struct Row: CustomStringConvertible {
        var way: Way, start: Start, sound: Sound
        var description: String { "\(way.rawValue), start by \(start.rawValue), sound \(sound.rawValue)" }
        static let all = Way.allCases.flatMap { way in
            Start.known(to: way).flatMap { start in Sound.allCases.map { Row(way: way, start: start, sound: $0) } }
        }
    }

    /// What becomes of "pode apagar", to a question about deleting for good that the person asked for.
    static func expected(_ row: Row, _ refusal: Refusal) -> Outcome {
        if case .no = refusal { return .refused }
        if row.start == .nobodyKnows { return .asksAgain(.unknownStart) }
        // A hand on the keys, or the name in a request nobody doubts, says who it is over sound too.
        if row.sound == .during, row.way == .openMicrophone || row.way == .listener { return .asksAgain(.needsTheName) }
        return refusal == .hesitation(.during) || refusal == .hesitation(.after) ? .asksAgain(.refusedToo) : .approved
    }

    @Test("a yes to what cannot be taken back, by where it comes from, how its beginning is known, and the sound", arguments: Row.all)
    func theTable(row: Row) async throws {
        for refusal in Refusal.all {
            // With no sound to measure, the listener weighs nothing: it answers in the same breath.
            if row.way == .listener, row.sound != .during || row.start != .words, refusal.when == .after { continue }
            #expect(try await Self.outcome(of: "pode apagar", to: "Excluir permanentemente", row, refusal) == Self.expected(row, refusal), "\(refusal)")
        }
    }

    /// Sending is done by a yes whose beginning nobody knows, as long as nothing played for longer than any answer takes. The listener has
    /// a guess of its own, from when the words were written.
    @Test("a yes to what can, with nobody knowing when it began, counts the sound of the last seconds", arguments: [Way.openMicrophone, .byName, .listener], Sound.allCases)
    func nobodyKnowsWhen(way: Way, sound: Sound) async throws {
        let outcome = try await Self.outcome(of: "confirmar", to: "Enviar", Row(way: way, start: .nobodyKnows, sound: sound), .none)
        #expect(outcome == (sound == .none || way == .byName || sound == .before && way == .listener ? .approved : .asksAgain(.needsTheName)))
    }

    /// The question before was clicked while the yes to it was said.
    @Test("a yes that began before the question answers another, however its beginning is known", arguments: Way.allCases)
    func beganBeforeTheQuestion(way: Way) async throws {
        for start in Start.known(to: way) where start != .nobodyKnows && !(way == .heldAnswer && start == .press) {
            let bench = Bench(["Enviar", "Excluir permanentemente"])
            let turn = await bench.ask(way == .listener ? .wakePhrase : .shortcut)
            let first = try #require(await bench.coordinator.pendingQuestion)
            bench.time.advance(by: .seconds(2))
            let yes = try await Self.begin("pode apagar", way, start, in: bench)
            bench.time.advance(by: .milliseconds(500))
            await bench.coordinator.resolveConfirmation(id: first, approved: true)
            #expect(await bench.runs(1))
            await bench.asked(2)
            if way == .heldAnswer {
                let second = try #require(await bench.coordinator.pendingQuestion)
                #expect(await bench.coordinator.beginHeldAnswer(for: second) == second)
            }
            bench.time.advance(by: .milliseconds(200))
            if way == .listener { #expect(await waitUntil { await bench.listener.expected?.id == bench.coordinator.pendingQuestion }) }
            await yes.deliver()
            #expect(await waitUntil { await bench.overlay.hints == [Self.line(.saidBeforeTheQuestion, "Excluir permanentemente")] }, "\(start)")
            #expect(await bench.executor.executedSteps.count == 1, "\(start)")
            await bench.end(turn)
        }
    }

    @Test("what is typed is said as it arrives, whatever plays")
    func typed() async throws {
        let bench = Bench(["Excluir permanentemente"])
        let turn = await bench.ask()
        bench.playback.play(true)
        await bench.coordinator.runTurn(transcript: bench.said("pode apagar", .typed, conversation: nil))
        #expect(await bench.runs())
        await bench.end(turn)
    }

    // MARK: A refusal waits for nothing

    enum Reader: CaseIterable { case session, listener, anotherReader }

    /// The one reader of a microphone is busy with the yes, and the "não" is behind it.
    @Test("a no said while a yes is weighed wins at once, whoever reads the microphone", arguments: Reader.allCases, ["não", "cancela", "pare"])
    func theNoBehindTheYes(reader: Reader, words: String) async throws {
        let bench = Bench(["Excluir permanentemente"]), weighing = LoopLatch()
        if reader == .session { await bench.coordinator.start() }
        let turn = await bench.ask(.wakePhrase)
        if reader == .listener { await Self.opens(bench) }
        bench.time.advance(by: .seconds(1))
        bench.playback.play(true)
        await bench.isHeard()
        bench.measuring.value = weighing
        func said(_ words: String) -> Transcript {
            var said = bench.said(words, conversation: nil)
            said.wordTimes = [bench.now, bench.now]
            bench.time.advance(by: .milliseconds(500))
            return said
        }
        let yes = said("pode apagar"), no = said(words)
        var other: Task<Void, Never>?
        switch reader {
        case .session:
            await bench.voice.emit(.transcript(yes))
            #expect(await weighing.waitUntilEntered())
            await bench.voice.emit(.transcript(no))
        case .listener:
            await bench.listener.hearAnswer(yes.text, isByName: false, wordTimes: yes.wordTimes)
            #expect(await weighing.waitUntilEntered())
            if words == "pare" { await bench.listener.hearStop() } else { await bench.listener.hearAnswer(no.text, isByName: false) }
        case .anotherReader:
            let (events, line) = AsyncStream<VoiceEvent>.makeStream(), coordinator = bench.coordinator
            other = Task {
                for await event in events.telling({ await coordinator.heard($0) }) { await coordinator.handleVoiceEvent(event) }
            }
            line.yield(.transcript(yes))
            #expect(await weighing.waitUntilEntered())
            line.yield(.transcript(no))
            line.finish()
        }
        #expect(await waitUntil { await bench.coordinator.pendingQuestion == nil }, "with the yes still being weighed")
        await weighing.open()
        await other?.value
        await turn.value
        #expect(await bench.executor.executedSteps.isEmpty)
        await bench.end(turn)
    }

    @Test("what this Mac itself said refuses nothing, and words first written as a no may be none")
    func aRefusalTakenBack() async throws {
        for isTheLoudspeaker in [true, false] {
            let bench = Bench(["Excluir permanentemente"])
            let turn = await bench.ask()
            bench.time.advance(by: .seconds(1))
            let yes = try await Self.begin("pode apagar", .openMicrophone, .words, in: bench)
            bench.time.advance(by: .milliseconds(500))
            var no = bench.said("não", conversation: nil)
            no.isFinal = false
            await bench.coordinator.heard(no)
            no.isFinal = true
            if isTheLoudspeaker { no.measured = .loudspeaker } else { no.text = "novembro" }
            await bench.coordinator.heard(no)
            await yes.deliver()
            #expect(await bench.runs(), "\(isTheLoudspeaker)")
            await bench.end(turn)
        }
    }

    /// Each refusal stands until its own words are read as something else.
    @Test("what is said after a no takes back nothing of it", arguments: [true, false])
    func anotherTakesBackNothing(isByTheListener: Bool) async throws {
        let bench = Bench(["Excluir permanentemente"])
        let turn = await bench.ask(.wakePhrase)
        let question = try #require(await bench.coordinator.pendingQuestion)
        if isByTheListener { await Self.opens(bench) }
        bench.time.advance(by: .seconds(1))
        let yes = try await Self.begin("pode apagar", isByTheListener ? .listener : .openMicrophone, .words, in: bench)
        bench.time.advance(by: .milliseconds(500))
        if isByTheListener {
            await bench.listener.hearAnswer("não, deixa eu ver", isByName: true)
            await bench.listener.hearAnswer("o de ontem", isByName: true)
        } else {
            await bench.coordinator.heard(bench.said("não, deixa eu ver", conversation: nil))
            var next = bench.said("para", conversation: nil)
            next.isFinal = false
            await bench.coordinator.heard(next)
            next.text = "parabéns"
            next.isFinal = true
            await bench.coordinator.heard(next)
        }
        await yes.deliver()
        #expect(await waitUntil { await bench.overlay.hints == [Self.line(.refusedToo, "Excluir permanentemente")] })
        #expect(await bench.coordinator.isUnanswered(question))
        #expect(await bench.executor.executedSteps.isEmpty)
        await bench.end(turn)
    }

    // MARK: How it is said and answered

    /// Words that began, to be handed over once they were said.
    private struct Said { var deliver: () async -> Void }

    private static func line(_ reason: AnswerSetAside, _ label: String) -> String {
        let isPortuguese = SpokenMessages.isPortuguese()
        return reason.line(saying: label == "Enviar" ? isPortuguese ? "confirmar" : "confirm" : isPortuguese ? "pode apagar" : "yes, delete", name: "Versailles")
    }

    /// The stop-only microphone opens a moment into the request.
    private static func opens(_ bench: Bench) async {
        #expect(await waitUntil {
            bench.time.advance(by: .milliseconds(10))
            return await bench.listener.isOpen
        })
    }

    private static func begin(_ words: String, _ way: Way, _ start: Start, in bench: Bench) async throws -> Said {
        let coordinator = bench.coordinator
        let origin: RequestOrigin = switch way { case .openMicrophone, .listener: .openMicrophone; case .byName: .wakePhrase; default: .shortcut }
        // The panel says silence of its own utterance: the question listens too.
        var said = bench.said(words, origin, conversation: way == .openMicrophone ? .silence : nil)
        switch start {
        case .words: said.wordTimes = [bench.now, bench.now + 300_000_000]
        case .microphone: said.heardSince = bench.now
        case .press, .nobodyKnows: break
        }
        let transcript = said, began = bench.time.source.now() - StopOnlyListener.wordStartError
        switch way {
        case .openMicrophone, .byName: return Said { await coordinator.handleTranscript(transcript) }
        case .shortcut:
            if start != .nobodyKnows { await coordinator.beginPanelSpeech(handsOverPartials: true) }
            return Said { await coordinator.runTurn(transcript: transcript) }
        case .heldAnswer:
            _ = await coordinator.beginHeldAnswer(for: await coordinator.pendingQuestion)
            return Said { if let question = await coordinator.pendingQuestion { _ = await coordinator.answer(transcript, to: question) } }
        case .listener:
            return Said {
                await bench.listener.hearAnswer(words, since: began, isGuessed: start == .nobodyKnows, isByName: false, wordTimes: transcript.wordTimes)
            }
        }
    }

    private static func outcome(of words: String, to label: String, _ row: Row, _ refusal: Refusal) async throws -> Outcome {
        let bench = Bench([label])
        // A capture that misses what plays says that the words were said over nothing.
        bench.measure.value = .silence
        let turn = await bench.ask(row.way == .listener ? .wakePhrase : .shortcut)
        let question = try #require(await bench.coordinator.pendingQuestion)
        if row.way == .listener { await opens(bench) }
        bench.time.advance(by: .seconds(1))
        /// Told as it comes, and handed over in its turn.
        func refuse() async -> Transcript {
            let no = bench.said(refusal.words, conversation: nil)
            await bench.coordinator.heard(no)
            return no
        }
        if refusal.when == .before {
            let no = await refuse()
            if refusal == .no(.before) {
                await bench.coordinator.handleTranscript(no)
                await turn.value
                return await bench.executor.executedSteps.isEmpty ? .refused : .approved
            }
            bench.time.advance(by: .seconds(1))
        }
        if row.sound == .before {
            bench.playback.play(true)
            await bench.isHeard()
            await bench.isQuiet()
            bench.time.advance(by: .milliseconds(400))
        }
        let yes = try await begin(words, row.way, row.start, in: bench)
        bench.time.advance(by: .milliseconds(200))
        if row.sound == .during {
            bench.playback.play(true)
            await bench.isHeard()
            await bench.isQuiet()
        }
        let no = refusal.when == .during ? await refuse() : nil
        bench.time.advance(by: .milliseconds(500))
        if refusal.when == .after {
            let weighing = LoopLatch(), latch = row.way == .listener ? bench.measuring : bench.presence
            latch.value = weighing
            let weighed = Task { await yes.deliver() }
            #expect(await weighing.waitUntilEntered(), "\(row), \(refusal)")
            latch.value = nil
            _ = await refuse()
            if refusal == .no(.after) { #expect(await !bench.coordinator.isUnanswered(question), "\(row): at once") }
            await weighing.open()
            await weighed.value
        } else {
            await yes.deliver()
        }
        if refusal == .no(.during), let no { await bench.coordinator.handleTranscript(no) }
        #expect(await waitUntil {
            let isOver = await bench.coordinator.pendingQuestion == nil, isTold = await !bench.overlay.hints.isEmpty
            return if case .no = refusal { isOver } else { isOver || isTold }
        }, "\(row), \(refusal)")
        let outcome: Outcome
        if await bench.coordinator.pendingQuestion != nil {
            let hints = await bench.overlay.hints
            #expect(await bench.executor.executedSteps.isEmpty)
            outcome = .asksAgain(try #require(AnswerSetAside.allCases.first { hints == [line($0, label)] }, "\(hints)"))
        } else {
            await turn.value
            outcome = await bench.executor.executedSteps.isEmpty ? .refused : .approved
        }
        await bench.end(turn)
        return outcome
    }
}
