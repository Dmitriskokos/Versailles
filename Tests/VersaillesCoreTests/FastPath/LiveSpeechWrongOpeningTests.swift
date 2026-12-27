import Foundation
import Testing
@testable import VersaillesCore

private struct TwoApps: FastPathApplicationResolving {
    func resolveApplication(named name: String) -> FastPathApplication? { resolveExactApplication(named: name) }
    func resolveExactApplication(named name: String) -> FastPathApplication? {
        ["Contas", "Mapas"].first { TextNormalizer.normalize($0) == TextNormalizer.normalize(name) }
            .map { FastPathApplication(displayName: $0, bundleID: "com.example.\($0)") }
    }
}

/// The app opened while the sentence was being said is not the one its final names.
@Suite("Live speech wrong opening")
struct LiveSpeechWrongOpeningTests {
    private func transcript(_ text: String, final: Bool = false) -> Transcript {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        return Transcript(id: UUID(), text: text, isFinal: final, locale: "pt-BR",
                          startedAt: now, updatedAt: now, providerID: "parakeet-local")
    }

    private func opened(_ partial: String) -> LiveSpeechCoordinator {
        final class TestClock: @unchecked Sendable { var instant = ContinuousClock.now }
        let clock = TestClock()
        var coordinator = LiveSpeechCoordinator(fastPath: FastPathEngine(appResolver: TwoApps()), applicationNames: { ["Contas", "Mapas"] },
                                                now: { clock.instant })
        _ = coordinator.ingest(transcript(partial))
        clock.instant += .milliseconds(1200)
        #expect(coordinator.poll().map(\.clause) == [.open], "\(partial)")
        return coordinator
    }

    @Test(arguments: [
        ("abre o Contas", "Abre o Mapas.", "Abre o Mapas."),
        ("abre o Contas", "Abre o Mapas e escreve bom dia.", "Abre o Mapas e escreve bom dia."),
        ("open Contas", "Open Mapas.", "Open Mapas."),
    ])
    func theFinalGoesOnInItsPlace(partial: String, final: String, rest: String) {
        var coordinator = opened(partial)
        let result = coordinator.ingest(transcript(final, final: true))
        guard case let .finalTurn(turn)? = result.first?.kind else {
            Issue.record("it stopped: \(result.map(\.detail))")
            return
        }
        #expect(result.count == 1)
        #expect(turn.text == rest)
        #expect(turn.replacedOpening?.name == "Contas")
        #expect(result.first?.skippedClauses == 0)
    }

    @Test func theSameAppIsNoOtherOne() {
        var coordinator = opened("abre o Contas")
        #expect(coordinator.ingest(transcript("Abra o Contas.", final: true)).map(\.kind) == [.finalHandled])
    }

    @Test func aFinalThatOpensNothingStillStops() {
        var coordinator = opened("abre o Contas")
        let result = coordinator.ingest(transcript("Rola para baixo agora mesmo.", final: true))
        guard case .corrected? = result.first?.kind else {
            Issue.record("not corrected: \(result.map(\.kind))")
            return
        }
    }
}
