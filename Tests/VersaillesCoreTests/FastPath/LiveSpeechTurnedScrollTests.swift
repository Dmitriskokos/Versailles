import Foundation
import Testing
@testable import VersaillesCore

private struct ScrollCatalog: FastPathApplicationResolving {
    func resolveApplication(named name: String) -> FastPathApplication? {
        ["Safari", "Mapas"].first { TextNormalizer.normalize($0) == TextNormalizer.normalize(name) }
            .map { FastPathApplication(displayName: $0, bundleID: "com.example.\($0)") }
    }
    func resolveExactApplication(named name: String) -> FastPathApplication? { resolveApplication(named: name) }
}

/// "Para cima" read as "para baixo" while it was said: the page already rolled the wrong way when the final comes.
@Suite("Live speech scroll that went the other way")
struct LiveSpeechTurnedScrollTests {
    private let engine = FastPathEngine(appResolver: ScrollCatalog())

    private func transcript(_ text: String, final: Bool = false) -> Transcript {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        return Transcript(id: UUID(), text: text, isFinal: final, locale: "pt-BR",
                          startedAt: now, updatedAt: now, providerID: "parakeet-local")
    }

    /// Each partial with a pause after it; what was handed over comes back with the coordinator.
    private func said(_ partials: [String]) -> (LiveSpeechCoordinator, [LiveSpeechRequest]) {
        final class TestClock: @unchecked Sendable { var instant = ContinuousClock.now }
        let clock = TestClock()
        var coordinator = LiveSpeechCoordinator(fastPath: engine, applicationNames: { ["Safari"] }, now: { clock.instant })
        var ran: [LiveSpeechRequest] = []
        for partial in partials {
            _ = coordinator.ingest(transcript(partial))
            clock.instant += .milliseconds(1200)
            ran += coordinator.poll()
        }
        return (coordinator, ran)
    }

    /// Where the page is after these requests, one step down being -1.
    private func steps(_ requests: [LiveSpeechRequest]) -> Int {
        var steps = 0, line: String?
        for case let .immediate(order) in requests.map(\.kind) {
            let decision = engine.evaluate(transcript: order, sessionOpen: true, snapshot: nil, lastActionLine: line)
            guard case let .scroll(_, _, dy)? = decision.actions.first else { continue }
            steps += dy > 0 ? 1 : -1
            line = try? decision.actions.first?.line
        }
        return steps
    }

    @Test(arguments: [
        (["rola para baixo"], "Rola para cima.", 1), (["rola para cima"], "Rola para baixo.", -1),
        (["desce"], "Sobe.", 1), (["scroll down"], "Scroll up.", 1), (["scroll up"], "Scroll down.", -1),
        (["rola para baixo", "rola para baixo, mais"], "Rola para cima, mais.", 2),
    ])
    func theFinalSideIsWhereThePageGoes(partials: [String], final: String, expected: Int) {
        var (coordinator, ran) = said(partials)
        #expect(steps(ran) == (expected > 0 ? -ran.count : ran.count), "\(ran.map(\.detail))")
        let result = coordinator.ingest(transcript(final, final: true))
        #expect(steps(ran + result) == expected, "\(result.map(\.kind))")
        #expect(result.last?.kind == .finalHandled, "\(result.map(\.kind))")
    }

    @Test func theRestOfTheSentenceIsKept() {
        var (coordinator, ran) = said(["rola para baixo"])
        let result = coordinator.ingest(transcript("Rola para cima e abre o Safari.", final: true))
        #expect(steps(ran + result) == 1, "\(result.map(\.kind))")
        guard case let .finalTurn(rest)? = result.last?.kind else {
            Issue.record("the rest was lost: \(result.map(\.kind))")
            return
        }
        #expect(rest.text == "e abre o Safari.")
    }

    @Test func theSameSideIsNotScrolledAgain() {
        var (coordinator, _) = said(["rola para baixo"])
        #expect(coordinator.ingest(transcript("Rola para baixo.", final: true)).map(\.kind) == [.finalHandled])
    }

    @Test func aFinalThatAsksForSomethingElseStillStops() {
        var (coordinator, _) = said(["rola para baixo"])
        let result = coordinator.ingest(transcript("Abre o Safari.", final: true))
        guard case .corrected? = result.first?.kind else {
            Issue.record("not corrected: \(result.map(\.kind))")
            return
        }
        #expect(result.count == 1)
    }

    /// A later clause the final changed: nothing more runs, not even the way back.
    @Test func nothingRunsWhenAnotherPartAlsoChanged() {
        var (coordinator, ran) = said(["rola para baixo", "rola para baixo e abre o Safari"])
        #expect(ran.count == 2)
        let result = coordinator.ingest(transcript("Rola para cima e abre o Mapas.", final: true))
        guard case .corrected? = result.first?.kind else {
            Issue.record("not corrected: \(result.map(\.kind))")
            return
        }
        #expect(result.count == 1)
    }
}
