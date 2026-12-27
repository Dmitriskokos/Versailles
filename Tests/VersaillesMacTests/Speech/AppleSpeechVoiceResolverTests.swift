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

@Suite("Apple speech voice lookup deadline", .serialized)
struct AppleSpeechVoiceResolverTests {
    @Test("A voice list that never answers falls back to the default voice in about one second")
    func stuckListUsesDefaultVoice() async throws {
        let resolver = AppleSpeechVoiceResolver(listVoices: {
            while true {
                Thread.sleep(forTimeInterval: 60)
            }
        }, notificationCenter: NotificationCenter())
        let synthesizer = FakeSpeechSynthesizer(buffer: try pcmBuffer())
        let provider = AppleTextToSpeechProvider(voiceResolver: resolver, makeSynthesizer: { synthesizer })
        let started = ContinuousClock.now

        let collection = Task { () -> Int in
            var chunks = 0
            for try await _ in provider.synthesize("Olá", voice: nil, locale: "pt-BR") {
                chunks += 1
            }
            return chunks
        }
        let finished = try await race(collection, timeout: .seconds(3))
        let elapsed = started.duration(to: ContinuousClock.now)

        #expect(finished, "speech did not finish within 3 seconds")
        let chunks = try await collection.value
        #expect(chunks > 0)
        #expect(elapsed >= .milliseconds(900))
        #expect(elapsed < .milliseconds(1_800))
        let utterance = try #require(synthesizer.writtenUtterances.first)
        #expect(utterance.voice == nil)
    }

    @Test("Cancelling the consumer while the voice list is stuck finishes immediately")
    func cancelDuringStuckLookup() async throws {
        let resolver = AppleSpeechVoiceResolver(listVoices: {
            while true {
                Thread.sleep(forTimeInterval: 60)
            }
        }, notificationCenter: NotificationCenter())
        let synthesizer = FakeSpeechSynthesizer()
        let provider = AppleTextToSpeechProvider(voiceResolver: resolver, makeSynthesizer: { synthesizer })
        let stream = provider.synthesize("Olá", voice: nil, locale: "pt-BR")
        var iterator = stream.makeAsyncIterator()
        let next = Task {
            try await iterator.next()
        }
        try await Task.sleep(for: .milliseconds(100))
        let started = ContinuousClock.now
        next.cancel()
        let finished = try await race(next, timeout: .seconds(1))
        let elapsed = started.duration(to: ContinuousClock.now)

        #expect(finished, "cancellation did not finish within 1 second")
        let result = try? await next.value
        #expect(result == nil)
        #expect(elapsed < .milliseconds(500))
        #expect(synthesizer.writtenUtterances.isEmpty)
    }

    @Test("A second speech during a stuck lookup still starts")
    func secondSpeechDuringTimeout() async throws {
        let calls = LockedVoiceCalls()
        let resolver = AppleSpeechVoiceResolver(listVoices: {
            calls.increment()
            while true {
                Thread.sleep(forTimeInterval: 60)
            }
        }, notificationCenter: NotificationCenter())
        let firstSynthesizer = FakeSpeechSynthesizer(buffer: try pcmBuffer())
        let secondSynthesizer = FakeSpeechSynthesizer(buffer: try pcmBuffer())
        let synthesizers = LockedSynthesizers([firstSynthesizer, secondSynthesizer])
        let provider = AppleTextToSpeechProvider(voiceResolver: resolver, makeSynthesizer: synthesizers.next)

        let first = Task { try await collect(provider.synthesize("primeira", voice: nil, locale: "pt-BR")) }
        try await Task.sleep(for: .milliseconds(100))
        let second = Task { try await collect(provider.synthesize("segunda", voice: nil, locale: "pt-BR")) }
        let both = Task { try await (first.value, second.value) }
        let finished = try await race(both, timeout: .seconds(3))

        #expect(finished, "both speeches did not finish")
        #expect(calls.value == 1, "concurrent lookups should share one list call, got \(calls.value)")
        #expect(firstSynthesizer.writtenUtterances.count == 1)
        #expect(secondSynthesizer.writtenUtterances.count == 1)
        #expect(firstSynthesizer.writtenUtterances.first?.voice == nil)
        #expect(secondSynthesizer.writtenUtterances.first?.voice == nil)
    }

    @Test("After a timeout, speech is immediate until the stuck call returns and fills the cache")
    func immediateFallbackUntilStuckCallReturns() async throws {
        let gate = VoiceListGate()
        let calls = LockedVoiceCalls()
        let chosen = try #require(AVSpeechSynthesisVoice(language: "pt-BR"))
        let resolver = AppleSpeechVoiceResolver(listVoices: {
            calls.increment()
            gate.wait()
            gate.markReturned()
            return [chosen]
        }, notificationCenter: NotificationCenter())

        let firstStart = ContinuousClock.now
        let first = Task { await resolver.voice(named: nil, locale: "pt-BR") }
        let firstFinished = try await race(first, timeout: .seconds(3))
        let firstElapsed = firstStart.duration(to: ContinuousClock.now)
        #expect(firstFinished)
        #expect(firstElapsed >= .milliseconds(900))
        #expect(firstElapsed < .milliseconds(1_800))
        #expect(await first.value == nil)

        let secondStart = ContinuousClock.now
        let second = await resolver.voice(named: nil, locale: "pt-BR")
        let secondElapsed = secondStart.duration(to: ContinuousClock.now)
        #expect(second == nil)
        #expect(secondElapsed < .milliseconds(100))

        let thirdStart = ContinuousClock.now
        let third = await resolver.voice(named: nil, locale: "pt-BR")
        let thirdElapsed = thirdStart.duration(to: ContinuousClock.now)
        #expect(third == nil)
        #expect(thirdElapsed < .milliseconds(100))
        #expect(calls.value == 1)

        // The system says this on the default center at any moment, on a busy machine in the middle of a test.
        NotificationCenter.default.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)

        gate.open()
        try await waitUntil(timeout: .seconds(2)) { gate.isReturned }
        let fourth = await resolver.voice(named: nil, locale: "pt-BR")
        #expect(fourth?.identifier == chosen.identifier)
        #expect(calls.value == 1)
    }

    @Test("The voice list is cached and invalidated when Apple reports a change")
    func cacheAndNotification() async throws {
        let calls = LockedVoiceCalls()
        let voice = try #require(AVSpeechSynthesisVoice(language: "pt-BR"))
        let center = NotificationCenter()
        let resolver = AppleSpeechVoiceResolver(listVoices: {
            calls.increment()
            return [voice]
        }, notificationCenter: center)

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

private func race<Value: Sendable, Failure: Error>(_ task: Task<Value, Failure>, timeout: Duration) async throws -> Bool {
    try await withThrowingTaskGroup(of: Bool.self) { group in
        group.addTask {
            _ = try await task.value
            return true
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return false
        }
        let result = try await group.next() ?? false
        group.cancelAll()
        task.cancel()
        return result
    }
}

private final class VoiceListGate: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var returned = false

    func wait() {
        semaphore.wait()
    }

    func open() {
        semaphore.signal()
    }

    func markReturned() {
        lock.lock()
        returned = true
        lock.unlock()
    }

    var isReturned: Bool {
        lock.lock(); defer { lock.unlock() }
        return returned
    }
}

private func waitUntil(timeout: Duration, condition: @escaping @Sendable () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while !condition() {
        if ContinuousClock.now >= deadline {
            throw VoiceTestError.timeout
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

private enum VoiceTestError: Error {
    case timeout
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
