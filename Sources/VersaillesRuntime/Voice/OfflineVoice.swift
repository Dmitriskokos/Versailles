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
/// anyway, so what was recorded is still here when the cloud is out of reach.
public struct OfflineSpeechToText: SpeechToTextProvider, SpeechPrewarming {
    /// Nil: nothing on this computer can hear.
    public typealias Here = @Sendable () async -> (any SpeechToTextProvider)?

    private let cloud: any SpeechToTextProvider
    private let here: Here
    private let network: NetworkLoss

    public init(_ cloud: any SpeechToTextProvider, here: @escaping Here, network: NetworkLoss) {
        self.cloud = cloud
        self.here = here
        self.network = network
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
        let session = OfflineSpeechSession(try await cloud.makeSession(locale: locale, format: format),
                                           locale: locale, here: here, network: network)
        await session.begin()
        return session
    }
}

private actor OfflineSpeechSession: SpeechToTextSession {
    nonisolated let transcripts: AsyncThrowingStream<Transcript, Error>
    private nonisolated let published: AsyncThrowingStream<Transcript, Error>.Continuation
    private let cloud: any SpeechToTextSession
    private let locale: String
    private let here: OfflineSpeechToText.Here
    private let network: NetworkLoss
    private var sentence: [AudioChunk] = []
    private var isClosed = false

    init(_ cloud: any SpeechToTextSession, locale: String, here: @escaping OfflineSpeechToText.Here, network: NetworkLoss) {
        (transcripts, published) = AsyncThrowingStream.makeStream()
        self.cloud = cloud
        self.locale = locale
        self.here = here
        self.network = network
    }

    func begin() {
        Task { [cloud, published] in
            do {
                for try await transcript in cloud.transcripts { published.yield(transcript) }
                published.finish()
            } catch {
                published.finish(throwing: error)
            }
        }
    }

    func append(_ chunk: AudioChunk) async throws {
        guard !isClosed else { throw VersaillesError.invalidInput("Speech session is cancelled") }
        sentence.append(chunk)
    }

    func finishInput() async throws {
        let said = sentence
        sentence = []
        guard !said.isEmpty, !isClosed else { return }
        let gone = await network.isGone()
        if gone, try await readHere(said) { return }
        // With nothing here the cloud is still asked: a server on this network needs no internet.
        do {
            for chunk in said { try await cloud.append(chunk) }
            try await cloud.finishInput()
        } catch VersaillesError.network {
            await network.failed()
            if !gone, try await readHere(said) { return }
            throw OfflineSpeechToText.nobodyHears
        }
    }

    /// False: nothing here can hear.
    private func readHere(_ said: [AudioChunk]) async throws -> Bool {
        guard let local = await here() else { return false }
        let session = try await local.makeSession(locale: locale, format: said[0].format)
        do {
            // In one piece: a recognizer that takes sound as it is said may drop what comes all at once.
            try await session.append(AudioChunk(format: said[0].format, data: said.reduce(into: Data()) { $0 += $1.data },
                                                hostTimeNanos: said[said.count - 1].hostTimeNanos))
            try await session.finishInput()
        } catch {
            await session.cancel()
            throw error
        }
        await session.cancel()
        for try await transcript in session.transcripts where !isClosed { published.yield(transcript) }
        return true
    }

    func cancel() async {
        guard !isClosed else { return }
        isClosed = true
        sentence = []
        await cloud.cancel()
        published.finish()
    }
}

/// The voice in the cloud that reads the replies, with the one of this computer behind it.
public struct OfflineTextToSpeech: TextToSpeechProvider {
    private let cloud: any TextToSpeechProvider
    private let here: any TextToSpeechProvider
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
                    } catch VersaillesError.network where !spoke {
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
