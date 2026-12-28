import CWinNative
import Foundation
import VersaillesCore

/// What this computer plays, taken out of what a microphone hears, and who said the words left in it: the canceller and the
/// proof of the Mac layer, joined here as its `MusicFilter` joins them there. The blocks come from one thread.
///
/// At rest only the last `VoiceEvidence.secondsAtRest` are kept, for a request said together with the name.
final class PlayedSound: @unchecked Sendable {
    static let block = EchoCanceller.blockSize

    /// Made when something plays for the first time.
    private lazy var room = EchoRoom(EchoCanceller())
    private let evidence = VoiceEvidence()
    /// While something plays.
    private var speech: CleanSpeech?
    private var loudspeaker = 0
    /// Zeros are only silence after a sound.
    private var hasPlayed = false
    /// When each block that is still in it was heard, the oldest first.
    private var inside: [UInt64] = []
    private let lock = NSLock()
    /// The last block heard while another output played.
    private var elsewhereAt: UInt64?
    /// What the sound server says of the usual output, and since when it has said the same.
    private var usual: Int32 = 0
    private var usualSince: UInt64 = 0
    /// Since when this loudspeaker is compared, and the blocks of the last seconds in which the microphone gave anything.
    private var comparedSince: UInt64 = 0
    private var soundAt: [UInt64] = []

    /// Nobody asks about what was heard this many blocks ago when nothing plays any more: 3 s.
    static let forgottenAfter = 188
    /// Guarded by the lock: only the name is waited for, and what was heard has to go.
    private var isAtRest = false, forgets = false
    /// Blocks in a row at rest with nothing playing.
    private var quiet = 0

    /// One block of the microphone, and what comes out for it: itself with nothing playing, and otherwise one of some blocks
    /// before, clean, with the moment it was heard. `reference`, `volume`, `loudspeaker`, `outputs` and `endedAt`:
    /// ``versailles_linux_audio_compared_callback``.
    func take(_ heard: UnsafeBufferPointer<Int16>, reference: (left: [Float], right: [Float])?, volume: Float, loudspeaker: Int,
              outputs: Int32 = 0, endedAt: UInt64) -> (samples: [Float], endedAt: UInt64) {
        forgetWhatIsOver(nothingPlays: loudspeaker == 0)
        let samples = heard.map { Float($0) / 32_768 }
        lock.withLock {
            if outputs & VERSAILLES_LINUX_AUDIO_PLAYS_ELSEWHERE != 0 { elsewhereAt = endedAt }
            let told = outputs & ~VERSAILLES_LINUX_AUDIO_PLAYS_ELSEWHERE
            if told != usual { (usual, usualSince) = (told, endedAt) }
        }
        guard loudspeaker != 0 else {
            return (finish().samples + samples, endedAt)
        }
        if loudspeaker != self.loudspeaker {
            if self.loudspeaker != 0 { room.forget() }
            self.loudspeaker = loudspeaker
            lock.withLock { (comparedSince, soundAt) = (endedAt, []) }
        }
        if samples.contains(where: { abs($0) > Self.quietest }) {
            lock.withLock {
                soundAt.removeAll { $0 + Self.stretch * UInt64(Self.stretchesBefore) < endedAt }
                soundAt.append(endedAt)
            }
        }
        if !hasPlayed, let reference { hasPlayed = reference.left.contains { $0 != 0 } || reference.right.contains { $0 != 0 } }
        let speech = speech ?? CleanSpeech(room: room, rehearses: false, evidence: evidence)
        self.speech = speech
        inside.append(endedAt)
        return out(speech.take(.init(microphone: samples, reference: reference, referenceWorks: hasPlayed, volume: volume)))
    }

    /// What is still in it, when nothing more comes.
    func finish() -> (samples: [Float], endedAt: UInt64) {
        defer { speech = nil }
        return out(speech?.finish() ?? [])
    }

    private func out(_ ready: [CleanSpeech.Ready]) -> (samples: [Float], endedAt: UInt64) {
        guard let last = inside.prefix(ready.count).last else { return ([], 0) }
        inside.removeFirst(ready.count)
        evidence.sent(ready.count, endingAt: Double(last))
        return (ready.flatMap(\.samples), last)
    }

    /// Whether only the name is waited for. The last words of a request are still asked for a moment after it ends. Any thread.
    func rests(_ isAtRest: Bool) {
        lock.withLock { self.isAtRest = isAtRest }
        evidence.keepsAudio(!isAtRest)
    }

    /// What was heard until now goes away. Any thread.
    func forget() {
        evidence.clear()
        lock.withLock { forgets = true }
    }

    /// Only new sound takes the place of the oldest: at rest the last of a film would stay here until something plays again.
    private func forgetWhatIsOver(nothingPlays: Bool) {
        let forgets = lock.withLock { () -> Bool in
            quiet = isAtRest && nothingPlays ? quiet + 1 : 0
            defer { self.forgets = false }
            return self.forgets || quiet == Self.forgottenAfter
        }
        guard forgets else { return }
        evidence.clear()
        // What waits inside was heard before, and its moments would go to the blocks that come next.
        speech = nil
        inside = []
        // Without making one that was never needed.
        if loudspeaker != 0 { room.forgetTheSound() }
    }

    /// Who was heard as each word was, by the sound alone. Nil when it does not tell.
    func voice(at times: [UInt64]?, since began: UInt64? = nil) -> MeasuredVoice? {
        guard let times, !times.isEmpty, let measured = evidence.reading(ofWordsAt: times, since: began).origin.measured else { return nil }
        // Of a sound that comes out later than the canceller follows, what is left is all of it.
        return measured == .silence || evidence.knowsTheDelay(ofWordsAt: times) ? measured : nil
    }

    /// Who said `words`, heard over what this computer plays, by when each was (`Transcript.wordTimes`): first what the sound shows,
    /// and when that is not enough, whether they are the words that were playing, which `read` writes down. The rules are the ones
    /// of `MusicFilter.whoSaid` in the Mac layer, and with `forTheShortcut` of `MusicFilter.peek`. `began`: when the first word did, for a cough in the pause before it is no proof. Nil when
    /// nobody can tell.
    func whoSaid(_ words: String, at times: [UInt64]?, since began: UInt64? = nil, read: ParakeetHearing?, forTheShortcut: Bool = false) async -> MeasuredVoice? {
        guard let times, let first = times.min() else { return nil }
        return proven(await measure(words, at: times, since: began, read: read, forTheShortcut: forTheShortcut), from: first)
    }

    /// `measured`, or nil when it takes the sound for proof of somebody and cannot: the canceller has only the usual output, and
    /// another one played while the words that began at `first` were said, or a little before. Any thread.
    func proven(_ measured: MeasuredVoice?, from first: UInt64) -> MeasuredVoice? {
        let elsewhere = lock.withLock { elsewhereAt }.map { $0 + Self.elsewhereStays >= first } ?? false
        return elsewhere && (measured == .room || measured == .silence) ? nil : measured
    }

    private func measure(_ words: String, at times: [UInt64], since began: UInt64?, read: ParakeetHearing?, forTheShortcut: Bool) async -> MeasuredVoice? {
        if let measured = voice(at: times, since: began) { return measured }
        let reading = evidence.reading(ofWordsAt: times, since: began), knowsTheDelay = evidence.knowsTheDelay(ofWordsAt: times)
        let known = knowsTheDelay ? reading.rhythm : nil
        let found = known == nil ? evidence.delay(ofWordsAt: times) : nil
        let late = knowsTheDelay ? 0 : found?.seconds, rhythm = known ?? found?.rhythm
        let before = late == nil ? PlayedWords.beforeWhenLate : PlayedWords.before
        guard let read, let played = evidence.played(around: times.map { $0 - min($0, UInt64((late ?? 0) * 1e9)) }, lead: before + Self.margin,
                                                     trail: PlayedWords.after, needsTheLead: late == nil),
              let said = try? await read(played.samples) else { return nil }
        let spoken = said.text.isEmpty ? [] : SpokenWord.words(
            of: said.text, times: said.wordMarks.map { played.start + (late ?? 0) + Double($0) / EchoCanceller.sampleRate })
        guard let comparison = PlayedWords.compare(SpokenWord.words(of: words, times: times.map { Double($0) / 1e9 }), played: spoken,
                                                   before: before) else { return nil }
        let delay = knowsTheDelay ? "known" : late.map { String(format: "%.1f", $0) } ?? "unknown"
        WindowsTrace.log("voice: words compared=\(comparison.compared) found=\(comparison.found)/\(comparison.content) delay=\(delay) origin=\(comparison.origin) "
            + "margin=\(reading.margin.map { String(format: "%.1f", $0) } ?? "unknown") rhythm=\(rhythm.map { String(format: "%.2f", $0) } ?? "unknown")")
        switch comparison.origin {
        case .loudspeaker where forTheShortcut && !VoiceEvidence.isSurelyWhatPlayed(
            comparison, margin: reading.margin, rhythm: rhythm, knowsTheDelay: knowsTheDelay): return .mixed
        case .loudspeaker: return .loudspeaker
        case .partly: return .mixed
        case .room:
            // In an output for the ears, words that are not a copy of what played, with nothing of it heard before them, have a
            // likeness to it by chance alone.
            if isForTheEars(since: times.min()!) {
                if let copy = reading.copy, copy >= Self.plainCopy { return .partly }
                if !knowsTheDelay, reading.copy != nil, let found, found.seconds == nil, heardNothing(before: times) { return .room }
            }
            // One word may be the played one written another way ("OK" for "Okay").
            if comparison.compared < 2, !comparison.isOneClearWord, !spoken.isEmpty { return .partly }
            // Asked over what has no words too, unlike on the Mac: this reader wrote nothing of some pieces of a film, whose own
            // words had a rhythm of 0.7 to 0.9 with it. Nobody's over music went above 0.3.
            return VoiceEvidence.isSomebody(rhythm: rhythm, knowsTheDelay: knowsTheDelay, words: comparison.compared) ? .room : .partly
        }
    }

    /// Whether the usual output says it is for the ears, and has been the same one, saying so, since before all that is looked at
    /// for words that began at `first`.
    private func isForTheEars(since first: UInt64) -> Bool {
        let (told, since) = lock.withLock { (usual, usualSince) }
        return told & VERSAILLES_LINUX_AUDIO_FOR_THE_EARS != 0 && since + Self.voiceBefore + Self.stretch <= first
    }

    /// Whether the microphone heard nothing of what played before the words, at any delay, with a second of sound or more there
    /// to hear. It asks more of an output than what it says it is.
    private func heardNothing(before times: [UInt64]) -> Bool {
        guard let first = times.min(), let played = evidence.played(around: times, lead: PlayedWords.beforeWhenLate + Self.margin,
                                                                     trail: PlayedWords.after) else { return false }
        let count = max(0, Int((Double(first) / 1e9 - played.start) * EchoCanceller.sampleRate))
        guard played.samples.prefix(count).count(where: { $0 != 0 }) >= Int(EchoCanceller.sampleRate) else { return false }
        var end = first - min(first, Self.voiceBefore)
        // A microphone that gave nothing all that time did not hear it.
        let (since, sounds) = lock.withLock { (comparedSince, soundAt) }
        let from = end - min(end, Self.stretch * UInt64(Self.stretchesBefore))
        if since + Self.stretch <= end, !sounds.contains(where: { $0 > from && $0 <= end }) { return true }
        var isTold = false
        // As many stretches as ``VoiceEvidence/delay(ofWordsAt:after:)`` looks at in one.
        for _ in 0..<Self.stretchesBefore where end > Self.stretch {
            if let found = evidence.delay(ofWordsAt: [end - Self.stretch, end]) {
                if found.seconds != nil { return false }
                isTold = true
            }
            end -= Self.stretch
        }
        return isTold
    }

    private static let stretch: UInt64 = 3_200_000_000
    private static let stretchesBefore = 3
    private static let elsewhereStays: UInt64 = 3_000_000_000
    /// Half a second of the words this clearly a copy of what played is that, in decibels over chance: somebody's voice over a
    /// video stayed under it 94 times in 100, and a copy heard within 0.3 s was mostly far over it.
    private static let plainCopy: Float = 20
    /// A voice may begin a little before the time of its first word.
    private static let voiceBefore: UInt64 = 300_000_000
    /// Less than this is no sound of anything.
    private static let quietest: Float = 1e-3
    /// Seconds more of what played: a word that starts right at its edge is not understood.
    private static let margin = 0.2
}
