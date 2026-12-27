import Foundation
import Testing
import VersaillesCore
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestServer
import VersaillesTestSupport

/// The voice in the cloud when the network goes away with the microphone open. The network is made up: nothing here
/// touches the one of this computer.
@Suite struct OfflineVoiceTests {
    private static let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)

    private static func chunk(_ byte: UInt8) -> AudioChunk {
        AudioChunk(format: format, data: Data(repeating: byte, count: 640), hostTimeNanos: UInt64(byte))
    }

    /// The network, and a cloud voice that answers only while it is there.
    private final class Cloud: HTTPTransport, @unchecked Sendable {
        enum Way {
            case answers
            /// Never, until given up on: as URLSession, it then throws.
            case hangs
            /// Once the test says so, given up on or not.
            case holds
        }

        private let lock = NSLock()
        private var up = true, failing = false, cutting = false, reached = false, how = Way.answers
        private var sent = 0, streamed = 0
        private var held: [CheckedContinuation<Void, Never>] = []
        /// A request got there: once for the test, once for whoever counts its time.
        let (arrivals, arrived) = AsyncStream<Void>.makeStream()
        let (deadline, due) = AsyncStream<Void>.makeStream()

        private func arrive() {
            arrived.yield()
            due.yield()
        }

        var isUp: Bool { get { lock.withLock { up } } set { lock.withLock { up = newValue } } }
        /// The computer says it has a network, and nothing gets through.
        var leadsNowhere: Bool { get { lock.withLock { failing } } set { lock.withLock { failing = newValue } } }
        /// A reply stops half way.
        var cutsReplies: Bool { get { lock.withLock { cutting } } set { lock.withLock { cutting = newValue } } }
        /// What it says to being asked whether it is there.
        var saysItIsThere: Bool { get { lock.withLock { reached } } set { lock.withLock { reached = newValue } } }
        var way: Way { get { lock.withLock { how } } set { lock.withLock { how = newValue } } }
        var requests: Int { lock.withLock { sent } }
        var replies: Int { lock.withLock { streamed } }

        func release() {
            let waiting = lock.withLock { defer { held = [] }; return held }
            waiting.forEach { $0.resume() }
        }

        func answers(_ url: URL) async -> Bool { saysItIsThere }

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            let way = lock.withLock { sent += 1; return how }
            switch way {
            case .answers: arrive()
            case .hangs:
                arrive()
                do { try await Task.sleep(for: .seconds(600)) } catch { throw URLError(.cancelled) }
            case .holds:
                await withCheckedContinuation { waiting in
                    lock.withLock { held.append(waiting) }
                    arrive()
                }
            }
            guard isUp, !leadsNowhere else { throw VersaillesError.network("offline") }
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"text":"from the cloud"}"#.utf8))
        }

        func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
            lock.withLock { streamed += 1 }
            return AsyncThrowingStream { continuation in
                guard self.isUp, !self.leadsNowhere else { return continuation.finish(throwing: VersaillesError.network("offline")) }
                continuation.yield(Data([1, 0]))
                continuation.finish(throwing: self.cutsReplies ? VersaillesError.network("cut") : nil)
            }
        }
    }

    /// The recognizer of this computer: says how much sound it was given.
    private final class Here: SpeechToTextProvider, SpeechPrewarming, @unchecked Sendable {
        let id = ProviderID(rawValue: "here")
        let kind = ProviderKind.speechToText
        let displayName = "Here"
        let capabilities: Set<Capability> = [.speechToText]
        private let lock = NSLock()
        private var opened: [String] = [], appended: [Int] = [], prepared = 0
        let fails: Bool

        init(fails: Bool = false) { self.fails = fails }

        /// The language of each session, and how many pieces each got.
        var locales: [String] { lock.withLock { opened } }
        var pieces: [Int] { lock.withLock { appended } }
        var preparations: Int { lock.withLock { prepared } }

        func supportedLocales() async -> [String] { ["pt-BR"] }
        func prepareForListening(locale: String) async { lock.withLock { prepared += 1 } }
        func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession {
            lock.withLock { opened.append(locale) }
            return Session(self)
        }

        private final class Session: SpeechToTextSession, @unchecked Sendable {
            let (transcripts, out) = AsyncThrowingStream<Transcript, Error>.makeStream()
            private let owner: Here
            private var bytes = 0, count = 0
            init(_ owner: Here) { self.owner = owner }
            func append(_ chunk: AudioChunk) async throws { owner.lock.withLock { bytes += chunk.data.count; count += 1 } }
            func finishInput() async throws {
                let heard = owner.lock.withLock { owner.appended.append(count); return bytes }
                if owner.fails { throw VersaillesError.providerUnavailable("here") }
                out.yield(Transcript(id: UUID(), text: "here \(heard)", isFinal: true, locale: "pt-BR", confidence: nil,
                                     startedAt: Date(), updatedAt: Date(), providerID: "here"))
            }
            func cancel() async { out.finish() }
        }
    }

    private struct Voice {
        let cloud = Cloud()
        let clock = ManualWakeClock()
        let here: Here?
        let network: NetworkLoss
        let provider: OfflineSpeechToText

        /// `patienceRunsOut`: the time the cloud has goes by as soon as it has the request. Otherwise it never does.
        init(here: Here? = Here(), patienceRunsOut: Bool = false) {
            let cloud = cloud
            self.here = here
            network = NetworkLoss(isUp: { cloud.isUp }, clock: clock)
            provider = OfflineSpeechToText(
                OpenAISpeechToTextProvider(configuration: OpenAISpeechConfiguration(), transport: cloud),
                here: { here }, network: network,
                wait: {
                    if patienceRunsOut { for await _ in cloud.deadline { break } }
                    else { try await Task.sleep(for: .seconds(3_600)) }
                })
        }

        func speaker(here: FakeTextToSpeech) -> OfflineTextToSpeech {
            OfflineTextToSpeech(
                OpenAISpeechTextToSpeechProvider(configuration: OpenAISpeechConfiguration(), transport: cloud),
                here: here, network: network)
        }
    }

    /// One open session, and what it wrote of each sentence.
    private struct Listening {
        let session: any SpeechToTextSession
        var words: AsyncThrowingStream<Transcript, Error>.AsyncIterator

        init(_ provider: OfflineSpeechToText, locale: String = "pt-BR") async throws {
            session = try await provider.makeSession(locale: locale, format: OfflineVoiceTests.format)
            words = session.transcripts.makeAsyncIterator()
        }

        mutating func say(_ chunks: Int = 2) async throws -> String? {
            for byte in 0..<chunks { try await session.append(OfflineVoiceTests.chunk(UInt8(byte + 1))) }
            try await session.finishInput()
            return try await words.next()?.text
        }
    }

    /// A sentence on its way to the cloud.
    private static func saying(_ session: any SpeechToTextSession, to cloud: Cloud) async throws -> Task<Void, Error> {
        try await session.append(chunk(1))
        let reading = Task { try await session.finishInput() }
        for await _ in cloud.arrivals { break }
        return reading
    }

    @Test func theSentenceAfterTheNetworkDropsIsReadHereAndTheCloudIsNotAsked() async throws {
        let voice = Voice()
        var listening = try await Listening(voice.provider)
        #expect(try await listening.say() == "from the cloud")
        voice.cloud.isUp = false
        #expect(try await listening.say() == "here 1280")
        #expect(voice.cloud.requests == 1)
    }

    /// The whole way, the network dropping and coming back between and inside sentences: each is written once.
    @Test(.timeLimit(.minutes(5))) func everySentenceIsWrittenOnceWithTheMicrophoneOpen() async throws {
        let voice = Voice()
        let audio = FakeAudioInput(staysOpen: true)
        let pipeline = VoicePipeline(
            dependencies: .init(audioInput: audio, speechToText: voice.provider, voiceInput: { VoiceInputSettings() }),
            // The words are waited for, however busy the machine: the end of a sentence never passes them.
            configuration: VoiceEndpointingConfiguration(finalDrainTimeout: .seconds(300)))
        try await pipeline.start(locale: "pt-BR", format: Self.format)
        var events = await pipeline.events.makeAsyncIterator()
        var time: UInt64 = 0
        func sound(_ range: Range<Int>) {
            for index in range {
                time += 10_000_000
                let sample: [UInt8] = index < 30 ? [0xE0, 0x2E] : [0, 0]
                audio.deliver(AudioChunk(format: Self.format, data: Data((0..<160).flatMap { _ in sample }), hostTimeNanos: time))
            }
        }
        var sentences: [[String]] = []
        for drops in [false, true, true, false] {
            sound(0..<20)
            voice.cloud.isUp = !drops
            sound(20..<100)
            var words: [String] = []
            while let event = await events.next() {
                if case let .transcript(transcript) = event, transcript.isFinal { words.append(transcript.text) }
                if case .endpointReached = event { break }
            }
            sentences.append(words)
        }
        #expect(sentences.allSatisfy { $0.count == 1 })
        #expect(sentences.first == ["from the cloud"])
        #expect(sentences.dropFirst().allSatisfy { $0.first?.hasPrefix("here ") == true })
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

    /// In pieces a recognizer that takes sound as it is said loses some, and what it makes of the rest may answer a question.
    @Test func theSoundIsReadHereInOnePieceAndInTheLanguageOfTheSession() async throws {
        let voice = Voice()
        voice.cloud.isUp = false
        var listening = try await Listening(voice.provider, locale: "en-US")
        #expect(try await listening.say(5) == "here 3200")
        #expect(voice.here?.pieces == [1])
        #expect(voice.here?.locales == ["en-US"])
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

    @Test func givingUpOnASentenceIsNotALostNetwork() async throws {
        let voice = Voice()
        voice.cloud.way = .hangs
        var listening = try await Listening(voice.provider)
        let reading = try await Self.saying(listening.session, to: voice.cloud)
        reading.cancel()
        _ = await reading.result
        #expect(await !voice.network.isGone())
        voice.cloud.way = .answers
        #expect(try await listening.say() == "from the cloud")
        let system = FakeTextToSpeech(chunks: [Self.chunk(9)])
        for try await _ in voice.speaker(here: system).synthesize("Pronto.", voice: nil, locale: "pt-BR") {}
        #expect(system.recordedRequests().isEmpty)
    }

    // A cloud that never gave way would hold this for ever.
    @Test(.timeLimit(.minutes(5)))
    func aCloudWithNoSignOfLifeGivesWayAndItsLateAnswerIsThrownAway() async throws {
        let voice = Voice(patienceRunsOut: true)
        voice.cloud.way = .holds
        var listening = try await Listening(voice.provider)
        #expect(try await listening.say() == "here 1280")
        voice.cloud.release()
        // The next one is read here too, and nothing of the first is in front of it.
        #expect(try await listening.say(3) == "here 1920")
        #expect(voice.cloud.requests == 1)
        #expect(OfflineSpeechToText.patience < InvocationConfiguration.speechLimit)
    }

    /// Slow is not gone: a service that says it is there is waited for, as long as it was before.
    @Test func aCloudThatSaysItIsThereIsWaitedFor() async throws {
        let voice = Voice(patienceRunsOut: true)
        voice.cloud.way = .holds
        voice.cloud.saysItIsThere = true
        var listening = try await Listening(voice.provider)
        let reading = try await Self.saying(listening.session, to: voice.cloud)
        // Room for the time it has to go by.
        for _ in 0..<1_000 { await Task.yield() }
        voice.cloud.release()
        try await reading.value
        #expect(try await listening.words.next()?.text == "from the cloud")
        #expect(voice.here?.pieces == [])
    }

    @Test func withNobodyHereTheCloudKeepsAllTheTimeItHad() async throws {
        let voice = Voice(here: nil, patienceRunsOut: true)
        voice.cloud.way = .holds
        var listening = try await Listening(voice.provider)
        let reading = try await Self.saying(listening.session, to: voice.cloud)
        for _ in 0..<1_000 { await Task.yield() }
        voice.cloud.release()
        try await reading.value
        #expect(try await listening.words.next()?.text == "from the cloud")
    }

    @Test func nothingIsWrittenOfASentenceOnceTheSessionClosed() async throws {
        let voice = Voice()
        voice.cloud.way = .holds
        var listening = try await Listening(voice.provider)
        let reading = try await Self.saying(listening.session, to: voice.cloud)
        await listening.session.cancel()
        voice.cloud.release()
        _ = await reading.result
        #expect(try await listening.words.next() == nil)
    }

    @Test func aFailureHereWithTheNetworkBackStillAsksTheCloud() async throws {
        let voice = Voice(here: Here(fails: true))
        await voice.network.failed()
        var listening = try await Listening(voice.provider)
        #expect(try await listening.say() == "from the cloud")
        #expect(voice.cloud.requests == 1)
    }

    @Test func aFailureHereWithNoCloudEitherIsTheOneTold() async throws {
        let voice = Voice(here: Here(fails: true))
        voice.cloud.isUp = false
        var listening = try await Listening(voice.provider)
        await #expect(throws: VersaillesError.providerUnavailable("here")) { _ = try await listening.say() }
    }

    @Test func theVoiceHereGetsReadyAheadOnlyWithTheNetworkGone() async throws {
        let voice = Voice()
        await voice.provider.prepareForListening(locale: "pt-BR")
        #expect(voice.here?.preparations == 0)
        voice.cloud.isUp = false
        await voice.provider.prepareForListening(locale: "pt-BR")
        #expect(voice.here?.preparations == 1)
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
        let cloud = Cloud()
        let provider = OfflineSpeechToText(
            OpenAISpeechToTextProvider(configuration: OpenAISpeechConfiguration(), transport: cloud),
            here: { nil }, network: NetworkLoss(isUp: { false }))
        var listening = try await Listening(provider)
        #expect(try await listening.say() == "from the cloud")
    }

    @Test(arguments: [true, false])
    func theReplyIsReadHereWhenTheCloudIsOutOfReach(_ seenGone: Bool) async throws {
        let voice = Voice()
        if seenGone { voice.cloud.isUp = false } else { voice.cloud.leadsNowhere = true }
        let system = FakeTextToSpeech(chunks: [Self.chunk(9)])
        var heard: [AudioChunk] = []
        for try await chunk in voice.speaker(here: system).synthesize("Pronto.", voice: "nova", locale: "pt-BR") { heard.append(chunk) }
        #expect(heard == [Self.chunk(9)])
        #expect(system.recordedRequests() == [.init(text: "Pronto.", voice: nil, locale: "pt-BR")])
        // Knowing it is gone, the cloud is not asked.
        #expect(voice.cloud.replies == (seenGone ? 0 : 1))
    }

    @Test func aReplyCutHalfWayIsNotReadAgainFromTheStart() async throws {
        let voice = Voice()
        voice.cloud.cutsReplies = true
        let system = FakeTextToSpeech(chunks: [Self.chunk(9)])
        var heard: [Data] = []
        await #expect(throws: VersaillesError.network("cut")) {
            for try await chunk in voice.speaker(here: system).synthesize("Pronto.", voice: nil, locale: "pt-BR") {
                heard.append(chunk.data)
            }
        }
        #expect(heard == [Data([1, 0])])
        #expect(system.recordedRequests().isEmpty)
    }

    /// The real transport, with a server on this computer that never answers.
    @Test(.timeLimit(.minutes(1))) func givingUpOnARealUploadIsNotALostNetwork() async throws {
        let (arrivals, arrived) = AsyncStream<Void>.makeStream()
        let server = try VersaillesTestServer.LocalHTTPServer(signal: { arrived.yield() })
        defer { server.stop() }
        let network = NetworkLoss()
        let provider = OfflineSpeechToText(
            OpenAISpeechToTextProvider(configuration: OpenAISpeechConfiguration(baseURL: server.url("/silent")),
                                       transport: URLSessionTransport(keepAlive: nil)),
            here: { Here() }, network: network, wait: { try await Task.sleep(for: .seconds(3_600)) })
        let session = try await provider.makeSession(locale: "pt-BR", format: Self.format)
        try await session.append(Self.chunk(1))
        let reading = Task { try await session.finishInput() }
        for await _ in arrivals { break }
        reading.cancel()
        await session.cancel()
        _ = await reading.result
        #expect(await !network.isGone())
    }
}
