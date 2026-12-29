import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport
@testable import VersaillesRuntime

@Suite("Proof before resuming")
struct ResumeProofTests {
    enum Condition: CaseIterable, Sendable {
        case muted, unknownAudio, stale
    }

    @Test(arguments: VideoBrowser.all, Condition.allCases)
    func aPlayingVideoIsNeverToggled(browser: VideoBrowser, condition: Condition) async {
        for text in BareResumeDoubtTests.words {
            let page = VideoStand.Page(browser: browser, second: 60, alwaysSaysPlay: true,
                                       barStaysOld: condition == .stale, muted: condition == .muted, offersSound: condition == .muted)
            let did = await VideoSession.say(text, page, soundIsKnown: condition != .unknownAudio)
            let reply = condition == .stale ? SpokenMessages.pauseUnknown() : SpokenMessages.alreadyPlaying()
            #expect(did.lines.contains { $0.contains("actions=[answer] chars=\(reply.count)") })
            #expect(did.done.isEmpty && did.plays && did.errors.isEmpty, "\(text) \(browser.testDescription) \(condition) \(did.done)")
        }
    }

    @Test(arguments: VideoBrowser.all, [false, true])
    func silenceCannotProveAPause(browser: VideoBrowser, showsBar: Bool) async {
        let page = VideoStand.Page(browser: browser, second: 60, alwaysSaysPlay: true, tellsTime: showsBar, barStaysOld: true, muted: true,
                                   offersSound: true)
        let did = await VideoSession.say("continua", page)
        #expect(did.done.isEmpty && did.plays && did.errors.isEmpty)
        #expect(did.lines.contains { $0.contains("actions=[answer] chars=\(SpokenMessages.pauseUnknown().count)") })
    }

    private actor Player: PlayerTelling {
        var state: OpenPlayer? = .stopped
        let after: OpenPlayer?
        init(after: OpenPlayer?) { self.after = after }
        func openPlayer() -> OpenPlayer? { state }
        func play() -> PlayResult {
            state = after
            return .failed
        }
    }

    @Test(arguments: [nil, .playing, .open, .stopped] as [OpenPlayer?], ["continua", "continue"])
    func aFailedPlayDoesNotAuthorizeAToggle(after: OpenPlayer?, text: String) async throws {
        let player = Player(after: after)
        let screen = VideoBrowser.all[0].page("Page", [])
        var context = RouterSessionContext(sessionOpen: true, audioPlaying: false)
        context.openPlayer = await player.openPlayer()
        let route = try await TurnRouterEngine().route(
            transcript: LoopTestFixtures.transcript(text), snapshot: screen, screenImage: nil, context: context, speculated: nil)
        guard case let .steps(steps, _, _) = route, let step = steps.first, step.resumesAPlayer else {
            Issue.record("Expected a direct resume")
            return
        }
        let input = FakeInputDriver()
        let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [screen.app]),
                                      accessibility: FakeAccessibilityReader(snapshots: [screen], frontmost: screen.app), players: player,
                                      mediaPlayback: FakeMediaPlayback(playing: true), system: .linux)
        let result = await executor.executeStep(step, approvedTarget: screen.elements.last)
        #expect(input.recordedPrimitives().isEmpty && !result.effectApplied && result.outcome != .success)
    }

    @Test(arguments: systems, [(true, false), (false, true), (false, false)])
    func aMissingDirectPlayerNeverFallsBackToTheApplication(system: HostSystem, changes: (closed: Bool, playing: Bool)) async throws {
        let screen = VideoBrowser.all[0].page("Page", [])
        let app = AppRef(bundleID: system == .mac ? "com.spotify.client" : "Spotify.exe", name: "Spotify", pid: 42)
        let applications = FakeApplicationController(runningApplications: [screen.app, app])
        var context = RouterSessionContext(sessionOpen: true, audioPlaying: false)
        context.openPlayer = .stopped
        let route = try await TurnRouterEngine().route(
            transcript: LoopTestFixtures.transcript("continue"), snapshot: screen, screenImage: nil, context: context, speculated: nil)
        guard case let .steps(steps, _, _) = route, let step = steps.first else {
            Issue.record("Expected a local resume")
            return
        }
        if changes.closed { try await applications.quit(app, launchedSince: .distantPast) }
        let input = FakeInputDriver()
        let executor = ActionExecutor(input: input, applications: applications,
                                      accessibility: FakeAccessibilityReader(snapshots: [screen], frontmost: screen.app),
                                      mediaPlayback: FakeMediaPlayback(playing: changes.playing), system: system)
        let result = await executor.executeStep(step, approvedTarget: screen.elements.last)
        #expect(input.recordedPrimitives().isEmpty && !result.effectApplied && result.outcome != .success)
    }

    @Test(arguments: systems, ["continua", "continue"])
    func onlyAKnownSilenceResumesThePause(system: HostSystem, text: String) async throws {
        let screen = VideoBrowser.all[0].page("Page", [])
        for player in [OpenPlayer.open, nil] {
            var context = RouterSessionContext(sessionOpen: true, audioPlaying: nil)
            context.openPlayer = player
            context.mediaKeyPause = MediaKeyPause(programs: [screen.app.pid]) { _ in true }
            let engine = TurnRouterEngine(fastPath: FastPathEngine(system: system),
                                          plannerPromptBuilder: PlannerPromptBuilder(configuration: .init(isWindows: system == .windows, isLinux: system == .linux)))
            let route = try await engine.route(transcript: LoopTestFixtures.transcript(text), snapshot: screen, screenImage: nil, context: context, speculated: nil)
            guard case let .planned(stream, _) = route else {
                Issue.record("Expected an answer without a media key")
                continue
            }
            var said: String?
            for try await step in stream {
                if case let .control(.answer(answer)) = step { said = answer.text }
            }
            #expect(said == SpokenMessages.pauseUnknown())
            context.audioPlaying = false
            let resume = try await engine.route(transcript: LoopTestFixtures.transcript(text), snapshot: screen, screenImage: nil, context: context, speculated: nil)
            guard case let .steps(steps, _, _) = resume else { Issue.record("Expected the media key"); continue }
            #expect(steps.map(\.action) == [ScreenIntentResolver.mediaKey] && steps.first?.resumesAPause === context.mediaKeyPause)
        }
    }

    private static let systems: [HostSystem] = [.mac, .windows, .linux]

    @Test(arguments: systems, [false, true])
    func fixedPlayButton(system: HostSystem, english: Bool) async {
        let browser = VideoBrowser(kind: .chrome, english: english)
        for (clock, muted, speed) in [(false, true, 1.0), (true, true, 1.0), (true, false, 0.5), (true, false, 1.0)] {
            let page = VideoStand.Page(browser: browser, second: 60, playbackRate: speed, alwaysSaysPlay: true,
                                       tellsTime: clock, barSaysTheWhole: true, muted: muted)
            let did = await VideoSession.say(english ? "continue" : "continua", page, system: system)
            // A silent track with no mute indicator looks exactly like a pause.
            if muted {
                #expect(did.done == ["video-play"] && !did.plays)
                #expect(await page.settledAtOnce(system) == .silent(ElementID(rawValue: "video-play")))
                continue
            }
            let reply = clock && speed == 1 ? SpokenMessages.alreadyPlaying() : SpokenMessages.pauseUnknown()
            #expect(did.done.isEmpty && did.plays && did.errors.isEmpty, "\(clock) \(muted) \(speed) \(did.done)")
            #expect(did.lines.contains { $0.contains("actions=[answer] chars=\(reply.count)") })
        }
    }

    @Test(arguments: systems, [false, true])
    func pausedVideos(system: HostSystem, english: Bool) async {
        let browser = VideoBrowser(kind: .chrome, english: english)
        let text = english ? "continue" : "continua"
        for (fixed, clock) in [(true, false), (true, true), (false, true)] {
            let page = VideoStand.Page(browser: browser, second: 60, plays: false, alwaysSaysPlay: fixed ? true : nil,
                                       tellsTime: clock, barSaysTheWhole: fixed)
            let did = await VideoSession.say(text, page, system: system)
            #expect(did.done == ["video-play"] && did.plays && did.errors.isEmpty, "\(fixed) \(clock) \(did.done)")
            #expect(did.asked == 0 && did.confirmations == 0)
            #expect(await page.settledAtOnce(system) == .silent(ElementID(rawValue: "video-play")), "\(fixed) \(clock)")
        }
        let down = VideoStand.Page(browser: browser, second: 60, plays: false, alwaysSaysPlay: true, saysItIsDown: true)
        let declared = await VideoSession.say(text, down, system: system)
        let changed = await VideoSession.say(text, .init(browser: browser, second: 60), after: [english ? "pause the video" : "pausa o vídeo"], system: system)
        #expect(await down.settledAtOnce(system) == .stopped(ElementID(rawValue: "video-play")))
        let playing = await VideoStand(.init(browser: browser, second: 60), time: PassingTime()).snapshot
        let paused = VideoStand.Page(browser: browser, second: 60, plays: false)
        #expect(await paused.settledAtOnce(system, previous: PauseButton(on: playing, named: ScreenControlVocabulary.pause))
            == .stopped(ElementID(rawValue: "video-play")))
        #expect(declared.done == ["video-play"] && declared.plays && declared.asked == 0 && declared.confirmations == 0)
        #expect(changed.done == ["video-play", "video-play"] && changed.plays && changed.asked == 0 && changed.confirmations == 0)
    }

    @Test(arguments: systems, [false, true])
    func recheckPressedState(system: HostSystem, english: Bool) async throws {
        let browser = VideoBrowser(kind: .chrome, english: english)
        let stand = VideoStand(.init(browser: browser, second: 60, plays: false, alwaysSaysPlay: true, saysItIsDown: true), time: PassingTime())
        let screen = await stand.snapshot
        var context = RouterSessionContext(sessionOpen: true, audioPlaying: false)
        context.videoPlayback = await VideoPlayback.read(on: screen, audioPlaying: false, system: system, clock: PassingTime().source, read: { screen })
        let engine = TurnRouterEngine(fastPath: FastPathEngine(system: system),
                                      plannerPromptBuilder: PlannerPromptBuilder(configuration: .init(isWindows: system == .windows, isLinux: system == .linux)))
        let transcript = LoopTestFixtures.transcript(english ? "continue" : "continua", locale: english ? "en-US" : "pt-BR")
        let route = try await engine.route(transcript: transcript, snapshot: screen, screenImage: nil, context: context, speculated: nil)
        guard case let .steps(steps, _, _) = route, var step = steps.first,
              case let .performElementAction(id, name) = step.action, let target = screen.elements.first(where: { $0.id == id }) else {
            Issue.record("Expected the play button")
            return
        }
        for state in ["0", "1", nil] as [String?] {
            let reader = LiveTreeAccessibilityReader(app: screen.app, nodes: [.init(key: "play", element: target)])
            let approved = reader.capture().elements[0]
            reader.withState { $0.nodes[0].element.value = state }
            let input = FakeInputDriver()
            let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [screen.app]),
                                          accessibility: reader, mediaPlayback: FakeMediaPlayback(playing: state == "1"), system: system)
            step.action = .performElementAction(approved.id, name: name)
            let result = await executor.executeStep(step, approvedTarget: approved)
            #expect(reader.effects.count == (state == "0" ? 1 : 0) && input.recordedPrimitives().isEmpty)
            #expect(result.effectApplied == (state == "0"))
        }
    }

    @Test func controlsAreFreshForLessThanAQuarterSecond() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(VideoPlayback.recent(now.addingTimeInterval(-0.249), at: now))
        #expect(!VideoPlayback.recent(now.addingTimeInterval(-0.250), at: now))
        #expect(!VideoPlayback.recent(now.addingTimeInterval(1), at: now))
        #expect(!VideoPlayback.recent(nil, at: now))
    }

    @Test(arguments: systems, [false, true])
    func silenceIsCheckedAtTheButton(system: HostSystem, english: Bool) async throws {
        let browser = VideoBrowser(kind: .chrome, english: english)
        let screen = await VideoStand(.init(browser: browser, second: 60, plays: false), time: PassingTime()).snapshot
        var context = RouterSessionContext(sessionOpen: true, audioPlaying: false)
        context.videoPlayback = await VideoPlayback.read(on: screen, audioPlaying: false, system: system, clock: PassingTime().source, read: { screen })
        let engine = TurnRouterEngine(fastPath: FastPathEngine(system: system),
                                      plannerPromptBuilder: PlannerPromptBuilder(configuration: .init(isWindows: system == .windows, isLinux: system == .linux)))
        let transcript = LoopTestFixtures.transcript(english ? "continue" : "continua")
        let route = try await engine.route(transcript: transcript, snapshot: screen, screenImage: nil, context: context, speculated: nil)
        guard case let .steps(steps, _, _) = route, let step = steps.first,
              case let .performElementAction(id, _) = step.action, let button = screen.elements.first(where: { $0.id == id }) else {
            Issue.record("Expected the play button")
            return
        }
        // The reading is a moment old by the test's own clock, however long a busy computer takes to get to the press.
        let readAt = screen.capturedAt
        for (changed, sound) in [(false, false), (true, false), (false, true)] {
            let live = changed ? await VideoStand(.init(browser: browser, second: 60, plays: true), time: PassingTime()).snapshot : screen
            let reader = FakeAccessibilityReader(snapshots: [live], frontmost: screen.app)
            let executor = ActionExecutor(input: FakeInputDriver(), applications: FakeApplicationController(runningApplications: [screen.app]),
                                          accessibility: reader, mediaPlayback: FakeMediaPlayback(playing: sound), system: system,
                                          now: { readAt.addingTimeInterval(0.1) })
            let result = await executor.executeStep(step, approvedTarget: button)
            #expect(reader.recordedQueries().isEmpty)
            #expect(result.effectApplied == (!changed && !sound))
        }

        let unavailable = LiveTreeAccessibilityReader(app: screen.app, nodes: [.init(key: "play", element: button)])
        let approved = unavailable.capture().elements[0]
        unavailable.withState { $0.snapshotError = .system(operation: "snapshot", code: 1) }
        var retry = step
        retry.action = .performElementAction(approved.id, name: "AXPress")
        for sound in [true, false] {
            let executor = ActionExecutor(input: FakeInputDriver(), applications: FakeApplicationController(runningApplications: [screen.app]),
                                          accessibility: unavailable, mediaPlayback: FakeMediaPlayback(playing: sound), system: system)
            let result = await executor.executeStep(retry, approvedTarget: approved)
            #expect(result.effectApplied == !sound)
        }
        #expect(unavailable.effects.map(\.key) == ["play"])

        let advanced = await VideoStand(.init(browser: browser, second: 61, plays: false), time: PassingTime()).snapshot
        let muted = await VideoStand(.init(browser: browser, second: 60, plays: false, offersSound: true), time: PassingTime()).snapshot
        let checks: [(AccessibilitySnapshot, Bool?, Bool)] = [
            (screen, false, true), (screen, true, false), (screen, nil, false), (advanced, false, false), (muted, false, false)
        ]
        for (live, sound, presses) in checks {
            let reader = FakeAccessibilityReader(snapshots: [live], frontmost: screen.app)
            let executor = ActionExecutor(input: FakeInputDriver(), applications: FakeApplicationController(runningApplications: [screen.app]),
                                          accessibility: reader, mediaPlayback: sound.map { FakeMediaPlayback(playing: $0) }, system: system)
            let result = await executor.executeStep(step, approvedTarget: button)
            #expect(result.effectApplied == presses)
        }
    }

    @Test(arguments: ["continua", "continue"])
    func aFailedResumeEndsTheTurn(text: String) async {
        let router = FakeTurnRouter { _, _ in
            var step = ActionStep(id: UUID(), action: ScreenIntentResolver.mediaKey, origin: .fastPath)
            step.resumesAPlayer = true
            return .local(steps: [step])
        }
        let harness = LoopTestHarness(router: router, executor: FakeStepExecutor(customHandler: { step in
            ActionExecutionResult(step: step, outcome: .failed(reason: SpokenMessages.pauseUnknown()), duration: .zero, effectApplied: false)
        }))
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.asked(text))
        #expect(await harness.executor.executedSteps.count == 1)
        #expect(await router.routedTranscripts.count == 1)
        #expect(await router.continuationContexts.isEmpty)
        #expect(await harness.overlay.answers.map(\.text) == [SpokenMessages.pauseUnknown()])
        #expect(await harness.voice.spokenTexts == [SpokenMessages.pauseUnknown()])
        await harness.coordinator.stop()
    }

    @Test(arguments: VideoBrowser.all)
    func aNewReadingCanRenumberTheSameButton(browser: VideoBrowser) async throws {
        var playing = await VideoStand(.init(browser: browser, second: 60), time: PassingTime()).snapshot
        var paused = await VideoStand(.init(browser: browser, second: 60, plays: false), time: PassingTime()).snapshot
        let before = try #require(playing.elements.firstIndex { $0.id.rawValue == "video-play" })
        let after = try #require(paused.elements.firstIndex { $0.id.rawValue == "video-play" })
        playing.elements[before].id = ElementID(rawValue: "e67")
        let current = ElementID(rawValue: "e71")
        paused.elements[after].id = current
        let previous = PauseButton(on: playing, named: ScreenControlVocabulary.pause)
        let state = await VideoPlayback.read(on: paused, audioPlaying: true, system: .mac, clock: PassingTime().source,
                                             previous: previous, read: { nil })
        #expect(state == .stopped(current))
    }

    @Test(arguments: [false, true])
    func aTabsSoundIndicatorMayDisappearAfterPausing(english: Bool) async throws {
        let browser = VideoBrowser(kind: .chrome, english: english)
        var playing = await VideoStand(.init(browser: browser, second: 60), time: PassingTime()).snapshot
        var paused = await VideoStand(.init(browser: browser, second: 60, plays: false), time: PassingTime()).snapshot
        let title = english ? "Episode 2" : "Episódio 2"
        playing.windowTitle = title + (english ? " - Audio playing" : " - Reprodução de áudio") + " - Google Chrome"
        paused.windowTitle = title + " - Google Chrome"
        let previous = try #require(PauseButton(on: playing, named: ScreenControlVocabulary.pause))
        let state = await VideoPlayback.read(on: paused, audioPlaying: true, system: .mac, clock: PassingTime().source,
                                             previous: previous, read: { nil })
        #expect(state == .stopped(ElementID(rawValue: "video-play")))
        paused.windowTitle = (english ? "Episode 3" : "Episódio 3") + " - Google Chrome"
        #expect(PauseButton(on: paused, named: ScreenControlVocabulary.play) != previous)
    }

    @Test(arguments: VideoBrowser.all)
    func anotherPageDoesNotInheritTheButton(browser: VideoBrowser) async {
        var playing = await VideoStand(.init(browser: browser, second: 60), time: PassingTime()).snapshot
        playing.pageFingerprint = 1
        let previous = PauseButton(on: playing, named: ScreenControlVocabulary.pause)
        var other = await VideoStand(.init(browser: browser, second: 60, alwaysSaysPlay: true, muted: true), time: PassingTime()).snapshot
        other.pageFingerprint = 2
        let state = await VideoPlayback.read(on: other, audioPlaying: nil, system: .mac, clock: PassingTime().source, previous: previous, read: { nil })
        #expect(previous != nil && state == .unproven)
    }
}
