import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
@testable import VersaillesMac

/// Called by voice, the request after the name is heard by the panel's microphone: a clear local order runs while
/// the person still speaks, and only the rest of the sentence goes to the session when the final comes.
@Suite("AppShell called by voice while speaking", .timeLimit(.minutes(5)))
@MainActor
struct CalledByVoiceLiveSpeechTests {
    private actor Voice: InvocationVoiceControlling {
        nonisolated let events: AsyncStream<VoiceEvent>
        private let continuation: AsyncStream<VoiceEvent>.Continuation
        nonisolated let errors = AsyncStream<VersaillesError> { _ in }
        nonisolated let level = AsyncStream<Float> { _ in }
        private(set) var starts = 0
        private var listening = false

        init() { (events, continuation) = AsyncStream.makeStream(of: VoiceEvent.self) }
        var isListeningNow: Bool { listening }
        func startListening(locale: String, format: AudioFormat) async throws {
            starts += 1
            listening = true
        }
        func stopListening() async {
            listening = false
        }
        func setManualEndpointing(_ value: Bool) async {}
        nonisolated func emit(_ event: VoiceEvent) { continuation.yield(event) }
    }

    private actor Coordinator: InvocationTurnCoordinating {
        private(set) var turns: [String] = []
        func runTurn(transcript: Transcript) async { turns.append(transcript.text) }
        func runSubmittedTurn(transcript: Transcript) async -> InvocationTurnEnding {
            await runTurn(transcript: transcript)
            return .finished
        }
        func interrupt() async {}
    }

    private final class Screen {
        var dismissals = 0
        var starts = 0
    }

    private struct Fixture {
        let voice = Voice()
        let coordinator = Coordinator()
        let screen = Screen()
        let controller: InvocationPanelController
        let model: InvocationPanelModel

        @MainActor init() {
            let model = InvocationPanelModel()
            self.model = model
            let voice = self.voice, coordinator = self.coordinator, screen = self.screen
            controller = InvocationPanelController(
                model: model, voice: voice, coordinator: coordinator,
                idleTimeout: UnexercisedClocks.idleTimeout, audioLimit: .seconds(7_000),
                watchdogSleep: UnexercisedClocks.watchdogSleep,
                present: {}, dismiss: { screen.dismissals += 1 }, announce: { _ in },
                frontmostApplication: { "com.apple.finder" })
            let catalog = InstalledAppsCatalog(initialApps: [
                InstalledApp(displayName: "Terminal", bundleID: "com.apple.Terminal",
                             path: "/System/Applications/Utilities/Terminal.app"),
            ])
            controller.configureLiveSpeech(
                fastPath: RoutingServices(registry: ProviderRegistry(), applications: catalog).fastPath,
                applicationNames: { ["Terminal"] })
        }

        func transcript(_ text: String, final: Bool, pause: Bool = false) -> Transcript {
            let now = Date()
            return Transcript(id: UUID(), text: text, isFinal: final, locale: "pt-BR",
                              startedAt: now, updatedAt: now, providerID: "test",
                              origin: .wakePhrase, endsSegment: pause)
        }
    }

    private func waitFor(_ condition: @MainActor () async -> Bool) async {
        await pollWhile(every: .milliseconds(10)) { await !condition() }
    }

    @Test func aKnownWindowRunsWhileTheRestIsStillBeingSaid() async {
        let f = Fixture()
        f.controller.open(mode: .voiceOnly)
        await waitFor { await f.voice.starts == 1 }
        f.voice.emit(.userSpeechStarted)
        f.voice.emit(.transcript(f.transcript("Abre o Terminal na direita e abre o Fulano na esquerda", final: false, pause: true)))
        await waitFor { await f.coordinator.turns.count == 1 }
        #expect(await f.coordinator.turns == ["Abre o Terminal na direita"])

        f.voice.emit(.transcript(f.transcript("Abre o Terminal na direita e abre o Fulano na esquerda.", final: true)))
        f.voice.emit(.endpointReached)
        await waitFor { await f.coordinator.turns.count == 2 }
        let last = await f.coordinator.turns.last
        #expect(last?.contains("Fulano") == true)
        #expect(last?.contains("Terminal") == false, "the part that ran is not asked again")
        await waitFor { f.screen.dismissals == 1 }
        #expect(f.screen.dismissals == 1)
        await f.controller.shutdown()
    }

    /// The name was called, but this Mac was playing sound: nobody measured the partial as somebody's, so nothing runs
    /// before the final.
    @Test func aPartialOverSoundWaitsForTheFinal() async {
        let f = Fixture()
        f.controller.open(mode: .voiceOnly)
        await waitFor { await f.voice.starts == 1 }
        var partial = f.transcript("Abre o Terminal na direita e abre o Fulano na esquerda", final: false, pause: true)
        partial.soundWhileSaid = true
        f.voice.emit(.userSpeechStarted)
        f.voice.emit(.transcript(partial))
        try? await Task.sleep(for: .milliseconds(80))
        #expect(await f.coordinator.turns.isEmpty)
        await f.controller.shutdown()
    }
}
