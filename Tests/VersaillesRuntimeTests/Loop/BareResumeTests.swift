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
        #expect(did.done.isEmpty && did.plays && did.errors.isEmpty && did.lines.contains { $0.contains("actions=[answer]") }, "\(did)")
    }

    private static let blank = AccessibilitySnapshot(
        app: AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 101), windowTitle: "Página",
        elements: [ScreenElement(id: ElementID(rawValue: "window"), role: .window, rawRole: "AXWindow", frame: Rect(x: 0, y: 0, width: 900, height: 600), depth: 0),
                   ScreenElement(id: ElementID(rawValue: "web"), role: .other, rawRole: "AXWebArea", frame: Rect(x: 0, y: 80, width: 900, height: 520), depth: 1),
                   ScreenElement(id: ElementID(rawValue: "text"), role: .staticText, rawRole: "AXStaticText", value: "Olá", frame: Rect(x: 10, y: 100, width: 80, height: 20),
                                 depth: 2)],
        capturedAt: Date(timeIntervalSince1970: 0))

    private func route(_ text: String, pressed: Bool, sound: Bool?) async throws -> (keys: [Action], said: String?) {
        var context = RouterSessionContext(sessionOpen: true, audioPlaying: sound)
        context.playKeyWasPressed = pressed
        let decision = try await TurnRouterEngine().route(
            transcript: LoopTestFixtures.transcript(text), snapshot: Self.blank, screenImage: nil,
            context: context, speculated: nil)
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
        let did = try await route(text, pressed: true, sound: false)
        #expect(did.keys == [ScreenIntentResolver.mediaKey])
    }

    @Test(arguments: [(false, false), (true, nil), (false, nil)] as [(Bool, Bool?)])
    func withNothingKnownToBePausedThePersonIsTold(pressed: Bool, sound: Bool?) async throws {
        let did = try await route("continua", pressed: pressed, sound: sound)
        #expect(did.keys.isEmpty && did.said == SpokenMessages.nothingToResume(), "\(did)")
    }

    /// With no video in sight, a button that plays or goes on may be what the word asks for.
    @Test(arguments: [("continua", "Reproduzir"), ("continue", "Continue"), ("toca", "Play")])
    func aButtonOfTheScreenIsLeftToTheModel(text: String, button: String) async throws {
        var screen = Self.blank
        screen.elements.append(ScreenElement(id: ElementID(rawValue: "button"), role: .button, rawRole: "AXButton", label: button,
                                             frame: Rect(x: 10, y: 140, width: 80, height: 30), actions: ["AXPress"], depth: 2))
        var context = RouterSessionContext(sessionOpen: true, audioPlaying: false)
        context.playKeyWasPressed = true
        let decision = try await TurnRouterEngine().route(
            transcript: LoopTestFixtures.transcript(text), snapshot: screen, screenImage: nil, context: context, speculated: nil)
        if case .steps = decision { Issue.record("\(text) was decided with \(button) there") }
        if case let .planned(stream, _) = decision {
            for try await step in stream {
                if case let .control(.answer(answer)) = step { #expect(answer.text != SpokenMessages.nothingToResume(), "\(text)") }
            }
        }
    }

    /// The whole loop: "pausa a música" presses the key, and "continua" after it presses it again, and only then.
    @Test func afterTheSoundWasPaused() async {
        let key = [ScreenIntentResolver.mediaKey]
        for (first, sound) in [("pausa a música", true), ("aumenta o volume", false)] {
            let pressed = await Self.said([first, "continua"], sound: sound)
            #expect(pressed.filter { key.contains($0) }.count == (sound ? 2 : 0), "\(first) \(pressed)")
        }
    }

    private actor Speakers: MediaPlaybackProbing {
        var playing: Bool
        init(_ playing: Bool) { self.playing = playing }
        func toggle() { playing.toggle() }
        func isAudioPlaying() -> Bool? { playing }
        func isAnySoundPlaying() -> Bool? { playing }
    }

    private static func said(_ texts: [String], sound: Bool) async -> [Action] {
        let engine = TurnRouterEngine(), speakers = Speakers(sound)
        let harness = LoopTestHarness(
            observer: FakeObserver(snapshot: blank),
            router: FakeTurnRouter(routeHandler: { try await engine.route(transcript: $0, context: $1) }),
            executor: FakeStepExecutor(customHandler: { step in
                if step.action == ScreenIntentResolver.mediaKey { await speakers.toggle() }
                return ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: true)
            }),
            mediaPlayback: speakers)
        for text in texts { await harness.coordinator.runTurn(transcript: LoopTestFixtures.asked(text)) }
        let pressed = await harness.executor.executedSteps.map(\.action)
        await harness.coordinator.stop()
        return pressed
    }
}
