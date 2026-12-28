import CWinNative
import Foundation
import VersaillesCore
import VersaillesProviders
import VersaillesRuntime

// The recognizer of this computer is the one of Windows (`WindowsParakeet`). Here is what it asks of the system, what this app adds to
// each reading, and the forms of it that only some microphones may use.

/// For `WindowsParakeet`, which writes the folder as Windows does. The engine is given the whole place of each file.
func versailles_win_parakeet_load(_ path: String, _ threads: Int32, _ blankPenalty: Float, _ encoder: String) -> UnsafeMutableRawPointer? {
    let folder = URL(fileURLWithPath: path.replacingOccurrences(of: "\\", with: "/"))
    return versailles_linux_parakeet_load(VoiceEngine.sherpa(in: folder), nativePath(folder), threads, blankPenalty)
}

/// Windows opens the model through a small index, for less memory. Here it is opened as it is.
enum VoiceModelIndex {
    static func open(_ path: String, load: (_ encoder: String) -> UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? { load("encoder.int8.onnx") }
}

extension WindowsVoiceModels {
    /// Nothing to forget: `hasValidFiles` reads the files every time here.
    nonisolated static func forgetPassedFiles(in folder: URL) {}
}

typealias ParakeetHearing = @Sendable ([Float]) async throws -> ParakeetReading

enum LinuxParakeet {
    typealias Heard = WindowsParakeet.NativeResult
    typealias Reader = @Sendable (_ handle: UnsafeMutableRawPointer, _ samples: [Float], _ sampleRate: Int32) -> Heard?

    /// One thread: more of them spin for half a second after each reading, and nothing here can tell them not to. Four took 4.9 s of
    /// processor to read 3 s of sound in 0.11 s, and one takes 0.18 s for both. It stays in the memory by choice, or because somebody
    /// may call at any moment (`waits`).
    static func engine(in folder: URL, threads: Int32 = 1, waits: Bool = false, verify: (@Sendable () -> Bool)? = nil, onLoadFailed: (@Sendable () -> Void)? = nil) -> WindowsParakeet {
        WindowsParakeet(folder: folder, threads: threads,
                        keepLoaded: { VoiceModelResidency.keepVoiceModelLoaded() || waits && WakeSettings.load().isActive },
                        // `read` writes them, where it knows which words moved.
                        personalWords: { PersonalWords() }, verify: verify, onLoadFailed: onLoadFailed,
                        hooks: hooks(locale: { WindowsSessionAssembly.speechLocale() }, words: { .load() }))
    }

    /// Fluid Speech Pro takes 1.7 s of processor for the shortest sound: alone, its words came after everybody had stopped waiting for
    /// them (0.7 s), and with four threads it takes 0.55 s.
    static func threads(for model: WindowsVoiceModel) -> Int32 { model.id == WindowsVoiceModel.fluidPro.id ? WindowsParakeet.threadCount() : 1 }

    static func hooks(locale: @escaping @Sendable () -> String, words: @escaping @Sendable () -> PersonalWords,
                      read: @escaping Reader = WindowsParakeet.Hooks.live.read) -> WindowsParakeet.Hooks {
        var hooks = WindowsParakeet.Hooks.live
        hooks.read = { handle, samples, rate in
            let began = Date()
            // The opening is at 16 kHz.
            let opening = rate == 16_000 && !asItIs.withLock { $0.contains(samples) } ? ParakeetOpening.words(in: locale()) : nil
            let heard = opening.map { opening in ParakeetOpening.read(samples, after: opening) { read(handle, $0, rate) } } ?? read(handle, samples, rate)
            WindowsTrace.log("parakeet: read \(samples.count * 1000 / Int(rate)) ms in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            return heard.map { written($0, in: locale(), words: words()) }
        }
        return hooks
    }

    /// In the letters of `locale`, and with the words of the person where they were said.
    static func written(_ heard: Heard, in locale: String, words: PersonalWords) -> Heard {
        var written = heard
        written.text = inLetters(of: locale, heard.text)
        guard !words.isEmpty else { return written }
        let before = written.text.split(whereSeparator: \.isWhitespace)
        // The fixer counts "guarda-chuva" as two words, and the recognizer as one.
        let doubts = heard.wordMinLogProbs.flatMap { doubts in
            doubts.count == before.count ? zip(before, doubts).flatMap { [Float](repeating: $1, count: $0.split { !$0.isLetter && !$0.isNumber }.count) } : nil
        }
        written.text = PersonalWordsSoundFixer.fix(written.text, words: words, wordMinLogProbs: doubts)
        written.wordMarks = marks(heard.wordMarks, of: before, in: written.text.split(whereSeparator: \.isWhitespace))
        // Of words that are not there any more.
        written.wordMinLogProbs = nil
        return written
    }

    /// Two words may have become one, or one two: the new ones take the time of what they replace.
    static func marks(_ marks: [Int], of before: [Substring], in after: [Substring]) -> [Int] {
        guard marks.count == before.count + 1, before.count != after.count else { return marks }
        var gone: Set<Int> = [], new: Set<Int> = []
        for change in after.difference(from: before) {
            switch change {
            case let .remove(offset, _, _): gone.insert(offset)
            case let .insert(offset, _, _): new.insert(offset)
            }
        }
        // What is equal in both, and the end.
        let kept = zip(before.indices.filter { !gone.contains($0) } + [before.count], after.indices.filter { !new.contains($0) } + [after.count])
        var moved: [Int] = [], next = 0
        for (old, new) in kept {
            let (from, to, count) = (marks[next], marks[old], new - moved.count)
            for index in 0..<count { moved.append(from + (to - from) * index / count) }
            moved.append(to)
            next = min(old + 1, before.count)
        }
        return moved
    }

    /// It picks the language by itself, and one short word can come out in the alphabet of another: the name alone, said in
    /// Portuguese, was "Версай" in 7 of 24 readings. The sounds are right, so they are written in the letters of `locale`.
    static func inLetters(of locale: String, _ text: String) -> String {
        guard !["bg", "ru", "uk", "el"].contains(String(locale.prefix(2)).lowercased()),
              text.unicodeScalars.contains(where: { $0.properties.isAlphabetic && $0.value > 0x24F }) else { return text }
        // The transform writes "й" as "j", which is no vowel here.
        return text.replacingOccurrences(of: "й", with: "и").applyingTransform(.toLatin, reverse: false) ?? text
    }

    // MARK: - What this computer plays

    /// The sounds to read alone, with no words before them, while they are read.
    private static let asItIs = OSAllocatedUnfairLock<[[Float]]>(initialState: [])

    /// What this computer plays, to compare it with the words of the microphone. After words in the language of the person it may
    /// write nothing of a video in another one, and no words there would be proof that a person said these.
    static func whatPlayed(_ samples: [Float], by engine: WindowsParakeet) async throws -> ParakeetReading {
        let said = try await engine.read(samples)
        guard said.text.isEmpty else { return said }
        // As it gets to the reader.
        let sound = ParakeetReading.filledToOneSecond(samples)
        asItIs.withLock { $0.append(sound) }
        defer { asItIs.withLock { sounds in _ = sounds.firstIndex(of: sound).map { sounds.remove(at: $0) } } }
        return try await engine.read(samples)
    }
}

/// A sentence alone does not tell the model at once which language it is: "para" came out as "But" or "Yeah" in 11 of 24
/// readings, and the name before a request as "Versa" or "Версай" in 9 to 18. After a few words in the language of the person
/// both came out right in 20 or more, and English stayed English. So it hears those words first, some 80 ms more of work, and
/// what it writes of them is left out.
enum ParakeetOpening {
    /// Longer than this, the sound tells by itself, and nobody waits for it with one word.
    static let longest = 12 * 16_000
    /// Between the two, and how much earlier than its sound a word may be placed.
    private static let silence = 3_200

    static func words(in locale: String) -> [Float] {
        switch locale.prefix(2).lowercased() {
        case "pt": portuguese
        case "en": english
        default: []
        }
    }

    // Made once, in some 20 ms.
    private static let portuguese = said("Tudo bem, obrigado.", "pt-BR"), english = said("All good, thank you.", "en-US")

    private static func said(_ words: String, _ locale: String) -> [Float] {
        var sound: UnsafeMutablePointer<Int16>?, count = 0, rate: Int32 = 0
        guard versailles_win_sapi_synthesize(words, locale, &sound, &count, &rate) == 0, let sound, rate > 0 else { return [] }
        defer { versailles_win_free(sound) }
        return (0..<count * 16_000 / Int(rate)).map { Float(sound[$0 * Int(rate) / 16_000]) / 32_768 }
    }

    /// In an open conversation what comes before the voice may be seconds of the room, or of what the canceller leaves of a film:
    /// slower to read, and the film's words were read with the person's, or nothing at all. Where the voice starts, less half a
    /// second; `quiet`: 30 dB below the loudest there is.
    static func beforeTheVoice(in samples: [Float]) -> Int {
        let window = 320, quiet: Float = 0.03
        let levels = stride(from: 0, to: samples.count, by: window).map { start in
            samples[start..<min(start + window, samples.count)].reduce(0) { $0 + $1 * $1 }
        }
        guard let loudest = levels.max(), let voice = levels.firstIndex(where: { $0 >= loudest * quiet * quiet }) else { return 0 }
        return max(0, voice * window - 8_000)
    }

    static func read(_ samples: [Float], after opening: [Float], by hear: ([Float]) -> LinuxParakeet.Heard?) -> LinuxParakeet.Heard? {
        let before = beforeTheVoice(in: samples)
        var heard = readAll(Array(samples[before...]), after: opening, by: hear)
        let marks = heard?.wordMarks.map { $0 + before } ?? []
        heard?.wordMarks = marks
        return heard
    }

    private static func readAll(_ samples: [Float], after opening: [Float], by hear: ([Float]) -> LinuxParakeet.Heard?) -> LinuxParakeet.Heard? {
        guard !opening.isEmpty, !samples.isEmpty, samples.count < longest else { return hear(samples) }
        let start = opening.count + silence
        guard let heard = hear(opening + [Float](repeating: 0, count: silence) + samples) else { return nil }
        let words = heard.text.split(whereSeparator: \.isWhitespace)
        // It does not say when each was said: they cannot be told apart.
        guard words.isEmpty || heard.wordMarks.count == words.count + 1 else { return hear(samples) }
        let first = zip(words, heard.wordMarks).prefix { $0.1 < start - silence / 2 }.count, isThere = first < words.count
        // The confidence is of the words before it too.
        return LinuxParakeet.Heard(text: words[first...].joined(separator: " "), confidence: nil,
                                   wordMarks: isThere ? heard.wordMarks[first...].map { max(0, $0 - start) } : [],
                                   wordMinLogProbs: isThere ? heard.wordMinLogProbs.map { Array($0.dropFirst(first)) } : nil)
    }
}

extension WindowsParakeet {
    /// Somebody is about to speak: loads out of the way.
    func prepare() { Task { await prepareForListening() } }

    /// The microphone opens at 16 kHz here.
    static func converted(_ chunk: AudioChunk) throws -> [Float] {
        guard chunk.format.encoding == .pcmInt16, chunk.format.channelCount > 0, chunk.format.sampleRate == 16_000 else {
            throw VersaillesError.invalidInput("Parakeet cannot read this audio format")
        }
        return mono([chunk], channels: chunk.format.channelCount)
    }
}

/// For a microphone nobody asked for, as the one left open after a request: what it hears stays on this computer. When it cannot be
/// read, nobody hears.
struct ParakeetOrNobody: ParakeetTranscribing {
    let inference: any ParakeetTranscribing
    func transcribe(_ samples: [Float]) async throws -> (text: String, confidence: Double?) {
        let reading = try await read(samples)
        return (reading.text, reading.confidence)
    }
    func read(_ samples: [Float]) async throws -> ParakeetReading {
        do { return try await inference.read(samples) } catch where !(error is CancellationError) { throw OnlyTheRequestLeaves.nobodyHears }
    }
}

extension WindowsOnDeviceParakeetProvider {
    /// It reads at the pauses too, for the name as for the rest: every 1.5 s alone, as Windows does for the name, fell in the middle
    /// of it, "Versa aí." was written, and the call was dropped (8 synthetic voices, one of 24 calls in Portuguese, 27/12/2026).
    static func onlyHere(_ inference: any ParakeetTranscribing) -> Self { Self(inference: ParakeetOrNobody(inference: inference)) }
}

/// Whichever model is in use when somebody speaks.
struct ParakeetInUse: ParakeetTranscribing {
    let engine: @Sendable () -> WindowsParakeet?
    func transcribe(_ samples: [Float]) async throws -> (text: String, confidence: Double?) {
        let reading = try await read(samples)
        return (reading.text, reading.confidence)
    }
    func read(_ samples: [Float]) async throws -> ParakeetReading {
        guard let engine = engine() else { throw OnlyTheRequestLeaves.nobodyHears }
        return try await engine.read(samples)
    }
}

/// Parakeet for a microphone that may be open for minutes, while a request runs or a question waits: each sentence ends by
/// itself, and what came before it is gone. Never the other recognizer: this sound stays here.
struct ParakeetSentences: OnDeviceSpeechRecognizing {
    let id = ProviderID(rawValue: "windows-parakeet-sentences")
    let kind = ProviderKind.speechToText
    let displayName = "Parakeet (local)"
    let capabilities: Set<Capability> = [.speechToText, .audioInput]
    let inference: any ParakeetTranscribing

    func supportedLocales() async -> [String] { WindowsParakeetProvider.languages.sorted() }

    func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession {
        let provider = WindowsOnDeviceParakeetProvider(inference: inference)
        return ParakeetSentencesSession(try await provider.makeSession(locale: locale, format: format)) {
            try await provider.makeSession(locale: locale, format: format)
        }
    }
}

actor ParakeetSentencesSession: SpeechToTextSession {
    /// After the pause was read, which takes 200 ms of silence: as long as what ends a request.
    static let silence = samples(0.5)
    /// Talk or music with no pause: the reader stops publishing at 30 s.
    static let longest = samples(20)
    /// With no words, all but the last second of this is forgotten without being read again.
    static let wordless = samples(10)
    private static func samples(_ seconds: Double) -> Int { Int(seconds * 16_000) }

    private let open: @Sendable () async throws -> any SpeechToTextSession
    private var sentence: any SpeechToTextSession
    private var reading: Task<Void, Never>?
    private var number = 0
    /// Samples since this sentence began, and since a pause was read in it.
    private var heard = 0, sincePause: Int?
    private var hasWords = false, cancelled = false
    private var lastSecond: [AudioChunk] = []
    private let pair = AsyncThrowingStream<Transcript, Error>.makeStream()
    nonisolated var transcripts: AsyncThrowingStream<Transcript, Error> { pair.stream }
    nonisolated let marksPauses = true
    /// `wordless`, and room to spare.
    nonisolated let forgetsWordlessAudio: Duration? = .seconds(15)

    init(_ first: any SpeechToTextSession, next: @escaping @Sendable () async throws -> any SpeechToTextSession) {
        (sentence, open) = (first, next)
    }

    func append(_ chunk: AudioChunk) async throws {
        guard !cancelled else { throw VersaillesError.invalidInput("Speech session is cancelled") }
        if reading == nil { follow() }
        try await sentence.append(chunk)
        let samples = chunk.data.count / 2 / max(1, chunk.format.channelCount)
        heard += samples
        if let since = sincePause { sincePause = since + samples }
        lastSecond.append(chunk)
        var kept = lastSecond.reduce(0) { $0 + $1.data.count / 2 / max(1, $1.format.channelCount) }
        while let first = lastSecond.first, kept - first.data.count / 2 >= Self.samples(1) { kept -= first.data.count / 2; lastSecond.removeFirst() }
        if sincePause ?? 0 >= Self.silence || hasWords && heard >= Self.longest {
            try await finishInput()
        } else if !hasWords, heard >= Self.wordless {
            let quiet = lastSecond, ended = (sentence, reading)
            try await begin()
            await ended.0.cancel()
            await ended.1?.value
            for chunk in quiet { try await sentence.append(chunk); heard += chunk.data.count / 2 }
        }
    }

    func finishInput() async throws {
        guard !cancelled, heard > 0 else { return }
        let ended = (sentence, reading)
        try await begin()
        try await ended.0.finishInput()
        await ended.0.cancel()
        // Whoever asked finds the final already out.
        await ended.1?.value
    }

    private func begin() async throws {
        sentence = try await open()
        (heard, sincePause, hasWords, lastSecond) = (0, nil, false, [])
        number += 1
        follow()
    }

    private func follow() {
        let number = number, transcripts = sentence.transcripts
        reading = Task {
            do {
                for try await transcript in transcripts { self.publish(transcript, of: number) }
            } catch {
                self.pair.continuation.finish(throwing: error)
            }
        }
    }

    private func publish(_ transcript: Transcript, of sentence: Int) {
        if sentence == number, !transcript.isFinal {
            hasWords = true
            sincePause = transcript.endsSegment ? sincePause ?? 0 : nil
        }
        pair.continuation.yield(transcript)
    }

    func cancel() async {
        guard !cancelled else { return }
        cancelled = true
        await sentence.cancel()
        reading?.cancel()
        pair.continuation.finish()
    }
}
