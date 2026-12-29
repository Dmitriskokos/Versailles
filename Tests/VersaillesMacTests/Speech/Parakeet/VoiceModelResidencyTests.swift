import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesMac
import VersaillesProviders

private actor ResidentRuntime: ParakeetRuntime {
    func transcribe(_ samples: [Float]) async throws -> (text: String, confidence: Double?) { ("\(samples.count)", 0.9) }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool
    init(_ value: Bool) { self.value = value }
    var current: Bool { lock.withLock { value } }
    func set(_ new: Bool) { lock.withLock { value = new } }
}

/// Virtual idle timer: `sleep` returns only when the test advances past its deadline.
private final class ResidencySleeper: @unchecked Sendable {
    private struct Waiter { let id: UUID; let deadline: Duration; let continuation: CheckedContinuation<Void, Error> }
    private let lock = NSLock()
    private var now: Duration = .zero
    private var waiters: [Waiter] = []

    var sleep: @Sendable (Duration) async throws -> Void { { [self] in try await wait($0) } }
    var armed: Int { lock.withLock { waiters.count } }

    private func wait(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if Task.isCancelled { lock.unlock(); continuation.resume(throwing: CancellationError()); return }
                waiters.append(Waiter(id: id, deadline: now + duration, continuation: continuation))
                lock.unlock()
            }
        } onCancel: {
            let cancelled = lock.withLock { () -> Waiter? in
                let found = waiters.first { $0.id == id }
                waiters.removeAll { $0.id == id }
                return found
            }
            cancelled?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(_ duration: Duration) {
        let due = lock.withLock { () -> [Waiter] in
            now += duration
            let due = waiters.filter { $0.deadline <= now }
            waiters.removeAll { $0.deadline <= now }
            return due
        }
        for waiter in due { waiter.continuation.resume() }
    }
}

private func settle() async { for _ in 0..<200 { await Task.yield() } }

@Suite("Voice model residency")
struct VoiceModelResidencyTests {
    @Test func offByDefault() {
        let defaults = UserDefaults(suiteName: "residency.\(UUID().uuidString)")!
        #expect(VoiceModelResidency.keepVoiceModelLoaded(in: defaults) == false)
        VoiceModelResidency.setKeepVoiceModelLoaded(true, in: defaults)
        #expect(VoiceModelResidency.keepVoiceModelLoaded(in: defaults) == true)
        #expect(VoiceModelResidency.keepVoiceModelLoadedKey == "Versailles.keepVoiceModelLoaded")
    }

    @Test(.timeLimit(.minutes(5))) func offTheModelLeavesAfterTheIdleTimeout() async throws {
        let clock = ResidencySleeper()
        let inference = ParakeetCoreMLInference(idleTimeout: .seconds(60), sleep: clock.sleep,
                                                keepLoaded: { false }) { ResidentRuntime() }
        _ = try await inference.transcribe([0])
        try #require(await inference.unloadScheduled)
        await waitWhile { clock.armed < 1 }
        clock.advance(.seconds(60))
        await waitWhile { await inference.isLoaded }
        #expect(await !inference.isLoaded)
    }

    /// A failed load followed by a retry keeps the model and arms its idle timer before the reading returns.
    @Test(.timeLimit(.minutes(5))) func theLoadIsSettledByTheTimeTheReadingReturns() async throws {
        let attempts = Locked(0)
        let firstFailed = Locked(false)
        let (proceed, proceedGate) = AsyncStream.makeStream(of: Void.self)
        let inference = ParakeetCoreMLInference(idleTimeout: UnexercisedClocks.idleTimeout) {
            let attempt = attempts.update { value -> Int in value += 1; return value }
            if attempt == 1 {
                firstFailed.value = true
                for await _ in proceed { break }
                throw CocoaError(.fileNoSuchFile)
            }
            return ResidentRuntime()
        }
        // Let the first load fail, then retry only after the failure was delivered.
        let first = Task { try await inference.transcribe([0]) }
        await waitWhile { !firstFailed.value }
        proceedGate.finish()
        _ = try? await first.value
        let retried = try await inference.transcribe([0])
        #expect(retried.text == "1")
        #expect(await inference.isLoaded)
        #expect(await inference.unloadScheduled)
        await inference.unload()
    }

    @Test(.timeLimit(.minutes(5))) func onTheModelStaysWithNoTimerAtAll() async throws {
        let clock = ResidencySleeper()
        let inference = ParakeetCoreMLInference(idleTimeout: .seconds(60), sleep: clock.sleep,
                                                keepLoaded: { true }) { ResidentRuntime() }
        _ = try await inference.transcribe([0])
        try await inference.prepareForListening()
        await settle()
        #expect(await inference.unloadScheduled == false)
        #expect(clock.armed == 0)
        clock.advance(.seconds(3_600))
        await settle()
        #expect(await inference.isLoaded)
    }

    @Test(.timeLimit(.minutes(5))) func turningItOffFreesTheIdleModelAfterTheTimeout() async throws {
        let clock = ResidencySleeper()
        let keep = Flag(true)
        let inference = ParakeetCoreMLInference(idleTimeout: .seconds(60), sleep: clock.sleep,
                                                keepLoaded: { keep.current }) { ResidentRuntime() }
        _ = try await inference.transcribe([0])
        #expect(await inference.unloadScheduled == false)
        keep.set(false)
        await inference.residencyChanged()
        try #require(await inference.unloadScheduled)
        await waitWhile { clock.armed < 1 }
        clock.advance(.seconds(60))
        await waitWhile { await inference.isLoaded }
        #expect(await !inference.isLoaded)
    }

    @Test(.timeLimit(.minutes(5))) func turningItOnDropsThePendingUnload() async throws {
        let clock = ResidencySleeper()
        let keep = Flag(false)
        let inference = ParakeetCoreMLInference(idleTimeout: .seconds(60), sleep: clock.sleep,
                                                keepLoaded: { keep.current }) { ResidentRuntime() }
        _ = try await inference.transcribe([0])
        while clock.armed < 1 { await Task.yield() }
        keep.set(true)
        await inference.residencyChanged()
        await settle()
        #expect(await inference.unloadScheduled == false)
        clock.advance(.seconds(600))
        await settle()
        #expect(await inference.isLoaded)
    }

    @Test func residencyChangeOnAnUnloadedModelDoesNothing() async {
        let inference = ParakeetCoreMLInference(idleTimeout: .seconds(60), keepLoaded: { false }) { ResidentRuntime() }
        await inference.residencyChanged()
        #expect(await !inference.isLoaded)
        #expect(await inference.unloadScheduled == false)
    }

    @MainActor @Test func appleSpeechIsPreparedWhenTheShortcutIsPressed() async throws {
        // The shortcut calls `ShellModel.prewarmVoice`, which prepares any `SpeechPrewarming` recognizer,
        // Apple Speech among them: a spy records the real call and its language.
        final class PrewarmSpy: SpeechToTextProvider, SpeechPrewarming, @unchecked Sendable {
            let id = ProviderID(rawValue: "apple-speech")
            let kind = ProviderKind.speechToText
            let displayName = "Apple Speech spy"
            let capabilities: Set<Capability> = [.speechToText]
            private let lock = NSLock()
            private var calls: [String] = []
            var preparedLocales: [String] { lock.withLock { calls } }
            func prepareForListening(locale: String) async { lock.withLock { calls.append(locale) } }
            func supportedLocales() async -> [String] { ["pt-BR"] }
            func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession {
                throw VersaillesError.unsupported("not used")
            }
        }
        let spy = PrewarmSpy()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("prewarm-\(UUID().uuidString)")
        let suite = "Versailles.PrewarmTests.\(UUID().uuidString)"
        defer {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(SpeechLanguage.portuguese.rawValue, forKey: SpeechLanguage.defaultsKey)
        let permissions = FakePermissionsProvider(statuses: Dictionary(
            uniqueKeysWithValues: OnboardingFlow.minimumRequiredPermissions.map { ($0, .granted) }))
        let progress = OnboardingStateStore(fileURL: directory.appendingPathComponent("onboarding.json"))
        let model = ShellModel(
            permissions: permissions,
            hardware: FakeHardwareProfile(hardwareInfo: HardwareInfo(
                chip: "Test", architecture: "arm64", physicalMemoryBytes: 8 << 30, hasNeuralEngine: true,
                osName: "macOS", osVersion: OSVersion(major: 27, minor: 3, patch: 0))),
            secrets: InMemorySecretStore(), transport: MockHTTPTransport(),
            factories: PlatformProviderFactories(makeAppleSpeech: { _ in spy }),
            shortcut: GlobalShortcut(registersWithSystem: false) {},
            store: ConfigurationStore(fileURL: directory.appendingPathComponent("providers.json")),
            progress: progress, defaults: defaults,
            appleSpeechAssets: AppleSpeechAssets(readiness: { _ in .ready }, install: { _ in .ready }),
            reopen: { false }, runDemo: { _ in .succeeded }, onMute: { _ in })
        await model.load()
        try await model.next()
        try await model.next()
        try await model.choose(.appleSpeech)
        try #require(model.state.selectedSpeechEngine == .appleSpeech)
        await model.prewarmVoice()
        #expect(spy.preparedLocales == ["pt-BR"])
    }
}
