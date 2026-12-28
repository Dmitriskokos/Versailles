import Foundation
import Testing
import VersaillesCore
import VersaillesProviders
import VersaillesRuntime
@testable import VersaillesLinux

@Suite struct LinuxParakeetTests {
    static let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)

    static func chunk(_ values: [Int16]) -> AudioChunk {
        AudioChunk(format: format, data: values.withUnsafeBufferPointer { Data(buffer: $0) }, hostTimeNanos: 0)
    }

    private static func heard(_ text: String, marks: [Int] = [], doubts: [Float]? = nil) -> LinuxParakeet.Heard {
        .init(text: text, confidence: 0.9, wordMarks: marks, wordMinLogProbs: doubts)
    }

    @Test func aWordInAnotherAlphabetIsWrittenInOurs() {
        #expect(LinuxParakeet.written(Self.heard("Версай."), in: "pt-BR", words: PersonalWords([])).text == "Versai.")
        #expect(LinuxParakeet.inLetters(of: "pt-BR", "Olá, João – ação") == "Olá, João – ação")
        #expect(LinuxParakeet.inLetters(of: "ru-RU", "Версай") == "Версай")
    }

    /// The moments say who said each word: after a fix, there is still one for each.
    @Test func aWordOfThePersonTakesTheTimeOfWhatItReplaces() {
        let heard = Self.heard("Vai pro git hub agora.", marks: [0, 100, 200, 300, 400, 500], doubts: [-0.01, -0.01, -0.4, -0.3, -0.01])
        let written = LinuxParakeet.written(heard, in: "pt-BR", words: PersonalWords(["GitHub"]))
        #expect(written.text == "Vai pro GitHub agora.")
        #expect(written.wordMarks == [0, 100, 200, 400, 500])
        let same = LinuxParakeet.written(heard, in: "pt-BR", words: PersonalWords(["Supabase"]))
        #expect(same.text == heard.text && same.wordMarks == heard.wordMarks)
    }

    @Test(arguments: [("a b c", "a x y c", [0, 10, 15, 20, 30]), ("a b c", "a c", [0, 20, 30]), ("a b", "x y z", [0, 6, 13, 20]), ("a", "a", [0, 10])])
    func everyWordHasAMoment(before: String, after: String, expected: [Int]) {
        let before = before.split(separator: " "), after = after.split(separator: " ")
        #expect(LinuxParakeet.marks((0...before.count).map { $0 * 10 }, of: before, in: after) == expected)
    }

    @Test func aShortSoundIsReadAfterWordsOfItsLanguageWhichAreLeftOut() throws {
        let opening = [Float](repeating: 0.1, count: 16_000), short = [Float](repeating: 0.2, count: 8_000)
        let read = try #require(ParakeetOpening.read(short, after: opening) { sound in
            #expect(sound.count == 27_200 && sound.first == 0.1 && sound.last == 0.2)
            return Self.heard("Tudo bem. Para tudo.", marks: [1_000, 9_000, 19_900, 23_200, 27_200], doubts: [-1, -2, -3, -4])
        })
        #expect(read.text == "Para tudo." && read.wordMarks == [700, 4_000, 8_000] && read.wordMinLogProbs == [-3, -4])
        #expect(ParakeetOpening.read(short, after: opening) { _ in Self.heard("Tudo bem.", marks: [0, 9_000, 16_000]) }?.text == "")
        #expect(ParakeetOpening.read(short, after: opening) { _ in nil } == nil)
        // Long enough by itself, or with nothing that tells the two apart: it is read alone.
        let long = [Float](repeating: 0.2, count: ParakeetOpening.longest)
        for sound in [long, short] {
            #expect(ParakeetOpening.read(sound, after: opening) { Self.heard($0.count == sound.count ? "alone" : "with it") }?.text == "alone")
        }
    }

    /// In an open conversation: ten seconds of what is left of a film, and then somebody.
    @Test func whatComesLongBeforeTheVoiceIsNotRead() throws {
        let room = [Float](repeating: 0.002, count: 160_000), voice = [Float](repeating: 0.2, count: 16_000)
        let read = try #require(ParakeetOpening.read(room + voice, after: []) { sound in
            #expect(sound.count == 24_000)
            return Self.heard("Abre a janela.", marks: [8_000, 12_000, 14_000, 24_000])
        })
        #expect(read.wordMarks == [160_000, 164_000, 166_000, 176_000])
        // Somebody who speaks low at first is heard from the start.
        #expect(ParakeetOpening.beforeTheVoice(in: voice.map { $0 / 10 } + voice) == 0)
        #expect(ParakeetOpening.beforeTheVoice(in: []) == 0)
    }

    /// No words there would be proof that a person said the ones of the microphone.
    @Test func whatPlayedIsReadAgainAloneWhenNothingWasWritten() async throws {
        let lengths = OSAllocatedUnfairLock<[Int]>(initialState: [])
        let hooks = LinuxParakeet.hooks(locale: { "pt-BR" }, words: { PersonalWords([]) }) { _, samples, _ in
            lengths.withLock { $0.append(samples.count) }
            return Self.heard(samples.count > 16_000 ? "" : "bonjour")
        }
        var native = hooks
        native.load = { _, _, _ in UnsafeMutableRawPointer(bitPattern: 1) }
        native.unload = { _ in }
        let engine = WindowsParakeet(folder: URL(fileURLWithPath: "/nada"), keepLoaded: { true }, hooks: native)
        // The words that go before it are said by eSpeak, which a computer may not have.
        let has = !ParakeetOpening.words(in: "pt-BR").isEmpty
        #expect(try await LinuxParakeet.whatPlayed([Float](repeating: 0.2, count: 8_000), by: engine).text == "bonjour")
        #expect(lengths.withLock { $0.count } == (has ? 2 : 1) && lengths.withLock { $0.last } == 16_000)
    }

    @Test func aRecognizerThatFailsHereSendsNobodyElse() async throws {
        let provider = WindowsOnDeviceParakeetProvider.onlyHere(ParakeetInUse { nil })
        let session = try await provider.makeSession(locale: "pt-BR", format: Self.format)
        try await session.append(Self.chunk([Int16](repeating: 9_000, count: 1_600)))
        await #expect(throws: OnlyTheRequestLeaves.nobodyHears) { try await session.finishInput() }
    }

    @Test(.timeLimit(.minutes(1))) func theNameIsReadAsSoonAsThePersonStops() async throws {
        let session = try await LinuxWakeRecognizer(WindowsOnDeviceParakeetProvider.onlyHere(Readings(["Versailles."])))
            .makeWakeSession(locale: "pt-BR", format: Self.format, contextualPhrases: [])
        for isVoice in [true, true, true, true, true, true, true, false, false, false] { try await session.append(Self.sound(isVoice)) }
        var written = session.transcripts.makeAsyncIterator()
        let first = try #require(try await written.next())
        #expect(first.text == "Versailles." && first.endsSegment && !first.isFinal)
        await session.cancel()
    }

    @Test func theHeavierModelGetsMoreThreads() {
        #expect(LinuxParakeet.threads(for: .parakeet) == 1 && LinuxParakeet.threads(for: .fluidPro) >= 2)
    }

    // MARK: A microphone open for minutes

    /// 100 ms of a voice, or of a quiet room.
    private static func sound(_ isVoice: Bool) -> AudioChunk { chunk([Int16](repeating: isVoice ? 6_000 : 10, count: 1_600)) }

    @Test(.timeLimit(.minutes(1))) func aSentenceEndsByItselfAndTheNextStartsFromNothing() async throws {
        let readings = Readings(["para", "para", "role para cima", "role para cima"])
        let session = try await ParakeetSentences(inference: readings).makeSession(locale: "pt-BR", format: Self.format)
        // A microphone gives 100 ms every 100 ms: here each word is waited for instead.
        var written = session.transcripts.makeAsyncIterator(), heard: [Transcript] = []
        for _ in 1...2 {
            for _ in 0..<5 { try await session.append(Self.sound(true)) }
            for _ in 0..<3 { try await session.append(Self.sound(false)) }
            heard.append(try #require(try await written.next()))
            for _ in 0..<5 { try await session.append(Self.sound(false)) }
            heard.append(try #require(try await written.next()))
        }
        await session.cancel()
        #expect(heard.map(\.text) == ["para", "para", "role para cima", "role para cima"])
        #expect(heard.map(\.isFinal) == [false, true, false, true])
        // Each one has only its own sound, the thirteen pieces of it, and not the ones before. The last quiet of one may fall into the next.
        #expect(await readings.lengths.allSatisfy { $0 < 2 * 13 * 1_600 })
    }

    @Test func silenceIsForgottenWithoutBeingRead() async throws {
        let readings = Readings(["para"])
        let session = try await ParakeetSentences(inference: readings).makeSession(locale: "pt-BR", format: Self.format)
        for _ in 0..<350 { try await session.append(Self.sound(false)) }
        #expect(await readings.count == 0)
        for _ in 0..<5 { try await session.append(Self.sound(true)) }
        try await session.finishInput()
        await session.cancel()
        // Of the 35 s there are at most the last ten.
        #expect(await readings.lengths.allSatisfy { $0 <= 168_000 })
        // Who listens is told no sound older than this is read.
        #expect(try #require(session.forgetsWordlessAudio) * 16_000 > .seconds(168_000))
        #expect(try await session.transcripts.reduce(into: []) { $0.append($1.text) }.last == "para")
    }
}

/// Answers with the next text of a list, and notes how much sound came.
private actor Readings: ParakeetTranscribing {
    private var texts: [String]
    private(set) var lengths: [Int] = []
    var count: Int { lengths.count }
    init(_ texts: [String]) { self.texts = texts }
    func transcribe(_ samples: [Float]) -> (text: String, confidence: Double?) { (read(samples).text, nil) }
    func read(_ samples: [Float]) -> ParakeetReading {
        lengths.append(samples.count)
        return ParakeetReading(text: texts.count > 1 ? texts.removeFirst() : texts.first ?? "")
    }
}
