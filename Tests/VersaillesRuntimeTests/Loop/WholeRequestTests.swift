import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

@Suite("Names and literals across speech pauses")
struct WholeRequestTests {
    private final class Clock: @unchecked Sendable { var now = ContinuousClock.now }

    /// A whole utterance, then a two-second pause at every possible word boundary.
    private func deliveries(_ text: String, engine: FastPathEngine, names: [String]) -> [[Transcript]] {
        let words = text.split(separator: " ")
        return words.indices.map { cut in
            let clock = Clock()
            var voice = LiveSpeechCoordinator(fastPath: engine, applicationNames: { names }, now: { clock.now })
            var requests: [LiveSpeechRequest] = []
            if cut > 0 {
                var first = ItemRoom.heard(words.prefix(cut).joined(separator: " "))
                first.isFinal = false
                requests += voice.ingest(first)
                clock.now += .seconds(2)
                requests += voice.poll()
            }
            requests += voice.ingest(ItemRoom.heard(text))
            return requests.compactMap {
                switch $0.kind {
                case let .immediate(order), let .clauseTurn(order), let .finalTurn(order): return order
                case .deferred, .finalHandled: return nil
                default:
                    Issue.record("Unexpected handoff for \(text) at \(cut): \($0.kind)")
                    return nil
                }
            }
        }
    }

    @Test func noInnerOrderAndOneOutsideOrder() async throws {
        var seed: UInt64 = 0x22_031
        func pick<T>(_ values: [T]) -> T {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return values[Int(seed >> 32) % values.count]
        }
        let tab = Action.press(try KeyCombo(key: "tab", modifiers: []))
        for i in 0..<12 {
            let english = i.isMultiple(of: 2)
            let (open, video, type, join, inner, key, pause) = english
                ? ("open ", "open the video ", "type ", " and ", "Press Escape", "Press Tab", "pause it")
                : ("abre o ", "abre o vídeo ", "digita ", " e ", "Aperta Esc", "Aperta Tab", "pausa")
            let (left, right) = pick([("‘", "’"), ("'", "'"), ("«", "»"), ("“", "”"), ("\"", "\"")])
            let name = pick(["Atlas", "Cosmos", "Luna"]) + pick([". ", ", "]) + "Play " + left + pick(["Studio", "Music", "Ocean"]) + right + join + inner
            let catalog = [String(name.split(separator: " ")[0].dropLast()), name]
            let apps = InstalledAppResolver(apps: catalog.enumerated().map {
                InstalledApp(displayName: $1, bundleID: "dev.test.app\($0)", path: "/Applications/\($1).app")
            })
            let engine = FastPathEngine(appResolver: apps, system: .mac)
            func read(_ order: Transcript) -> FastPathDecision {
                engine.evaluate(transcript: order, sessionOpen: true, snapshot: nil, lastActionLine: nil)
            }
            let literal = "「" + name + ". " + inner + "」"
            for (request, first) in [(open + name + join + key, Action.openApplication(name: name)),
                                     (type + literal + ". " + key, Action.typeText(text: String(literal.dropFirst().dropLast()), into: nil))] {
                for orders in deliveries(request, engine: engine, names: catalog) {
                    let actions = orders.flatMap { order -> [Action] in
                        let decision = read(order)
                        return decision.actions + (decision.remainder.map { read(ItemRoom.heard($0)).actions } ?? [])
                    }
                    #expect(actions == [first, tab], "\(request) → \(orders.map(\.text)): \(actions)")
                }
            }
            let request = video + name + join + pause
            var page = VideoStand.Page(browser: VideoBrowser.all[0], isList: true, takes: .seconds(1), pageTitle: name)
            page.listTitle = name
            for orders in deliveries(request, engine: engine, names: catalog) {
                #expect(orders.map(\.text) == [request])
                guard let order = orders.first else { continue }
                let result = await VideoSession.say(order.text, page)
                #expect(result.done == ["title0", "video-play"] && !result.plays && result.asked == 0, "\(request): \(result)")
            }
        }
    }
}
