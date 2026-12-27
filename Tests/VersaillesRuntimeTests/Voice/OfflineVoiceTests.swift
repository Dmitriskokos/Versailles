import Foundation
import Testing
import VersaillesCore
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestSupport

/// The voice in the cloud when the network goes away with the microphone open. The network is made up: nothing here
/// touches the one of this computer.
@Suite struct OfflineVoiceTests {
    private static let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)

    private static func chunk(_ byte: UInt8) -> AudioChunk {
        AudioChunk(format: format, data: Data(repeating: byte, count: 640), hostTimeNanos: UInt64(byte))
    }

    /// The network, and a cloud recognizer that answers only while it is there.
    private final class Cloud: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var up = true, failing = false, sent = 0
        var isUp: Bool {
            get { lock.withLock { up } }
            set { lock.withLock { up = newValue } }
        }
        /// The computer says it has a network, and nothing gets through.
        var leadsNowhere: Bool {
            get { lock.withLock { failing } }
            set { lock.withLock { failing = newValue } }
        }
        var requests: Int { lock.withLock { sent } }

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            try lock.withLock {
                sent += 1
                guard up, !failing else { throw VersaillesError.network("offline") }
                return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"text":"from the cloud"}"#.utf8))
            }
        }

        func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
            AsyncThrowingStream { continuation in
                if self.isUp, !self.leadsNowhere { continuation.yield(Data([1, 0])); continuation.finish() }
                else { continuation.finish(throwing: VersaillesError.network("offline")) }
            }
        }
    }

    /// The recognizer of this computer: says how much sound it was given.
    private struct Here: SpeechToTextProvider {
        let id = ProviderID(rawValue: "here")
        let kind = ProviderKind.speechToText
        let displayName = "Here"
        let capabilities: Set<Capability> = [.speechToText]
        func supportedLocales() async -> [String] { ["pt-BR"] }
        func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession { Session() }

        private final class Session: SpeechToTextSession, @unchecked Sendable {
            let (transcripts, out) = AsyncThrowingStream<Transcript, Error>.makeStream()
            private let lock = NSLock()
            private var bytes = 0
            func append(_ chunk: AudioChunk) async throws { lock.withLock { bytes += chunk.data.count } }
            func finishInput() async throws {
                let heard = lock.withLock { bytes }
                out.yield(Transcript(id: UUID(), text: "here \(heard)", isFinal: true, locale: "pt-BR", confidence: nil,
                                     startedAt: Date(), updatedAt: Date(), providerID: "here"))
            }
            func cancel() async { out.finish() }
        }
    }

    private struct Voice {
        let cloud = Cloud()
        let clock = ManualWakeClock()
        let network: NetworkLoss
        let provider: OfflineSpeechToText

        init(here: (any SpeechToTextProvider)? = Here()) {
            let cloud = cloud
            network = NetworkLoss(isUp: { cloud.isUp }, clock: clock)
            provider = OfflineSpeechToText(
                OpenAISpeechToTextProvider(configuration: OpenAISpeechConfiguration(), transport: cloud),
                here: { here }, network: network)
        }
    }

    /// One open session, and what it wrote of each sentence.
    private struct Listening {
        let session: any SpeechToTextSession
        var words: AsyncThrowingStream<Transcript, Error>.AsyncIterator

        init(_ provider: OfflineSpeechToText) async throws {
            session = try await provider.makeSession(locale: "pt-BR", format: OfflineVoiceTests.format)
            words = session.transcripts.makeAsyncIterator()
        }

        mutating func say(_ chunks: Int = 2) async throws -> String? {
            for byte in 0..<chunks { try await session.append(OfflineVoiceTests.chunk(UInt8(byte + 1))) }
            try await session.finishInput()
            return try await words.next()?.text
        }
    }

    @Test func theSentenceAfterTheNetworkDropsIsReadHere() async throws {
        let voice = Voice()
        var listening = try await Listening(voice.provider)
        #expect(try await listening.say() == "from the cloud")
        voice.cloud.isUp = false
        #expect(try await listening.say() == "here 1280")
        #expect(voice.cloud.requests == 1)
    }

    /// The whole way: the microphone stays open, and the sentence after the drop is read here.
    @Test(.timeLimit(.minutes(1))) func theOpenMicrophoneGoesOnWhenTheNetworkDrops() async throws {
        let voice = Voice()
        let audio = FakeAudioInput(staysOpen: true)
        let pipeline = VoicePipeline(
            dependencies: .init(audioInput: audio, speechToText: voice.provider, voiceInput: { VoiceInputSettings() }),
            configuration: VoiceEndpointingConfiguration())
        try await pipeline.start(locale: "pt-BR", format: Self.format)
        var events = await pipeline.events.makeAsyncIterator()
        var time: UInt64 = 0
        /// Speech and the silence that ends it, then the words read of it.
        func say() async -> String? {
            for index in 0..<100 {
                time += 10_000_000
                let sample: [UInt8] = index < 30 ? [0xE0, 0x2E] : [0, 0]
                audio.deliver(AudioChunk(format: Self.format, data: Data((0..<160).flatMap { _ in sample }), hostTimeNanos: time))
            }
            var words: String?
            while let event = await events.next() {
                if case let .transcript(transcript) = event, transcript.isFinal { words = transcript.text }
                if case .endpointReached = event { break }
            }
            return words
        }
        #expect(await say() == "from the cloud")
        voice.cloud.isUp = false
        #expect(await say()?.hasPrefix("here ") == true)
        #expect(await pipeline.isListeningNow)
        await pipeline.stop()
    }

    @Test func theSentenceBeingSaidAsTheNetworkDropsIsReadFromWhatWasRecorded() async throws {
        let voice = Voice()
        var listening = try await Listening(voice.provider)
        try await listening.session.append(Self.chunk(1))
        voice.cloud.isUp = false
        #expect(try await listening.say(1) == "here 1280")
    }

    @Test func aCloudThatCannotBeReachedGivesTheSentenceToThisComputer() async throws {
        let voice = Voice()
        voice.cloud.leadsNowhere = true
        var listening = try await Listening(voice.provider)
        #expect(try await listening.say() == "here 1280")
        #expect(voice.cloud.requests == 1)
    }

    @Test func theCloudHearsAgainOnceTheNetworkStaysBack() async throws {
        let voice = Voice()
        var listening = try await Listening(voice.provider)
        voice.cloud.isUp = false
        #expect(try await listening.say() == "here 1280")
        voice.cloud.isUp = true
        voice.clock.advance(by: NetworkLoss.hold)
        #expect(try await listening.say() == "from the cloud")
    }

    @Test func aNetworkThatComesAndGoesDoesNotChangeTheVoiceAtEverySentence() async throws {
        let voice = Voice()
        var listening = try await Listening(voice.provider)
        for up in [false, true, false, true] {
            voice.cloud.isUp = up
            #expect(try await listening.say() == "here 1280")
            voice.clock.advance(by: .seconds(1))
        }
        #expect(voice.cloud.requests == 0)
    }

    @Test func withNobodyHereTheListeningEndsSayingWhatToDo() async throws {
        let voice = Voice(here: nil)
        var listening = try await Listening(voice.provider)
        voice.cloud.isUp = false
        await #expect(throws: OfflineSpeechToText.nobodyHears) { _ = try await listening.say() }
        #expect(OfflineSpeechToText.warning(for: OfflineSpeechToText.nobodyHears)?.isEmpty == false)
    }

    /// A server on this network needs no internet: with nobody here, it is still asked.
    @Test func withNobodyHereACloudThatStillAnswersIsHeard() async throws {
        let voice = Voice(here: nil)
        let cloud = voice.cloud
        let network = NetworkLoss(isUp: { false })
        let provider = OfflineSpeechToText(
            OpenAISpeechToTextProvider(configuration: OpenAISpeechConfiguration(), transport: cloud),
            here: { nil }, network: network)
        var listening = try await Listening(provider)
        #expect(try await listening.say() == "from the cloud")
    }

    @Test(arguments: [true, false])
    func theReplyIsReadHereWhenTheCloudIsOutOfReach(_ seenGone: Bool) async throws {
        let voice = Voice()
        if seenGone { voice.cloud.isUp = false } else { voice.cloud.leadsNowhere = true }
        let here = FakeTextToSpeech(chunks: [Self.chunk(9)])
        let speaker = OfflineTextToSpeech(
            OpenAISpeechTextToSpeechProvider(configuration: OpenAISpeechConfiguration(), transport: voice.cloud),
            here: here, network: voice.network)
        var heard: [AudioChunk] = []
        for try await chunk in speaker.synthesize("Pronto.", voice: "nova", locale: "pt-BR") { heard.append(chunk) }
        #expect(heard == [Self.chunk(9)])
        #expect(here.recordedRequests() == [.init(text: "Pronto.", voice: nil, locale: "pt-BR")])
    }
}
