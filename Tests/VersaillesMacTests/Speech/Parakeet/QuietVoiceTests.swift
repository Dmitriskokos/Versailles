import Foundation
import Testing
import VersaillesCore
#if canImport(VersaillesMac)
@testable import VersaillesMac
#else
@testable import VersaillesWindows
#endif

/// Reads what the test says, and keeps how loud each sound it was given is.
private actor LevelTranscriber: ParakeetTranscribing {
    private(set) var peaks: [Float] = []
    let confidence: Double?
    init(confidence: Double?) { self.confidence = confidence }

    func transcribe(_ samples: [Float]) async throws -> (text: String, confidence: Double?) {
        peaks.append(samples.map(abs).max() ?? 0)
        return ("abre as notas", confidence)
    }
}

/// Reads a second at a time, and keeps how loud each one was.
private final class PieceReader: ParakeetWindowReading, @unchecked Sendable {
    struct Piece { var at: Int, peak: Float, ahead: Bool }
    private struct Kept: Sendable { var peaks: [Float] = [] }

    private let lock = NSLock()
    private var read: [Piece] = [], last: [Float] = [], times = 0
    private let confidence: Double?
    init(confidence: Double? = 0.9) { self.confidence = confidence }

    var reads: Int { lock.withLock { times } }
    var pieces: [Piece] { lock.withLock { read } }
    /// How loud each second behind the last words was.
    var kept: [Float] { lock.withLock { last } }

    private func take(_ samples: some Collection<Float>, at: Int, ahead: Bool, progress: ParakeetProgress) {
        let peak = samples.map(abs).max() ?? 0
        lock.withLock { read.append(Piece(at: at, peak: peak, ahead: ahead)) }
        var kept = progress.kept as? Kept ?? Kept()
        kept.peaks.append(peak)
        progress.kept = kept
    }

    func nextWindow(after progress: ParakeetProgress) -> Range<Int> {
        let start = ((progress.kept as? Kept)?.peaks.count ?? 0) * 16_000
        return start..<start + 16_000
    }

    func readAhead(_ window: [Float], words _: PersonalWords, progress: ParakeetProgress) async throws {
        take(window, at: nextWindow(after: progress).lowerBound, ahead: true, progress: progress)
    }

    func read(_ samples: [Float], words _: PersonalWords, progress: ParakeetProgress) async throws -> ParakeetReading {
        while samples.count > nextWindow(after: progress).upperBound {
            let range = nextWindow(after: progress)
            take(samples[range], at: range.lowerBound, ahead: false, progress: progress)
        }
        let peaks = (progress.kept as? Kept)?.peaks ?? []
        lock.withLock { (last, times) = (peaks, times + 1) }
        return ParakeetReading(text: "abre as notas", confidence: confidence)
    }

    func transcribe(_ samples: [Float]) async throws -> (text: String, confidence: Double?) {
        let reading = try await read(samples, words: PersonalWords(), progress: ParakeetProgress())
        return (reading.text, reading.confidence)
    }
}

@Suite("A voice too low for the model", .timeLimit(.minutes(5)))
struct QuietVoiceTests {
    private static let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmFloat32)

    /// A second of the room, and one of a voice this loud (RMS).
    private static func sound(_ level: Float) -> [Float] {
        [Float](repeating: 0, count: 16_000) + (0..<16_000).map { level * Float(2).squareRoot() * sin(Float($0) * 2 * .pi * 220 / 16_000) }
    }

    private static func tone(_ level: Float, tenths: Int) -> [Float] {
        (0..<1_600 * tenths).map { level * Float(2).squareRoot() * sin(Float($0) * 2 * .pi * 220 / 16_000) }
    }

    private static func session(_ reader: any ParakeetTranscribing, partials: ParakeetPartialPolicy? = nil, raises: Bool = true) -> ParakeetSpeechSession {
        ParakeetSpeechSession(locale: "pt-BR", format: format, providerID: "test", inference: reader, partials: partials, raisesAQuietVoice: raises)
    }

    private static func hear(_ sound: [Float], _ session: ParakeetSpeechSession) async throws {
        try await session.append(AudioChunk(format: format, data: sound.withUnsafeBytes { Data($0) }, hostTimeNanos: 0))
    }

    /// A voice goes on until `isDone`: the session starts nothing before what it reads ended, so what came of that is out by then.
    private static func goesOn(_ level: Float, _ session: ParakeetSpeechSession, until isDone: () async -> Bool) async throws {
        try await waitWhile {
            guard await !isDone() else { return false }
            try await hear(tone(level, tenths: 1), session)
            return true
        }
    }

    private static func ends(_ session: ParakeetSpeechSession) async throws -> [Transcript] {
        try await session.finishInput()
        await session.cancel()
        var heard: [Transcript] = []
        for try await transcript in session.transcripts { heard.append(transcript) }
        return heard
    }

    private static func said(_ sound: [Float], raises: Bool = true, by reader: any ParakeetTranscribing) async throws -> [Transcript] {
        let session = session(reader, raises: raises)
        try await hear(sound, session)
        return try await ends(session)
    }

    private static func final(_ level: Float, raises: Bool, by reader: LevelTranscriber) async throws -> String? {
        try await said(sound(level), raises: raises, by: reader).last?.text
    }

    /// The same with somebody who reads it while it is said, whole or in pieces.
    private static func saidLive(_ level: Float, confidence: Double?, inPieces: Bool) async throws -> [Transcript] {
        let whole = LevelTranscriber(confidence: confidence), pieces = PieceReader(confidence: confidence)
        let session = session(inPieces ? pieces : whole, partials: .standard)
        try await hear(sound(level), session)
        try await goesOn(level, session) { inPieces ? pieces.reads >= 2 : await whole.peaks.count >= 2 }
        return try await ends(session)
    }

    @Test(arguments: [Float(0.0005), 0.003, 0.02])
    func isReadAsLoudAsAnyOther(level: Float) async throws {
        let reader = LevelTranscriber(confidence: 0.9)
        #expect(try await Self.final(level, raises: true, by: reader) == "abre as notas")
        let peak = try #require(await reader.peaks.last)
        #expect(abs(peak - QuietVoice.ordinary * Float(2).squareRoot()) < 0.002)
    }

    @Test(arguments: [Float(0.04), 0.1, 0.3])
    func anOrdinaryVoiceGoesInAsItCame(level: Float) async throws {
        let reader = LevelTranscriber(confidence: 0.1)
        #expect(try await Self.final(level, raises: true, by: reader) == "abre as notas", "nor is it asked how sure the model is")
        #expect(abs(try #require(await reader.peaks.last) - level * Float(2).squareRoot()) < 0.002)
    }

    /// Raised, a cough or a fan may pass for a word: what the model doubts is nobody talking.
    @Test func whatTheModelDoubtsIsNoWord() async throws {
        #expect(try await Self.final(0.003, raises: true, by: LevelTranscriber(confidence: QuietVoice.surest - 0.05)) == "")
        #expect(try await Self.final(0.003, raises: true, by: LevelTranscriber(confidence: nil)) == "", "nor what it does not say how sure it is of")
        #expect(try await Self.final(0.1, raises: true, by: LevelTranscriber(confidence: nil)) == "abre as notas", "an ordinary voice needs no proof")
    }

    /// One click in a low voice: the voice is not made louder than the click has room for.
    @Test(arguments: [(Float(0.02), Float(1), Float(1)), (0.02, 0.5, 1), (0.02, 0.05, 0.05 * QuietVoice.ordinary / 0.02)])
    func nothingGoesPastTheFullScale(level: Float, click: Float, peak: Float) async throws {
        let reader = LevelTranscriber(confidence: 0.9)
        var sound = Self.sound(level)
        sound[100] = click
        _ = try await Self.said(sound, by: reader)
        let heard = try #require(await reader.peaks.last)
        #expect(heard <= 1)
        #expect(abs(heard - peak) < 0.01)
    }

    @Test(arguments: [(Float(0.025), true), (0.1, false)], [false, true])
    func whoeverReadsTheWordsIsTold(_ voice: (level: Float, wasRaised: Bool), inPieces: Bool) async throws {
        let heard = try await Self.saidLive(voice.level, confidence: 0.9, inPieces: inPieces)
        #expect(heard.last?.isFinal == true)
        #expect(heard.contains { !$0.isFinal }, "read while the person speaks too")
        #expect(heard.allSatisfy { $0.wasRaised == voice.wasRaised })
    }

    /// What is acted on early goes through the same sieve as the final.
    @Test(arguments: [nil, QuietVoice.surest - 0.05, 0.9], [false, true])
    func whatIsReadEarlyIsDoubtedAsTheFinalIs(confidence: Double?, inPieces: Bool) async throws {
        let heard = try await Self.saidLive(0.025, confidence: confidence, inPieces: inPieces)
        #expect(heard.contains { !$0.isFinal } == (confidence == 0.9))
        #expect(heard.last?.isFinal == true)
        #expect(heard.last?.text.isEmpty == (confidence != 0.9))
    }

    // MARK: Read in pieces

    /// A policy that reads ahead from the first piece.
    private static let ahead: ParakeetPartialPolicy = {
        var policy = ParakeetPartialPolicy.standard
        policy.maximumAudio = .milliseconds(500)
        return policy
    }()

    @Test func aLowVoiceIsReadLouderInPiecesToo() async throws {
        let reader = PieceReader(), session = Self.session(reader, partials: Self.ahead)
        try await Self.hear([Float](repeating: 0, count: 3_200), session)
        try await Self.goesOn(0.025, session) { reader.pieces.count >= 3 }
        #expect(reader.pieces.allSatisfy { $0.ahead }, "while the person speaks")
        let heard = try await Self.ends(session)
        #expect(heard.last?.wasRaised == true)
        #expect(reader.pieces.allSatisfy { abs($0.peak - QuietVoice.ordinary * Float(2).squareRoot()) < 0.005 })
        #expect(Set(reader.pieces.map(\.at)).count == reader.pieces.count, "each one once")
    }

    /// Louder than it seemed: what was read of it before is read again as it came, and nothing is doubted.
    @Test func aVoiceThatTurnsOutLoudEnoughIsReadAsItCame() async throws {
        let reader = PieceReader(confidence: nil), session = Self.session(reader, partials: Self.ahead)
        try await Self.hear([Float](repeating: 0, count: 3_200), session)
        try await Self.goesOn(0.025, session) { !reader.pieces.isEmpty }
        let early = try #require(reader.pieces.first)
        #expect(early.peak > 0.1, "read louder while it was low")
        try await Self.goesOn(0.1, session) { reader.pieces.filter { $0.at == 0 }.count == 2 }
        let heard = try await Self.ends(session)
        #expect(heard.last?.text == "abre as notas")
        #expect(heard.last?.wasRaised == false)
        let first = try #require(reader.kept.first)
        #expect(abs(first - 0.025 * Float(2).squareRoot()) < 0.002)
    }

    /// Who waits for the name hears the room as it is: a television far away is not brought near.
    @Test func whoDidNotAskForItHearsTheSoundAsItCame() async throws {
        let reader = LevelTranscriber(confidence: 0.1)
        #expect(try await Self.final(0.003, raises: false, by: reader) == "abre as notas")
        #expect(try #require(await reader.peaks.last) < 0.005)
    }

    @Test func silenceIsNotRaised() {
        #expect(QuietVoice.gain([Float](repeating: 0, count: 16_000)) == nil)
        #expect(QuietVoice.gain([]) == nil)
    }
}
