import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime

/// "Continua" and "toca", said alone, go on with what is stopped, and never open an application to do it.
@Suite("Going on, said alone", .timeLimit(.minutes(5)))
struct BareResumeTests {
    @Test("the stopped video plays by its own button", arguments: VideoBrowser.all)
    func plays(browser: VideoBrowser) async {
        for text in ["continua", "toca", "continue"] {
            let did = await VideoSession.say(text, .init(browser: browser, second: 60, plays: false))
            #expect(did.done == ["video-play"] && did.plays && did.errors.isEmpty && did.asked == 0, "\(text) \(did)")
        }
    }

    @Test("one that plays already is left alone", arguments: VideoBrowser.all)
    func leftAlone(browser: VideoBrowser) async {
        let did = await VideoSession.say("continua", .init(browser: browser, second: 60, plays: true))
        #expect(did.done.isEmpty && did.plays && did.shown.contains(SpokenMessages.alreadyPlaying()), "\(did)")
    }

    private static let blank = AccessibilitySnapshot(
        app: AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 101), windowTitle: "Página",
        elements: [ScreenElement(id: ElementID(rawValue: "window"), role: .window, rawRole: "AXWindow", frame: Rect(x: 0, y: 0, width: 900, height: 600), depth: 0),
                   ScreenElement(id: ElementID(rawValue: "web"), role: .other, rawRole: "AXWebArea", frame: Rect(x: 0, y: 80, width: 900, height: 520), depth: 1),
                   ScreenElement(id: ElementID(rawValue: "text"), role: .staticText, rawRole: "AXStaticText", value: "Olá", frame: Rect(x: 10, y: 100, width: 80, height: 20),
                                 depth: 2)],
        capturedAt: Date(timeIntervalSince1970: 0))

    private func route(_ text: String, after line: String?, sound: Bool?) async throws -> (keys: [Action], said: String?) {
        let decision = try await TurnRouterEngine().route(
            transcript: LoopTestFixtures.transcript(text), snapshot: Self.blank, screenImage: nil,
            context: RouterSessionContext(sessionOpen: true, lastActionLine: line, audioPlaying: sound), speculated: nil)
        switch decision {
        case let .steps(steps, _, _): return (steps.map(\.action), nil)
        case let .planned(stream, _):
            for try await step in stream {
                if case let .control(.answer(answer)) = step { return ([], answer.text) }
            }
            return ([], nil)
        default: return ([], nil)
        }
    }

    @Test(arguments: ["continua", "toca"])
    func theSoundARequestPausedPlaysAgain(text: String) async throws {
        let did = try await route(text, after: ScreenIntentResolver.mediaKey.line, sound: false)
        #expect(did.keys == [ScreenIntentResolver.mediaKey])
    }

    @Test(arguments: [(nil, false), ("press media-play-pause", nil), ("scroll focused 0 -400", false)] as [(String?, Bool?)])
    func withNothingKnownToBePausedThePersonIsTold(line: String?, sound: Bool?) async throws {
        let did = try await route("continua", after: line, sound: sound)
        #expect(did.keys.isEmpty && did.said == SpokenMessages.nothingToResume(), "\(did)")
    }
}
