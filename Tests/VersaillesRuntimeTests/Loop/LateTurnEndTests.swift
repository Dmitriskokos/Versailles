import Testing
import VersaillesCore
import VersaillesTestSupport
@testable import VersaillesRuntime

/// A request that is stopped, or that another takes the place of, may still be on its way back when the new one starts. What it tells
/// then is about itself.
@Suite("Session: an old request that ends late", .timeLimit(.minutes(5)))
struct LateTurnEndTests {
    private let oldAnswer = LoopLatch(), newRoute = LoopLatch()
    private let recent = RecentRequest()
    private let session: LoopTestHarness

    init() {
        session = LoopTestHarness(router: FakeTurnRouter { [oldAnswer, newRoute] transcript, _ in
            guard transcript.text == "pedido antigo" else {
                await newRoute.enterAndWait()
                return .local(steps: [LoopTestFixtures.step(.wait(milliseconds: 10))])
            }
            return .planner(stream: AsyncThrowingStream {
                await oldAnswer.enterAndWait()
                throw CancellationError()
            })
        }, recentRequest: recent)
        // As with a text being typed: whoever comes next waits for all of the old one, so it always ends inside the new one.
        session.executor.changing.update { $0 = true }
    }

    private func say(_ text: String) async { await session.coordinator.handleTranscript(LoopTestFixtures.transcript(text)) }

    private func ends(_ timing: TimingCollector, _ count: Int) async -> [LoopTimingEvent] {
        _ = await waitUntil { await timing.events.filter { $0.stage == .turnFinished }.count >= count }
        return await timing.events.filter { $0.stage == .turnFinished }
    }

    private var remembered: [String] { recent.conversation.exchanges(now: session.time.source.now()).map(\.said) }

    /// `between`: requests that were given up before they began.
    @Test("the request that took its place ends by itself, and is remembered", arguments: [[], ["pedido do meio"]])
    func anotherRequest(between: [String]) async {
        let timing = await TimingCollector(coordinator: session.coordinator)
        await newRoute.open()
        await say("pedido antigo")
        #expect(await oldAnswer.waitUntilEntered())
        for text in between + ["pedido novo"] { await say(text) }
        await oldAnswer.open()

        let ends = await ends(timing, 1)
        #expect(ends.map(\.detail) == ["done"])
        #expect(remembered == ["pedido novo"])
        #expect(await timing.events.filter { $0.stage == .speechEnded && $0.turnID == ends.last?.turnID }.count == 1)
        await session.coordinator.stop()
    }

    @Test("\"para\" ends the old one as ever, and the request said while it stops is another one")
    func aStop() async {
        let timing = await TimingCollector(coordinator: session.coordinator)
        await say("pedido antigo")
        #expect(await oldAnswer.waitUntilEntered())
        let stop = Task { await say("para") }
        #expect(await ends(timing, 1).map(\.detail) == ["interrupted:voice"])
        await say("pedido novo")
        await oldAnswer.open()
        await stop.value
        await newRoute.open()

        let ends = await ends(timing, 2)
        #expect(ends.map(\.detail) == ["interrupted:voice", "done"])
        #expect(Set(ends.map(\.turnID)).count == 2)
        #expect(remembered == ["pedido novo"])
        await session.coordinator.stop()
    }
}
