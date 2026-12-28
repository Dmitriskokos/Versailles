import AVFoundation
import Testing
import VersaillesCore
@testable import VersaillesMac

private final class FakeSpeechSynthesizer: AppleSpeechSynthesizing, @unchecked Sendable {
    weak var delegate: AVSpeechSynthesizerDelegate?
    private let lock = NSLock()
    private var utterances: [AVSpeechUtterance] = []
    private let buffer: AVAudioBuffer?

    init(buffer: AVAudioBuffer? = nil) {
        self.buffer = buffer
    }

    func write(_ utterance: AVSpeechUtterance, toBufferCallback: @escaping AVSpeechSynthesizer.BufferCallback) {
        lock.lock()
        utterances.append(utterance)
        let buffer = buffer
        lock.unlock()
        if let buffer {
            toBufferCallback(buffer)
            // A non-PCM buffer is the sentinel path already handled by the provider.
            toBufferCallback(AVAudioBuffer())
        }
    }

    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        true
    }

    var writtenUtterances: [AVSpeechUtterance] {
        lock.lock(); defer { lock.unlock() }
        return utterances
    }
}

private func pcmBuffer() throws -> AVAudioPCMBuffer {
    let format = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1))
    buffer.frameLength = 1
    return buffer
}

/// A voice for the resolver to pick that does not come from the system: the voice service of a Mac has been seen not
/// to answer for more than 90 s. The resolver only reads these three properties.
private final class PortugueseVoice: AVSpeechSynthesisVoice, @unchecked Sendable {
    override var language: String { "pt-BR" }
    override var name: String { "Test" }
    override var identifier: String { "test.voice.pt-BR" }
}

/// Every deadline here is on a clock the test moves: a loaded machine changes how long a test takes, not what it says.
@Suite("Apple speech voice lookup deadline", .serialized)
struct AppleSpeechVoiceResolverTests {
    @Test("A voice list that never answers is waited for one second, then the default voice speaks", .timeLimit(.minutes(1)))
    func stuckListUsesDefaultVoice() async throws {
        let clock = HandClock()
        let gate = VoiceListGate()
        defer { gate.open() }
        let chosen = PortugueseVoice()
        let resolver = AppleSpeechVoiceResolver(listVoices: {
            gate.wait()
            return [chosen]
        }, notificationCenter: NotificationCenter(), clock: clock)
        // No buffer: the first speech is still going when the list answers.
        let speaking = FakeSpeechSynthesizer()
        let next = FakeSpeechSynthesizer(buffer: try pcmBuffer())
        let synthesizers = LockedSynthesizers([speaking, next])
        let provider = AppleTextToSpeechProvider(voiceResolver: resolver, makeSynthesizer: synthesizers.next)

        let first = Task { try await collect(provider.synthesize("Olá", voice: nil, locale: "pt-BR")) }
        try await waitUntil("the deadline is running") { clock.sleepers == 1 }
        clock.move(by: .milliseconds(999))
        #expect(clock.sleepers == 1, "the deadline has not come")
        #expect(speaking.writtenUtterances.isEmpty, "spoke before the deadline")
        clock.move(by: .milliseconds(1))
        try await waitUntil("spoke at the deadline") { !speaking.writtenUtterances.isEmpty }
        #expect(speaking.writtenUtterances.first?.voice == nil)

        gate.open()
        var kept: String?
        try await waitUntil("the late list is kept", { kept == chosen.identifier }, trying: {
            kept = await resolver.voice(named: nil, locale: "pt-BR")?.identifier
        })
        #expect(speaking.writtenUtterances.count == 1, "the speech under way was said again")
        #expect(speaking.writtenUtterances.first?.voice == nil, "the voice changed in the middle")

        try await collect(provider.synthesize("De novo", voice: nil, locale: "pt-BR"))
        #expect(next.writtenUtterances.first?.voice?.identifier == chosen.identifier)
        provider.stopAll()
        try await first.value
    }

    @Test("Cancelling the consumer while the voice list is stuck finishes without the deadline", .timeLimit(.minutes(1)))
    func cancelDuringStuckLookup() async throws {
        let clock = HandClock()
        let gate = VoiceListGate()
        defer { gate.open() }
        let resolver = AppleSpeechVoiceResolver(listVoices: {
            gate.wait()
            return []
        }, notificationCenter: NotificationCenter(), clock: clock)
        let synthesizer = FakeSpeechSynthesizer()
        let provider = AppleTextToSpeechProvider(voiceResolver: resolver, makeSynthesizer: { synthesizer })
        let stream = provider.synthesize("Olá", voice: nil, locale: "pt-BR")
        var iterator = stream.makeAsyncIterator()
        let next = Task {
            try await iterator.next()
        }
        try await waitUntil("the deadline is running") { clock.sleepers == 1 }
        next.cancel()
        // The clock stands still, so only the cancellation can end this.
        let result = try? await next.value
        #expect(result == nil)
        #expect(synthesizer.writtenUtterances.isEmpty)
        clock.move(by: .seconds(1))
    }

    @Test("A second speech during a stuck lookup still starts", .timeLimit(.minutes(1)))
    func secondSpeechDuringTimeout() async throws {
        let clock = HandClock()
        let gate = VoiceListGate()
        defer { gate.open() }
        let calls = LockedVoiceCalls()
        let resolver = AppleSpeechVoiceResolver(listVoices: {
            calls.increment()
            gate.wait()
            return []
        }, notificationCenter: NotificationCenter(), clock: clock)
        let firstSynthesizer = FakeSpeechSynthesizer(buffer: try pcmBuffer())
        let secondSynthesizer = FakeSpeechSynthesizer(buffer: try pcmBuffer())
        let synthesizers = LockedSynthesizers([firstSynthesizer, secondSynthesizer])
        let provider = AppleTextToSpeechProvider(voiceResolver: resolver, makeSynthesizer: synthesizers.next)

        let first = Task { try await collect(provider.synthesize("primeira", voice: nil, locale: "pt-BR")) }
        try await waitUntil("the deadline is running") { clock.sleepers == 1 }
        let second = Task { try await collect(provider.synthesize("segunda", voice: nil, locale: "pt-BR")) }
        // Time for the second to join the wait; arriving after the deadline, it has to start all the same.
        try await Task.sleep(for: .milliseconds(100))
        clock.move(by: .seconds(1))
        try await first.value
        try await second.value

        #expect(calls.value == 1, "concurrent lookups should share one list call, got \(calls.value)")
        #expect(firstSynthesizer.writtenUtterances.count == 1)
        #expect(secondSynthesizer.writtenUtterances.count == 1)
        #expect(firstSynthesizer.writtenUtterances.first?.voice == nil)
        #expect(secondSynthesizer.writtenUtterances.first?.voice == nil)
    }

    @Test("After a timeout, speech is immediate until the stuck call returns and fills the cache", .timeLimit(.minutes(1)))
    func immediateFallbackUntilStuckCallReturns() async throws {
        let clock = HandClock()
        let gate = VoiceListGate()
        defer { gate.open() }
        let calls = LockedVoiceCalls()
        let chosen = PortugueseVoice()
        let resolver = AppleSpeechVoiceResolver(listVoices: {
            calls.increment()
            gate.wait()
            return [chosen]
        }, notificationCenter: NotificationCenter(), clock: clock)

        let first = Task { await resolver.voice(named: nil, locale: "pt-BR") }
        try await waitUntil("the deadline is running") { clock.sleepers == 1 }
        clock.move(by: .seconds(1))
        #expect(await first.value == nil)

        // The clock stands still: an answer that waited for any deadline would never come.
        #expect(await resolver.voice(named: nil, locale: "pt-BR") == nil)
        #expect(await resolver.voice(named: nil, locale: "pt-BR") == nil)
        #expect(clock.sleepers == 0)
        #expect(calls.value == 1)

        // The system says this on the default center at any moment, on a busy machine in the middle of a test.
        NotificationCenter.default.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)

        gate.open()
        // The list comes back before the resolver has kept it: ask until it answers.
        var kept: String?
        try await waitUntil("the late list is kept", { kept == chosen.identifier }, trying: {
            kept = await resolver.voice(named: nil, locale: "pt-BR")?.identifier
        })
        #expect(calls.value == 1)
    }

    @Test("The voice list is cached and invalidated when Apple reports a change")
    func cacheAndNotification() async throws {
        let calls = LockedVoiceCalls()
        let voice = PortugueseVoice()
        let center = NotificationCenter()
        let resolver = AppleSpeechVoiceResolver(listVoices: {
            calls.increment()
            return [voice]
        }, notificationCenter: center, clock: HandClock())

        let first = await resolver.voice(named: nil, locale: "pt-BR")
        let second = await resolver.voice(named: nil, locale: "pt-BR")
        #expect(first?.identifier == voice.identifier)
        #expect(second?.identifier == voice.identifier)
        #expect(calls.value == 1)

        center.post(
            name: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
            object: nil
        )
        let third = await resolver.voice(named: nil, locale: "pt-BR")
        #expect(third?.identifier == voice.identifier)
        #expect(calls.value == 2)
    }
}

private func collect(_ stream: AsyncThrowingStream<AudioChunk, Error>) async throws {
    for try await _ in stream {}
}

private final class VoiceListGate: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)

    func wait() {
        semaphore.wait()
    }

    func open() {
        semaphore.signal()
    }
}

private final class LockedVoiceCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() {
        lock.lock(); count += 1; lock.unlock()
    }
    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }
}

private final class LockedSynthesizers: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [FakeSpeechSynthesizer]
    init(_ values: [FakeSpeechSynthesizer]) {
        self.values = values
    }
    func next() -> any AppleSpeechSynthesizing {
        lock.lock(); defer { lock.unlock() }
        return values.removeFirst()
    }
}
