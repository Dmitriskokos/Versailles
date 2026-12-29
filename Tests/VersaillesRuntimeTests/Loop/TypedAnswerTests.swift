import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime
import VersaillesPlatform
import VersaillesTestSupport

/// Where another program or thread shows the question, it says which was on the screen as the words were entered (`runTurn(transcript:answering:)`).
@Suite("A typed answer and the question it was typed to", .timeLimit(.minutes(1)))
struct TypedAnswerTests {
    /// A session that asks before doing what "apaga" says, and nobody clicking on the question.
    private static func harness() -> LoopTestHarness {
        let step = LoopTestFixtures.step(.click(target: .element(ElementID(rawValue: "e3")), button: .left, count: 1), risk: .medium)
        let gate = FakeStepGate { step, _ in
            .confirm(request: ConfirmationRequest(id: UUID(), summary: "Confirmar ação?", risk: .medium, step: step, expiresAt: Date().addingTimeInterval(600)),
                     voiceConfirmationAllowed: true)
        }
        return LoopTestHarness(router: FakeTurnRouter { transcript, _ in transcript.text == "apaga" ? .local(steps: [step]) : .ignore }, gate: gate,
                               overlay: LoopFakeOverlay(confirmationBehavior: .hang), mediaPlayback: FakeMediaPlayback())
    }

    /// The same with its question on the screen for long enough.
    private static func asking() async -> (LoopTestHarness, UUID, Task<Void, Never>) {
        let harness = harness()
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
        let shown = isAnother ? QuestionOnScreen(id: UUID(), drawnFor: 60_000) : nil
        await harness.coordinator.runTurn(transcript: Self.typed(words), answering: shown)
        // `pendingQuestion` goes on naming an answered question for a moment; this does not.
        #expect(await harness.coordinator.isUnanswered(question))
        #expect(await harness.executor.executedSteps.isEmpty)
        await harness.coordinator.stop()
        await request.value
    }

    @Test("a yes typed to a question drawn too little a while approves nothing", arguments: [849, 0, -20])
    func tooSoon(drawnFor: Int) async {
        let (harness, question, request) = await Self.asking()
        await harness.coordinator.runTurn(transcript: Self.typed("sim"), answering: QuestionOnScreen(id: question, drawnFor: drawnFor))
        #expect(await harness.coordinator.isUnanswered(question))
        #expect(await harness.executor.executedSteps.isEmpty)
        await harness.coordinator.stop()
        await request.value
    }

    /// As the panel of the Mac does it: the words say that they are coming as Enter is pressed, and are read once the keyboard is given
    /// back, which may be after the question came up.
    @Test("a yes entered before the question was on the screen approves nothing, however late it is read", arguments: [false, true])
    func enteredBeforeItWasDrawn(isAskedFor: Bool) async {
        let harness = Self.harness(), coordinator = harness.coordinator
        let (draws, draw) = AsyncStream.makeStream(of: Void.self)
        harness.overlay.onDraw { for await _ in draws { return } }
        let yes = Self.typed("sim")
        if !isAskedFor { coordinator.isComing(yes) }
        let request = Task { await coordinator.runTurn(transcript: LoopTestFixtures.transcript("apaga")) }
        _ = await waitUntil { await coordinator.pendingQuestion != nil }
        let question = await coordinator.pendingQuestion!
        if isAskedFor { coordinator.isComing(yes) }
        draw.yield()
        _ = await waitUntil { await !harness.overlay.confirmationRequests.isEmpty }
        harness.time.advance(by: .milliseconds(200))
        await coordinator.runTurn(transcript: yes)
        #expect(await coordinator.isUnanswered(question))
        #expect(await harness.executor.executedSteps.isEmpty)
        await coordinator.stop()
        await request.value
    }

    @Test("a yes typed to the question on the screen approves it")
    func yesToIt() async {
        let (harness, question, request) = await Self.asking()
        await harness.coordinator.runTurn(transcript: Self.typed("sim"), answering: QuestionOnScreen(id: question, drawnFor: 850))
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
