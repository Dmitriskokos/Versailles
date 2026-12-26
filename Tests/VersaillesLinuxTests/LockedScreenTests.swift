import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// Hands that stay in the first step until they are let go.
private actor SlowHands: StepExecutor {
    private(set) var actions: [Action] = []
    private let (began, begin) = AsyncStream<Void>.makeStream(), (ended, end) = AsyncStream<Void>.makeStream()
    func executeStep(_ step: ActionStep, approvedTarget: ScreenElement?) async -> ActionExecutionResult {
        actions.append(step.action)
        begin.yield()
        for await _ in ended { break }
        return ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: true)
    }
    func resetInterruptState() async {}
    nonisolated func stopMonitoring() {}
    nonisolated func isWorking() async { for await _ in began { break } }
    nonisolated func letGo() { end.finish() }
}

private struct SilentVoice: VoiceIO {
    let events = AsyncStream<VoiceEvent> { $0.finish() }
    func startListening(locale: String, format: AudioFormat) async throws {}
    func stopListening() async {}
    func speak(_ text: String, voice: String?, locale: String) async throws {}
    func stopSpeaking() async {}
}

@Suite struct LockedScreenTests {
    @Test(.timeLimit(.minutes(1))) func aRequestUnderWayEndsAndDoesNotGoOnWhenThePersonIsBack() async throws {
        let bench = try Bench(), hands = SlowHands()
        defer { bench.end() }
        let assembly = WindowsSessionAssembly(overlay: FakeOverlay(), secrets: bench.secrets, transport: MockHTTPTransport(), configurationStore: bench.store)
        assembly.voiceModels = bench.voice
        assembly.test = .init(observer: EditorInFront(), executor: hands)
        await assembly.setSilentMode(true)
        await assembly.start()
        assembly.catalog.replaceApps(["Calculadora", "Relógio"].map { InstalledApp(displayName: $0, bundleID: "org.example.\($0)", path: "/usr/bin/true") })
        let events = await assembly.eventBus.subscribe()
        let request = Task { await assembly.submitText("abra a calculadora e abra o relógio") }
        await hands.isWorking()
        let locked = Task { await assembly.personLeft() }
        for await event in events {
            if case let .interrupted(source) = event { #expect(source == .safety); break }
            if case .stateChanged(.idle) = event { Issue.record("it ended by itself"); break }
        }
        hands.letGo()
        await locked.value
        await assembly.personReturned()
        await request.value
        #expect(await hands.actions.count == 1, "the second program is not opened")
        await assembly.stop()
    }

    @Test(.timeLimit(.minutes(1))) func noRequestBeginsUntilThePersonIsBack() async throws {
        let bench = try Bench(), hands = SlowHands()
        defer { bench.end() }
        let assembly = WindowsSessionAssembly(overlay: FakeOverlay(), secrets: bench.secrets, transport: MockHTTPTransport(), configurationStore: bench.store)
        assembly.voiceModels = bench.voice
        assembly.test = .init(observer: EditorInFront(), executor: hands)
        await assembly.setSilentMode(true)
        await assembly.start()
        assembly.catalog.replaceApps([InstalledApp(displayName: "Calculadora", bundleID: "org.example.Calculadora", path: "/usr/bin/true")])
        hands.letGo()
        await assembly.personLeft()
        await assembly.submitText("abra a calculadora")
        #expect(await hands.actions.isEmpty)
        await assembly.personReturned()
        await assembly.submitText("abra a calculadora")
        #expect(await hands.actions.count == 1)
        await assembly.stop()
    }

    @Test(.timeLimit(.minutes(1))) func theMicrophoneOfTheTestInSettingsClosesAndNothingOfItIsKept() async throws {
        let bench = try Bench(), microphone = FakeAudioInput(staysOpen: true)
        defer { bench.end() }
        let assembly = WindowsSessionAssembly(overlay: FakeOverlay(), secrets: bench.secrets, transport: MockHTTPTransport(), configurationStore: bench.store)
        assembly.voiceModels = bench.voice
        let test = Task { await assembly.hearMicrophone(with: microphone) }
        while microphone.recordedConfigurations().isEmpty { await Task.yield() }
        let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
        microphone.deliver(AudioChunk(format: format, data: Data(repeating: 0x20, count: 3_200), hostTimeNanos: 1))
        await assembly.personLeft()
        #expect(await test.value == nil)
        #expect(microphone.stopCount() > 0)
        #expect(await assembly.hearMicrophone(with: microphone) == nil)
        #expect(microphone.recordedConfigurations().count == 1, "it does not open behind the lock")
    }

    /// With the request done and nothing to interrupt.
    @Test func theMicrophoneStillOpenAfterARequestCloses() async throws {
        let bench = try Bench(), voice = CalledVoiceIO(SilentVoice())
        defer { bench.end() }
        let assembly = WindowsSessionAssembly(overlay: FakeOverlay(), secrets: bench.secrets, transport: MockHTTPTransport(), configurationStore: bench.store)
        assembly.calledVoice = voice
        try await voice.startListening(locale: "pt-BR", format: AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16))
        #expect(voice.isOpen)
        await assembly.personLeft()
        #expect(!voice.isOpen)
    }

    /// In the moment between a request and the microphone that opens again after it.
    @Test(.timeLimit(.minutes(1))) func aConversationThatEndedDoesNotOpenTheMicrophoneAgain() async {
        let voice = CalledVoiceIO(SilentVoice()), (ended, end) = AsyncStream<Void>.makeStream()
        let conversation = OpenConversation(voice: voice, session: .init(listen: { Issue.record("it opened"); return false }, close: {}),
                                            window: { voice.endConversation(); end.finish(); return .seconds(60) }, volume: { _ in }, pause: .milliseconds(1))
        voice.press()
        await conversation.handle(.stateChanged(.idle))
        for await _ in ended {}
        try? await Task.sleep(for: .milliseconds(100))
        await conversation.end()
    }
}
