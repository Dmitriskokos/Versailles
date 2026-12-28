import VersaillesCore

/// When the words being heard may have begun, at the earliest, by the sound and not by the recognizer, which writes them later: an
/// answer to a question is held to it (`Transcript.heardSince`). On the clock of `AudioChunk.hostTimeNanos`.
struct WordsStart {
    /// A voice that began in the chunk that ended at `by`, and so no sooner than `from`.
    private struct Onset { var from, by: UInt64 }
    /// The voices no text accounts for yet: two, each by when it began, and of any more only when the first did and the last.
    private struct Unwritten {
        var told: [Onset] = []
        var more: Onset?
        var earliest: UInt64? { told.first?.from ?? more?.from }

        /// Voices come in the order they began: once some are not told apart, so are all after them.
        mutating func note(_ voice: Onset) {
            if more == nil, told.count < 2 { told.append(voice) } else { more = Onset(from: more?.from ?? voice.from, by: voice.by) }
        }

        mutating func add(_ later: Unwritten) {
            for voice in later.told { note(voice) }
            if let rest = later.more { more = Onset(from: more?.from ?? rest.from, by: rest.by) }
        }

        /// Those a text reaches that ended at `moment`.
        mutating func drop(begunBy moment: UInt64) {
            told.removeAll { $0.by <= moment }
            if let rest = more, rest.by <= moment { more = nil }
        }
    }
    /// Of one speech: when the voice was heard to begin, and the first audio the recognizer got for it.
    private struct Stretch {
        var audio: UInt64?
        var voice: UInt64?
        var unwritten = Unwritten()
    }
    private var now = Stretch()
    /// What is heard after the recognizer was asked for all of the speech before, whose text is still on its way.
    private var next: Stretch?

    /// Nil when no voice was told from the room.
    var voice: UInt64? { now.voice }
    var earliest: UInt64? { now.voice ?? now.audio }
    /// What a text that tells no times of its words may have begun with, however late it is written.
    var unwritten: UInt64? { now.unwritten.earliest }

    /// The stamp of a chunk is that of its end; none has a zero but the ones nobody timed.
    mutating func hear(_ chunk: AudioChunk) {
        guard now.audio == nil, next == nil, chunk.hostTimeNanos > 0 else { return }
        now.audio = Self.start(of: chunk.hostTimeNanos, lasting: ReplyHeldAudio.duration(of: chunk))
    }

    /// `chunk`: the stamp of the one in which it began. `lasting`: how long the chunks are.
    mutating func voiceBegan(in chunk: UInt64, lasting: Duration) {
        guard chunk > 0 else { return }
        let start = Self.start(of: chunk, lasting: lasting)
        guard var later = next else { return now.voice = now.voice ?? start }
        later.voice = later.voice ?? start
        next = later
    }

    /// Every voice that began, for `unwritten`: none of these is forgotten before a text comes.
    mutating func heardAVoice(in chunk: UInt64, lasting: Duration) {
        guard chunk > 0 else { return }
        let voice = Onset(from: Self.start(of: chunk, lasting: lasting), by: chunk)
        if next == nil { now.unwritten.note(voice) } else { next?.unwritten.note(voice) }
    }

    /// That voice was a noise: nobody wrote a word of it so far.
    mutating func forgetTheVoice() { now.voice = nil }

    /// The recognizer no longer has any of them: no text to come is of theirs.
    mutating func forgetTheUnwritten() {
        now.unwritten = Unwritten()
        next?.unwritten = Unwritten()
    }

    /// The speech cut before gave no text until the next one was over: it had none.
    mutating func nothingCame() { if let next { (now, self.next) = (next, nil) } }

    /// The recognizer is asked for all it heard until `moment`.
    mutating func cut(at moment: UInt64) { next = next ?? Stretch(audio: moment > 0 ? moment : nil) }

    /// Its text came. One that it closed by itself says nothing of where the next begins: no sooner than this one did.
    /// `coveredUntil`: when its last word ended, from a text that tells it.
    mutating func end(coveredUntil: UInt64? = nil) {
        var following = next ?? Stretch(audio: now.audio)
        var left = now.unwritten
        // The text of a cut is of all that was heard until it: of the voices not told apart, none is left.
        if next != nil { left.more = nil }
        if let coveredUntil {
            // It accounts for every voice that had begun by the end of its last word.
            left.drop(begunBy: coveredUntil)
            following.unwritten.drop(begunBy: coveredUntil)
        } else if !left.told.isEmpty {
            // With no times, one text accounts for one voice: the one after it may be of a text still to come.
            left.told.removeFirst()
        }
        left.add(following.unwritten)
        following.unwritten = left
        (now, next) = (following, nil)
    }

    private static func start(of chunk: UInt64, lasting: Duration) -> UInt64 {
        chunk - min(chunk, UInt64(max(0, lasting / .nanoseconds(1))))
    }
}
