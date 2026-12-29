import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime

/// Not every recognizer says when its words were said. The microphone then says when the voice began.
@Suite("When the words being heard began, by the sound", .timeLimit(.minutes(5)))
struct WordsStartTests {
    private typealias Words = WordsAtThePauseTests

    /// Chunks of 100 ms, each stamped with its end.
    private func chunk(_ at: UInt64) -> AudioChunk { Words.chunk(Words.room, at: at) }
    private func tenths(_ count: UInt64) -> UInt64 { count * 100_000_000 }

    @Test func theFirstVoiceCountsAndWithoutOneTheFirstAudio() {
        var start = WordsStart()
        #expect(start.earliest == nil)
        for at in 3...9 { start.hear(chunk(UInt64(at))) }
        #expect(start.earliest == tenths(2) && start.voice == nil)
        start.voiceBegan(in: tenths(6), lasting: .milliseconds(100))
        start.voiceBegan(in: tenths(8), lasting: .milliseconds(100))
        #expect(start.earliest == tenths(5) && start.voice == tenths(5))
        start.forgetTheVoice()
        #expect(start.earliest == tenths(2), "it was a noise")
    }

    /// The text of what was said may come with the next speech under way.
    @Test func eachSpeechHasItsOwn() {
        var start = WordsStart()
        start.hear(chunk(1))
        start.voiceBegan(in: tenths(5), lasting: .milliseconds(100))
        start.cut(at: tenths(20))
        start.voiceBegan(in: tenths(25), lasting: .milliseconds(100))
        #expect(start.earliest == tenths(4))
        start.end()
        #expect(start.earliest == tenths(24))
        start.cut(at: tenths(40))
        // It had no words, so no text of its own ever came.
        start.nothingCame()
        #expect(start.earliest == tenths(40) && start.voice == nil)
        start.end()
        #expect(start.earliest == tenths(40), "closed by itself, it does not say where the next begins")
    }

    /// Three voices, each 100 ms, then `after`.
    private func threeVoices(_ after: (inout WordsStart) -> Void) -> UInt64? {
        var start = WordsStart()
        for at in [5, 25, 45] as [UInt64] { start.heardAVoice(in: tenths(at), lasting: .milliseconds(100)) }
        after(&start)
        return start.unwritten
    }

    @Test func voicesThatAreNotToldApartStayUntilSomethingAccountsForThem() {
        #expect(threeVoices { _ in } == tenths(4))
        // Texts with no times let go of the two told apart, one each, and of no other.
        #expect(threeVoices { $0.end() } == tenths(24))
        #expect(threeVoices { $0.end(); $0.end(); $0.end(); $0.end() } == tenths(44))
        // The text of a cut is of all that was heard until it.
        #expect(threeVoices { $0.end(); $0.end(); $0.cut(at: tenths(60)); $0.end() } == nil)
        #expect(threeVoices { $0.cut(at: tenths(60)); $0.heardAVoice(in: tenths(65), lasting: .milliseconds(100)); $0.end(); $0.end() }
            == tenths(64))
        // A text that tells when it ended lets go of what it reaches.
        #expect(threeVoices { $0.end(coveredUntil: tenths(50)) } == nil)
        #expect(threeVoices { $0.end(coveredUntil: tenths(30)) } == tenths(44))
        #expect(threeVoices { $0.end(); $0.end(); $0.end(coveredUntil: tenths(30)) } == tenths(44))
        // So does a recognizer that no longer has the sound.
        #expect(threeVoices { $0.forgetTheUnwritten() } == nil)
    }

    @Test func audioNobodyTimedSaysNothing() {
        var start = WordsStart()
        start.hear(chunk(0))
        start.voiceBegan(in: 0, lasting: .milliseconds(100))
        #expect(start.earliest == nil)
    }

    private final class Starts: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [UInt64?] = []
        var all: [UInt64?] { lock.withLock { kept } }
        func add(_ said: Transcript) { if said.isFinal { lock.withLock { kept.append(said.heardSince) } } }
    }

    @Test("every final says when its own voice began")
    func inThePipeline() async throws {
        let starts = Starts(), session = Words.Session()
        let listening = try await Words.Listening(session) { starts.add($0) }
        await listening.say()
        await listening.hear(Words.room, 7)
        #expect(await waitUntil { starts.all == [tenths(6)] })
        await listening.say()
        await listening.hear(Words.room, 7)
        #expect(await waitUntil { starts.all == [tenths(6), tenths(30)] })
        await listening.pipeline.stop()
    }

    /// A voice too low for the level that starts a speech is announced by its words, which come after it.
    @Test("with a voice nobody heard begin, it began with the microphone")
    func aLowVoice() async throws {
        let starts = Starts(), session = Words.Session()
        let listening = try await Words.Listening(session, held: true, configuration: .init(adaptiveNoiseFloorEnabled: false)) { starts.add($0) }
        await listening.hear(Words.room, 6)
        await listening.hear(330, 3)
        session.write("abre")
        await listening.hear(330, until: ["abre"])
        await listening.hear(Words.voice, 3)
        await listening.pipeline.finishUtterance()
        #expect(await waitUntil { starts.all == [0] })
        await listening.pipeline.stop()
    }
}
