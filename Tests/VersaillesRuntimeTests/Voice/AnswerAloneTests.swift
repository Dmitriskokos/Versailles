import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesTestSupport
@testable import VersaillesRuntime

/// What counts as an answer while a question waits, by the words alone.
@Suite("Words that answer a question without the name")
struct AnswerAloneTests {
    private static let names = WakePhraseDetector(phrases: ["Versailles"])

    private func answer(_ text: String, aloud: String? = nil, pauses: Set<Int> = []) -> String? {
        let reading = RequestStopSpotter.reading(
            of: text, isFinal: true, names: Self.names, pauses: pauses, question: ExpectedAnswer(aloud: aloud))
        guard case let .answer(answer, isOver: true) = reading else { return nil }
        return answer.words
    }

    @Test("the whole utterance is the answer", arguments: [
        "sim", "Sim.", "pode", "yes", "aprovo", "go ahead", "não apaga não", "não, obrigado",
        "confirmar", "Confirma.", "confirmo", "pode confirmar", "confirm", "Confirm!", "pode mandar", "pode fechar", "pode pagar", "yes, send",
        "cancelar", "Cancela.", "não", "Não.", "cancel", "no",
    ])
    func answers(_ text: String) {
        #expect(answer(text) == text.trimmingCharacters(in: .punctuationCharacters))
        // Nothing asked: only a stop may come out of it.
        if case .answer = RequestStopSpotter.reading(of: text, isFinal: true, names: Self.names) { Issue.record("\(text) with no question") }
    }

    @Test("a yes the recognizer made up, or said before the word, changes nothing", arguments: [
        ("Sim. Confirmar", "Confirmar"), ("yes, confirm", "confirm"), ("ok, pode mandar", "pode mandar"), ("Sim. Sim. Cancelar", "Cancelar"), ("sim, mas não", "sim, mas não"),
    ])
    func afterAYes(_ text: String, words: String) {
        #expect(answer(text) == words)
    }

    @Test("a sentence with more in it answers nothing", arguments: [
        "confirmar presença no evento", "confirma se ele vem", "cancela a reunião de amanhã", "cancel my subscription", "confirm the booking",
        "ok", "claro", "vou confirmar", "ela disse confirmar", "não confirmar", "pode mandar um abraço", "eu acho que não", "tem que confirmar", "please confirm your email",
    ])
    func noAnswer(_ text: String) {
        #expect(answer(text) == nil)
    }

    @Test("a sentence that cancels something else does not stop the request either; cancelling this does")
    func cancellingSomethingElse() {
        func reading(_ text: String, asked: Bool) -> ContinuousCommandSpotter.Reading {
            RequestStopSpotter.reading(of: text, isFinal: true, names: Self.names, question: asked ? ExpectedAnswer() : nil)
        }
        #expect(reading("cancela a reunião de amanhã", asked: true) == .nothing)
        #expect(reading("cancela a reunião de amanhã", asked: false) == .command(.stop), "as before, with no question")
        for text in ["cancela isso", "pare", "para", "stop", "cancel that please", "espera", "deixa pra lá"] {
            #expect(reading(text, asked: true) == .command(.stop), "\(text)")
        }
    }

    @Test("a pause does not turn the end of a sentence into an answer", arguments: [
        ("ela vem amanhã", "confirmar"), ("que filme bom", "pode"), ("ela não disse", "sim"), ("I did not say", "yes"),
        ("eu não vou dizer", "sim"), ("eu não", "confirmo"), ("não é para", "pode apagar"), ("I won't", "approve"),
        ("nunca", "confirma"), ("I did not say", "Versailles yes"), ("eu não disse", "eu confirmo"),
    ])
    func afterASilence(prefix: String, end: String) {
        let text = prefix + " " + end
        for pause in 1...prefix.split(separator: " ").count {
            if let heard = answer(text, pauses: [pause]) {
                #expect(ConfirmationMatcher.classify(heard, expectedTerms: ["apagar"]) != .approve)
            }
        }
        #expect(answer("confirmar presença", pauses: [1]) == nil)
    }

    @Test("hesitation leaves a whole answer intact", arguments: ["hum", "é", "ah", "então", "tá", "well", "uh", "ok"])
    func hesitation(_ word: String) {
        #expect(answer(word + " sim", pauses: [1]) == "sim")
        #expect(answer(word + " approve", pauses: [1]) == "approve")
    }

    @Test("the question read aloud and heard back is not what the person says after it", arguments: [
        ("Clicar no botão “Enviar” em Mail?", "clicar no botão enviar em mail confirmar", "confirmar" as String?),
        ("Clicar no botão “Enviar” em Mail?", "clicar no botão viar em mail confirmar", "confirmar"),
        ("Clicar no botão “Enviar” em Mail?", "clicar no botão enviar em mail", nil),
        ("Clicar no botão “Enviar” em Mail?", "então a gente vai confirmar", nil),
        ("Click the “Send” button in Mail?", "click the send button in mail confirm", "confirm"),
        ("Clicar no botão “Enviar” em Mail?", "clicar no botão enviar em mail não confirmar", nil),
        ("Clicar no botão “Enviar” em Mail?", "não clicar no botão enviar em mail confirmar", nil),
        ("Clicar no botão “Enviar” em Mail?", "clicar no botão enviar em mail ele vai confirmar", nil),
        ("Click the “Send” button in Mail?", "click the send button in mail don't confirm", nil),
        ("Clicar no botão “Enviar” em Mail?", "clicar no botão enviar em meio cancelar", "cancelar"),
    ])
    func overTheQuestion(aloud: String, text: String, words: String?) {
        #expect(answer(text, aloud: aloud) == words)
        #expect(answer(text) == nil, "with nothing read out those are words of somebody")
    }
}

@Suite("The microphone of a question", .timeLimit(.minutes(5)))
struct AnswerListeningTests {
    private final class Bench: @unchecked Sendable {
        let time = ManualTimeSource(), heard = HeardCommands(), listener: StopOnlyListener, audio = FakeAudioInput.openMicrophone()
        let session: ScriptedStopSession
        private let reader: Task<Void, Never>
        /// The host clock when the manual one began.
        static let boot: UInt64 = 1_000_000_000_000

        init(during activity: StopListeningActivity = .question) async throws {
            let recognizer = ScriptedOnDeviceRecognizer(), time = time, heard = heard
            listener = StopOnlyListener(
                audioInput: audio, recognizer: recognizer, names: { WakePhraseDetector(phrases: ["Versailles"]) },
                clock: time.source, hostTime: { Self.host(time.elapsed) })
            let commands = await listener.open(locale: "pt-BR", during: activity)
            reader = Task { for await command in commands { heard.add(command) } }
            session = try #require(await recognizer.sessions.first)
            await expect { await $0.listener.gaveAudioForTesting }
        }

        @discardableResult
        func expect(_ what: Comment? = nil, _ condition: @Sendable (Bench) async -> Bool) async -> Bool {
            let came = await SignalWait.poll(every: .milliseconds(1)) { await condition(self) }
            #expect(came, what)
            return came
        }

        static func host(_ elapsed: Duration) -> UInt64 {
            boot + UInt64(elapsed.components.seconds) * 1_000_000_000 + UInt64(elapsed.components.attoseconds / 1_000_000_000)
        }

        /// False at the first text the listener never weighed.
        @discardableResult
        func say(_ texts: String..., isFinal: Bool = false, wordTimes: [UInt64]? = nil) async -> Bool {
            for text in texts {
                let before = await listener.weighedForTesting
                session.say(text, isFinal: isFinal, wordTimes: wordTimes)
                guard await expect("\(text)", { await $0.listener.weighedForTesting > before }) else { return false }
            }
            return true
        }

        /// Gives the audio and returns once the listener is done with all of it, however busy the machine. It takes one chunk
        /// at a time, so when the empty one after the last reaches the recognizer, what came before was decided.
        func hear(_ chunks: [AudioChunk]) async {
            for chunk in chunks { audio.deliver(chunk) }
            guard let last = chunks.last else { return }
            let end = AudioChunk(format: last.format, data: Data(), hostTimeNanos: last.hostTimeNanos + 1)
            audio.deliver(end)
            await expect("the audio was heard") { $0.session.emptyChunkTaken == end.hostTimeNanos }
        }

        /// Time enough for the last words to be the last ones, and for what they are to come out.
        func settle(expecting count: Int) async {
            time.advance(by: StopOnlyListener.unfinishedStopDelay)
            await audio.goOn(until: listener, reading: session)
            await expect { $0.heard.values.count >= count }
            for _ in 0..<200 { await Task.yield() }
            #expect(heard.values.count == count)
        }

        func close() async {
            await listener.close()
            await reader.value
        }
    }

    @Test("only while a question waits", arguments: [StopListeningActivity.request, .question])
    func onlyWhileAQuestionWaits(activity: StopListeningActivity) async throws {
        let bench = try await Bench(during: activity)
        await bench.say("confirmar")
        await bench.settle(expecting: 0)
        await bench.listener.expectAnswer(ExpectedAnswer())
        bench.time.advance(by: .seconds(2))
        await bench.say("confirmar confirmar")
        await bench.settle(expecting: 1)
        #expect(bench.heard.answers == ["confirmar"])
        await bench.listener.expectAnswer(nil)
        bench.time.advance(by: .seconds(2))
        await bench.say("confirmar confirmar confirmar")
        await bench.settle(expecting: 1)
        await bench.close()
    }

    /// Audio of `milliseconds`, in chunks of 20 ms, on a clock that begins at one second.
    private static func sound(_ loud: Bool, _ milliseconds: Int, from start: Int) -> [AudioChunk] {
        let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
        return stride(from: 0, to: milliseconds, by: 20).map { offset in
            let samples = (0..<320).map { Int16(loud ? ($0 % 40 < 20 ? 8_000 : -8_000) : 0) }
            return AudioChunk(format: format, data: samples.withUnsafeBufferPointer { Data(buffer: $0) },
                              hostTimeNanos: UInt64(1_000 + start + offset + 20) * 1_000_000)
        }
    }

    @Test("0.7 s after the voice ends the final text is asked for, with nothing else to wait for", arguments: [true, false])
    func howLongItWaits(isWrittenInTime: Bool) async throws {
        let bench = try await Bench()
        await bench.listener.expectAnswer(ExpectedAnswer())
        if isWrittenInTime { await bench.say("Confirmar") }
        await bench.hear(Self.sound(false, 400, from: 0) + Self.sound(true, 600, from: 400) + Self.sound(false, 680, from: 1_000))
        #expect(bench.session.finalsAsked == 0, "the person may go on")
        await bench.hear(Self.sound(false, 40, from: 1_680))
        if !isWrittenInTime {
            #expect(bench.session.finalsAsked == 0, "no words yet")
            await bench.say("Confirmar")
            bench.audio.deliver(Self.sound(false, 20, from: 1_720)[0])
        }
        await bench.expect { $0.heard.answers == ["Confirmar"] }
        #expect(bench.session.finalsAsked == 1)
        await bench.close()
    }

    @Test("a noise with no words is forgotten: what is said later is heard to its end")
    func aNoiseBefore() async throws {
        let bench = try await Bench()
        await bench.listener.expectAnswer(ExpectedAnswer())
        await bench.hear(Self.sound(false, 400, from: 0) + Self.sound(true, 300, from: 400) + Self.sound(false, 800, from: 700))
        bench.time.advance(by: .seconds(2))
        await bench.hear(Self.sound(false, 20, from: 1_500))
        await bench.say("confirmar")
        await bench.hear(Self.sound(false, 20, from: 1_520))
        #expect(bench.session.finalsAsked == 0)
        await bench.close()
    }

    @Test("over sound, the end of a sentence cut in two is no answer; after a silence it is", arguments: [false, true])
    func cutInTwo(silence: Bool) async throws {
        let bench = try await Bench()
        await bench.listener.expectAnswer(ExpectedAnswer())
        bench.session.hears("pode mandar que eu vou")
        await bench.say("pode mandar")
        await bench.settle(expecting: 0)
        if silence { bench.time.advance(by: .seconds(2)) }
        await bench.say("confirmar")
        await bench.settle(expecting: silence ? 1 : 0)
        await bench.close()
    }

    /// What `words` are worth to the question when `before` came `gap` milliseconds sooner.
    private static func verdict(
        _ before: String, _ gap: Int, _ words: String, inTwo: Bool, timed: Bool = true, hintAfter: Int? = nil
    ) async throws -> ConfirmationUtteranceClassification? {
        let bench = try await Bench(), id = UUID()
        await bench.listener.expectAnswer(ExpectedAnswer(id: id))
        bench.time.advance(by: .seconds(2))
        let first = before.split(separator: " ").count, start = 2_000, end = start + first * 250
        func at(_ milliseconds: Int) -> UInt64 { Bench.host(.milliseconds(milliseconds)) }
        func now() -> Int { Int(bench.time.elapsed / .milliseconds(1)) }
        let starts = (0..<first).map { at(start + $0 * 250) }
        bench.time.advance(by: .milliseconds(end - now()))
        await bench.say(before, isFinal: inTwo, wordTimes: timed ? starts + [at(end)] : nil)
        // In one text the end of a word is not told, only where the next begins.
        let next = end + gap
        if let hintAfter {
            bench.time.advance(by: .milliseconds(hintAfter))
            await bench.listener.hintWasShown(for: id)
        }
        bench.time.advance(by: .milliseconds(next + 400 - now()))
        let last = (0..<words.split(separator: " ").count).map { at(next + $0 * 100) } + [at(next + 400)]
        await bench.say(inTwo ? words : before + " " + words, isFinal: true, wordTimes: timed ? (inTwo ? [] : starts) + last : nil)
        await bench.close()
        guard case let .answer(answer)? = bench.heard.values.last else { return nil }
        return ConfirmationMatcher.classify(answer.words, expectedTerms: ["apagar"])
    }

    @Test("a yes is the end of what was said just before it, and an answer of its own after a long silence", arguments: [
        ("que filme bom", 10_000, true), ("que filme bom", 6_000, true), ("que filme bom", 3_500, false), ("a gente precisa", 800, false),
        ("eu não disse", 1_200, false), ("eu não disse", 2_500, false), ("eu não disse", 3_500, false), ("eu não disse", 10_000, true),
        ("acho que não", 2_500, false), ("I did not say", 3_500, false), ("I did not say", 10_000, true), ("eu não disse Versailles", 1_200, false),
        ("sim", 1_200, true), ("hum", 1_200, true), ("Versailles", 1_200, true), ("ok", 2_500, true),
    ], [false, true])
    func afterASilence(said: (before: String, gap: Int, approves: Bool), inTwo: Bool) async throws {
        for timed in [true, false] {
            let verdict = try await Self.verdict(said.before, said.gap, "sim", inTwo: inTwo, timed: timed)
            #expect((verdict == .approve) == said.approves, "timed \(timed): \(String(describing: verdict))")
            // The hint comes with it.
            #expect(verdict != nil, "timed \(timed)")
            #expect(try await Self.verdict(said.before, said.gap, "não", inTwo: inTwo, timed: timed) == .reject, "timed \(timed)")
        }
    }

    @Test("where the end of the words before is known the silence is four seconds, and a second more where it is not")
    func theLengthOfTheSilence() async throws {
        #expect(try await Self.verdict("que filme bom", 4_000, "sim", inTwo: true) == .approve)
        #expect(try await Self.verdict("que filme bom", 3_990, "sim", inTwo: true) == .bargeIn)
        for timed in [true, false] { #expect(try await Self.verdict("que filme bom", 4_100, "sim", inTwo: false, timed: timed) == .bargeIn) }
    }

    @Test("a refusal stands however long the silence after it is")
    func aRefusalStands() async throws {
        #expect(try await Self.verdict("não", 10_000, "sim", inTwo: false) == .reject)
    }

    @Test("what was said before the hint is no part of the answer after it, and a yes that was already being said is", arguments: [
        // In one text the last word before may go on for a second.
        ("que filme bom", 2_500, 1_200, true), ("eu não disse", 2_500, 1_200, true), ("eu não disse", 2_500, 2_400, false),
        ("eu não disse", 2_500, 2_600, false), ("eu não disse", 700, 300, false),
    ], [false, true])
    func afterTheHint(said: (before: String, gap: Int, hint: Int, approves: Bool), inTwo: Bool) async throws {
        #expect((try await Self.verdict(said.before, said.gap, "sim", inTwo: inTwo, hintAfter: said.hint) == .approve) == said.approves)
        #expect(try await Self.verdict(said.before, said.gap, "disse sim", inTwo: inTwo, hintAfter: said.hint) != .approve)
    }

    @Test("a sentence cut in many texts is still one, and so is what a microphone that failed was hearing")
    func manyTexts() async throws {
        let bench = try await Bench()
        await bench.listener.expectAnswer(ExpectedAnswer(id: UUID()))
        bench.time.advance(by: .seconds(2))
        for words in ["eu não disse", "hum", "", "sim", "sim"] {
            let now = Bench.host(bench.time.elapsed), count = words.split(separator: " ").count
            bench.time.advance(by: .milliseconds(300))
            await bench.say(words, isFinal: true, wordTimes: (0...count).map { now + UInt64($0) * 50_000_000 })
            bench.time.advance(by: .seconds(1))
        }
        await bench.close()
        #expect(bench.heard.answers.count == 2)
        #expect(!bench.heard.answers.contains { ConfirmationMatcher.classify($0, expectedTerms: []) == .approve })
    }

    @Test("words that go on are no answer, in either language", arguments: [
        ["confirmar", "confirmar presença", "confirmar presença no evento"], ["cancela", "cancela a", "cancela a reunião de amanhã"],
        ["confirm", "confirm the", "confirm the booking"],
    ])
    func wordsThatGoOn(texts: [String]) async throws {
        let bench = try await Bench()
        await bench.listener.expectAnswer(ExpectedAnswer())
        for text in texts {
            await bench.say(text)
            bench.time.advance(by: .milliseconds(300))
        }
        await bench.settle(expecting: 0)
        await bench.close()
    }

    @Test("one answer comes out once, however often it is written again; said again, it is another")
    func once() async throws {
        let bench = try await Bench()
        await bench.listener.expectAnswer(ExpectedAnswer())
        await bench.say("confirmar", "Confirmar", "Confirmar.", "Sim. Confirmar.")
        await bench.settle(expecting: 1)
        // The next question: nothing was said to it.
        await bench.listener.expectAnswer(ExpectedAnswer())
        await bench.settle(expecting: 1)
        await bench.say("Confirmar")
        await bench.settle(expecting: 2)
        await bench.close()
    }

    @Test("an answer waiting for its next word is not given to the question that comes meanwhile")
    func replacedWhileWaiting() async throws {
        let bench = try await Bench()
        await bench.listener.expectAnswer(ExpectedAnswer())
        await bench.say("confirmar")
        await bench.time.waitForSleepers()
        await bench.listener.expectAnswer(ExpectedAnswer(aloud: "Pagar?"))
        await bench.settle(expecting: 0)
        await bench.close()
    }

    @Test("it began when its word was said, or as early as it may have been when nobody knows")
    func whenItBegan() async throws {
        let bench = try await Bench()
        await bench.listener.expectAnswer(ExpectedAnswer())
        bench.time.advance(by: .seconds(10))
        let said = Bench.host(bench.time.elapsed - .milliseconds(400)), now = bench.time.source.now()
        await bench.say("confirmar", wordTimes: [said, said + 300_000_000])
        await bench.settle(expecting: 1)
        guard case let .answer(timed)? = bench.heard.values.last else { return }
        #expect(timed.began == now - .milliseconds(400) - StopOnlyListener.wordStartError)
        #expect(timed.wordTimes == [said, said + 300_000_000] && !timed.isByName)
        await bench.close()

        let untimed = try await Bench()
        await untimed.listener.expectAnswer(ExpectedAnswer())
        let arrival = untimed.time.source.now()
        // Times that are not one for each word, and one for the end, say nothing.
        await untimed.say("pode confirmar", wordTimes: [said, said + 300_000_000])
        await untimed.settle(expecting: 1)
        guard case let .answer(answer)? = untimed.heard.values.last else { return }
        #expect(answer.began == arrival - StopOnlyListener.recognitionDelay && answer.wordTimes == nil)
        await untimed.close()
    }

    @Test("the pause in the time of its first word is no part of it: who said it is also looked for from where the voice began")
    func thePauseBefore() async throws {
        let bench = try await Bench()
        await bench.listener.expectAnswer(ExpectedAnswer())
        await bench.hear(Self.sound(false, 400, from: 0) + Self.sound(true, 600, from: 400))
        await bench.say("pode confirmar", wordTimes: [1_100, 1_700, 2_000].map { $0 * 1_000_000 })
        await bench.settle(expecting: 1)
        guard case let .answer(answer)? = bench.heard.values.last else { return }
        #expect(answer.wordTimes == [1_100, 1_700, 2_000].map { $0 * 1_000_000 } && answer.earliestStart == 1_400_000_000)
        await bench.close()
    }

    @Test("from a recognizer that does not say when, it began with the voice, and a noise before is no voice of its own", arguments: [false, true])
    func whenTheVoiceBegan(afterANoise: Bool) async throws {
        let bench = try await Bench()
        await bench.listener.expectAnswer(ExpectedAnswer())
        await bench.hear(Self.sound(false, 400, from: 0))
        if afterANoise {
            await bench.hear(Self.sound(true, 300, from: 400) + Self.sound(false, 800, from: 700))
            bench.time.advance(by: .seconds(2))
            await bench.hear(Self.sound(false, 400, from: 1_500))
        }
        let start = afterANoise ? 1_900 : 400
        await bench.hear(Self.sound(true, 600, from: start))
        await bench.say("pode confirmar")
        await bench.settle(expecting: 1)
        guard case let .answer(answer)? = bench.heard.values.last else { return }
        #expect(!answer.isGuessed && answer.wordTimes == nil)
        // The audio is stamped from the first second of its own clock.
        let ago = Bench.host(.zero) - UInt64(1_000 + start) * 1_000_000
        #expect(answer.began == bench.time.source.now() - bench.time.elapsed - .nanoseconds(Int64(ago)) - StopOnlyListener.wordStartError)
        await bench.close()
    }

    @Test("whoever was already talking when the listening began, or after words were written, began nobody knows when")
    func aVoiceNobodyHeardBegin() async throws {
        for isWritten in [false, true] {
            let bench = try await Bench()
            await bench.listener.expectAnswer(ExpectedAnswer())
            if isWritten {
                await bench.hear(Self.sound(false, 400, from: 0))
                await bench.say("pode confirmar")
                await bench.hear(Self.sound(true, 600, from: 400))
            } else {
                await bench.hear(Self.sound(true, 600, from: 0))
                await bench.say("pode confirmar")
            }
            await bench.settle(expecting: 1)
            guard case let .answer(answer)? = bench.heard.values.last else { continue }
            #expect(answer.isGuessed, "written=\(isWritten)")
            await bench.close()
        }
    }

    /// A sentence and where it is cut in two: one case each, for the time limit is a case's.
    private struct Cut: Sendable, CustomTestStringConvertible {
        let text: String, after: Int
        var testDescription: String { "\(text), after \(after)" }
        static let sentences = [
            "eu não disse sim", "eu não vou dizer sim", "I did not say yes", "eu não confirmo", "não é para pode apagar",
            "I won't approve", "nunca confirma", "eu vou confirmar", "I did not say Versailles yes",
        ]
        static func of(_ text: String) -> [Cut] { (1..<text.split(separator: " ").count).map { Cut(text: text, after: $0) } }
        static let all = sentences.flatMap(of)
    }

    /// What is heard of `row` said with each of `gaps` at its cut, in every way the words may arrive.
    private static func heard(_ row: Cut, gaps: [Int]) async throws -> [ContinuousVoiceCommand] {
        let text = row.text, cut = row.after
        let parts = text.split(separator: " ")
        let bench = try await Bench()
        bench.time.advance(by: .seconds(20))
        for gap in gaps {
            let first = parts.prefix(cut).joined(separator: " "), last = parts.dropFirst(cut).joined(separator: " ")
            let starts = parts.indices.map { i in 250 * i + (i < cut ? 0 : gap - 250) }
            for partial in [false, true] {
                for split in [false, true] {
                    await bench.listener.expectAnswer(ExpectedAnswer(id: UUID()))
                    let times = (starts + [starts.last! + 400]).map { Bench.host(bench.time.elapsed + .milliseconds(500 + $0)) }
                    bench.time.advance(by: .seconds(6))
                    let prefix = Array(times.prefix(cut)) + [times[cut - 1] + 150_000_000]
                    var came = true
                    if partial { came = await bench.say(first, wordTimes: prefix) }
                    if split, came { came = await bench.say(first, isFinal: true, wordTimes: prefix) }
                    if came { came = await bench.say(split ? last : text, isFinal: true, wordTimes: split ? Array(times.dropFirst(cut)) : times) }
                    // Words still on their way would be taken for the next question's: nothing after this one would tell anything.
                    guard came else {
                        await bench.close()
                        return bench.heard.values
                    }
                }
            }
        }
        await bench.close()
        return bench.heard.values
    }

    @Test("an answer stays with its sentence across partials and finals", .timeLimit(.minutes(1)), arguments: Cut.all)
    private func sameSentence(_ row: Cut) async throws {
        for case let .answer(answer) in try await Self.heard(row, gaps: Array(stride(from: 200, through: 2_500, by: 100)) + [999]) {
            #expect(ConfirmationMatcher.classify(answer.words, expectedTerms: ["apagar"]) != .approve)
        }
    }

    /// The test above holds nothing that is heard of a sentence against it: here, that something of it is.
    @Test("something of each of those sentences is heard", .timeLimit(.minutes(1)), arguments: Cut.sentences)
    func sameSentenceIsHeard(_ text: String) async throws {
        var heard: [ContinuousVoiceCommand] = []
        for row in Cut.of(text) { heard += try await Self.heard(row, gaps: [200, 999, 2_500]) }
        #expect(!heard.isEmpty)
    }
}
