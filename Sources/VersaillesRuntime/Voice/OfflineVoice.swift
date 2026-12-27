import Foundation
import VersaillesCore
import VersaillesProviders

/// Whether the network the voice in the cloud needs is gone. Once seen gone it is said gone for ``hold``: a network
/// that comes and goes would otherwise change the voice at every sentence. Looks only when asked.
public actor NetworkLoss {
    public static let hold: Duration = .seconds(10)

    private let isUp: @Sendable () async -> Bool
    private let clock: any WakeClock
    private var seenGone: ContinuousClock.Instant?

    /// `isUp`: what the system says. Where nothing tells, only a request that did not get there does (``failed()``).
    public init(isUp: @escaping @Sendable () async -> Bool = { true }, clock: any WakeClock = ContinuousWakeClock()) {
        self.isUp = isUp
        self.clock = clock
    }

    public func isGone() async -> Bool {
        if !(await isUp()) { failed(); return true }
        return seenGone.map { clock.now - $0 < Self.hold } ?? false
    }

    /// A request to the cloud did not get there.
    public func failed() { seenGone = clock.now }
}

/// The recognizer in the cloud with the one of this computer behind it, for when the network goes away with the
/// microphone open.
///
/// Each sentence is read whole by one of the two. The cloud gets it only at its end, which is when it would upload it
/// anyway, so what was recorded is still here when the cloud is out of reach. Each reading has a session of its own, so
/// nothing of one given up on is written later.
public struct OfflineSpeechToText: SpeechToTextProvider, SpeechPrewarming {
    /// Nil: nothing on this computer can hear.
    public typealias Here = @Sendable () async -> (any SpeechToTextProvider)?

    /// How long the cloud may show no sign of life before this computer, when it can, reads the sentence.
    public static let patience: Duration = .seconds(4)

    private let cloud: any SpeechToTextProvider
    public let here: Here
    private let network: NetworkLoss
    private let wait: @Sendable () async throws -> Void

    /// `wait`: returns once ``patience`` went by.
    public init(_ cloud: any SpeechToTextProvider, here: @escaping Here, network: NetworkLoss,
                wait: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: OfflineSpeechToText.patience) }) {
        self.cloud = cloud
        self.here = here
        self.network = network
        self.wait = wait
    }

    /// What ends the listening when the cloud is out of reach and nothing here can hear.
    public static var nobodyHears: VersaillesError {
        .unsupported(appText(
            "Não consegui falar com a voz na nuvem, e não há voz neste computador. Confira a internet ou escolha outra voz.",
            "I couldn't reach the cloud voice, and there's no voice on this computer. Check your connection or pick another voice."))
    }

    /// The sentence to show for `error`, if it is ``nobodyHears``.
    public static func warning(for error: any Error) -> String? {
        guard case let .unsupported(sentence) = nobodyHears, (error as? VersaillesError) == nobodyHears else { return nil }
        return sentence
    }

    public var id: ProviderID { cloud.id }
    public var kind: ProviderKind { cloud.kind }
    public var displayName: String { cloud.displayName }
    public var capabilities: Set<Capability> { cloud.capabilities }
    public func supportedLocales() async -> [String] { await cloud.supportedLocales() }

    public func prepareForListening(locale: String) async {
        guard await network.isGone() else { return }
        await (await here() as? any SpeechPrewarming)?.prepareForListening(locale: locale)
    }

    public func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession {
        OfflineSpeechSession(cloud, locale: locale, format: format, here: here, network: network, wait: wait)
    }
}

private actor OfflineSpeechSession: SpeechToTextSession {
    private enum Heard: Sendable { case words([Transcript]), failed(any Error), silence }

    nonisolated let transcripts: AsyncThrowingStream<Transcript, Error>
    private nonisolated let published: AsyncThrowingStream<Transcript, Error>.Continuation
    private let cloud: any SpeechToTextProvider
    private let locale: String
    private let format: AudioFormat
    private let here: OfflineSpeechToText.Here
    private let network: NetworkLoss
    private let wait: @Sendable () async throws -> Void
    private var sentence: [AudioChunk] = []
    private var startedAt = Date()
    private var isClosed = false

    init(_ cloud: any SpeechToTextProvider, locale: String, format: AudioFormat, here: @escaping OfflineSpeechToText.Here,
         network: NetworkLoss, wait: @escaping @Sendable () async throws -> Void) {
        (transcripts, published) = AsyncThrowingStream.makeStream()
        self.cloud = cloud
        self.locale = locale
        self.format = format
        self.here = here
        self.network = network
        self.wait = wait
    }

    func append(_ chunk: AudioChunk) async throws {
        guard !isClosed else { throw VersaillesError.invalidInput("Speech session is cancelled") }
        if sentence.isEmpty { startedAt = Date() }
        sentence.append(chunk)
    }

    func finishInput() async throws {
        let said = sentence, began = startedAt
        sentence = []
        guard !said.isEmpty, !isClosed else { return }
        let gone = await network.isGone()
        let local = await here()
        var failedHere: (any Error)?
        if gone, let local {
            do { return publish(try await readHere(local, said), since: began) } catch { failedHere = error }
        }
        // With nothing here the cloud is still asked: a server on this network needs no internet.
        do {
            if let words = try await readInCloud(said, mayGiveWay: !gone && local != nil) {
                return publish(words, since: began)
            }
        } catch VersaillesError.network where !Task.isCancelled && !isClosed {}
        // The cloud did not get there, or showed no sign of life.
        await network.failed()
        if let failedHere { throw failedHere }
        guard let local else { throw OfflineSpeechToText.nobodyHears }
        publish(try await readHere(local, said), since: began)
    }

    /// In one piece: a recognizer that takes sound as it is said may drop what comes all at once.
    private func readHere(_ local: any SpeechToTextProvider, _ said: [AudioChunk]) async throws -> [Transcript] {
        let whole = AudioChunk(format: said[0].format, data: said.reduce(into: Data()) { $0 += $1.data },
                               hostTimeNanos: said[said.count - 1].hostTimeNanos)
        return try await Self.read(local, [whole], locale: locale, format: format)
    }

    private static func read(_ provider: any SpeechToTextProvider, _ said: [AudioChunk], locale: String,
                             format: AudioFormat) async throws -> [Transcript] {
        let session = try await provider.makeSession(locale: locale, format: format)
        do {
            for chunk in said { try await session.append(chunk) }
            try await session.finishInput()
        } catch {
            await session.cancel()
            throw error
        }
        await session.cancel()
        var words: [Transcript] = []
        for try await transcript in session.transcripts { words.append(transcript) }
        return words
    }

    /// What the cloud wrote. Nil when, `mayGiveWay`, it showed no sign of life in the time it has: neither the words nor
    /// an answer to being asked whether it is there.
    private func readInCloud(_ said: [AudioChunk], mayGiveWay: Bool) async throws -> [Transcript]? {
        let (heard, tell) = AsyncStream<Heard>.makeStream()
        let reading = Task { [cloud, locale, format] in
            do { tell.yield(.words(try await Self.read(cloud, said, locale: locale, format: format))) }
            catch { tell.yield(.failed(error)) }
        }
        let waiting = !mayGiveWay ? nil : Task { [cloud, wait] in
            async let reached = (cloud as? any ReachableSpeechToText)?.isReached() == true
            guard (try? await wait()) != nil, !(await reached) else { return }
            tell.yield(.silence)
        }
        // Not waited for: what comes of it after this is nobody's.
        defer {
            reading.cancel()
            waiting?.cancel()
        }
        for await event in heard {
            switch event {
            case let .words(words): return words
            case let .failed(error): throw error
            case .silence: return nil
            }
        }
        throw CancellationError()
    }

    private func publish(_ words: [Transcript], since began: Date) {
        for var transcript in words where !isClosed {
            transcript.startedAt = began
            published.yield(transcript)
        }
    }

    func cancel() async {
        guard !isClosed else { return }
        isClosed = true
        sentence = []
        published.finish()
    }
}

/// The voice in the cloud that reads the replies, with the one of this computer behind it.
public struct OfflineTextToSpeech: TextToSpeechProvider {
    private let cloud: any TextToSpeechProvider
    public let here: any TextToSpeechProvider
    private let network: NetworkLoss

    public init(_ cloud: any TextToSpeechProvider, here: any TextToSpeechProvider, network: NetworkLoss) {
        self.cloud = cloud
        self.here = here
        self.network = network
    }

    public var id: ProviderID { cloud.id }
    public var kind: ProviderKind { cloud.kind }
    public var displayName: String { cloud.displayName }
    public var capabilities: Set<Capability> { cloud.capabilities }

    public func synthesize(_ text: String, voice: String?, locale: String) -> AsyncThrowingStream<AudioChunk, Error> {
        let (stream, continuation) = AsyncThrowingStream<AudioChunk, Error>.makeStream()
        let task = Task { [cloud, here, network] in
            var spoke = false
            do {
                if !(await network.isGone()) {
                    do {
                        for try await chunk in cloud.synthesize(text, voice: voice, locale: locale) {
                            spoke = true
                            continuation.yield(chunk)
                        }
                        return continuation.finish()
                    } catch VersaillesError.network where !spoke && !Task.isCancelled {
                        // Nothing was heard yet: the whole reply can still be read in another voice.
                        await network.failed()
                    }
                }
                // The name of a voice in the cloud says nothing to this computer.
                for try await chunk in here.synthesize(text, voice: nil, locale: locale) { continuation.yield(chunk) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }
}
