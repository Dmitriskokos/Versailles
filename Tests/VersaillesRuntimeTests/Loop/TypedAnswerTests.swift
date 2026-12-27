import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime
import VersaillesPlatform
import VersaillesTestSupport

/// Where the program that shows the bar is another one, it says to which question the typed words were said (`runTurn(transcript:answering:)`).
@Suite("A typed answer and the question it was typed to", .timeLimit(.minutes(1)))
struct TypedAnswerTests {
    /// A session with a question on the screen for long enough, and nobody clicking on it.
    private static func asking() async -> (LoopTestHarness, UUID, Task<Void, Never>) {
        let step = LoopTestFixtures.step(.click(target: .element(ElementID(rawValue: "e3")), button: .left, count: 1), risk: .medium)
        let gate = FakeStepGate { step, _ in
            .confirm(request: ConfirmationRequest(id: UUID(), summary: "Confirmar ação?", risk: .medium, step: step, expiresAt: Date().addingTimeInterval(600)),
                     voiceConfirmationAllowed: true)
        }
        let harness = LoopTestHarness(router: FakeTurnRouter { transcript, _ in transcript.text == "apaga" ? .local(steps: [step]) : .ignore }, gate: gate,
                                      overlay: LoopFakeOverlay(confirmationBehavior: .hang), mediaPlayback: FakeMediaPlayback())
        let request = Task { await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("apaga")) }
        _ = await waitUntil { await !harness.overlay.confirmationRequests.isEmpty }
        harness.time.advance(by: .seconds(1))
        return (harness, await harness.coordinator.pendingQuestion!, request)
    }

    /// The origin comes from the provider as the transcript is made.
    private static func typed(_ words: String) -> Transcript {
        Transcript(id: UUID(), text: words, isFinal: true, locale: "pt-BR", startedAt: Date(), updatedAt: Date(), providerID: FastPathEngine.typedProviderID)
    }

    @Test("a yes typed to no question, or to another, approves nothing and the question waits", arguments: ["sim", "confirmar", "sim, pode"], [false, true])
    func yesToNone(words: String, isAnother: Bool) async {
        let (harness, question, request) = await Self.asking()
        await harness.coordinator.runTurn(transcript: Self.typed(words), answering: isAnother ? UUID() : nil)
        // `pendingQuestion` goes on naming an answered question for a moment; this does not.
        #expect(await harness.coordinator.isUnanswered(question))
        #expect(await harness.executor.executedSteps.isEmpty)
        await harness.coordinator.stop()
        await request.value
    }

    @Test("a yes typed to the question on the screen approves it")
    func yesToIt() async {
        let (harness, question, request) = await Self.asking()
        await harness.coordinator.runTurn(transcript: Self.typed("sim"), answering: question)
        await request.value
        #expect(await harness.executor.executedSteps.count == 1)
        await harness.coordinator.stop()
    }

    @Test("a no, and words that are no answer, count without the number as they did", arguments: ["não", "abre as notas"])
    func theRest(words: String) async {
        let (harness, question, request) = await Self.asking()
        await harness.coordinator.runTurn(transcript: Self.typed(words), answering: nil)
        await request.value
        #expect(await harness.coordinator.pendingQuestion != question)
        #expect(await harness.executor.executedSteps.isEmpty)
        await harness.coordinator.stop()
    }
}
