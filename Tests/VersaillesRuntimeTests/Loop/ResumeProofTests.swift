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

    @Test(arguments: [nil, .playing, .open] as [OpenPlayer?])
    func aFailedPlayDoesNotAuthorizeAToggle(after: OpenPlayer?) async throws {
        let player = Player(after: after)
        let screen = VideoBrowser.all[0].page("Page", [])
        var context = RouterSessionContext(sessionOpen: true, audioPlaying: false)
        context.openPlayer = await player.openPlayer()
        let route = try await TurnRouterEngine().route(
            transcript: LoopTestFixtures.transcript("continua"), snapshot: screen, screenImage: nil, context: context, speculated: nil)
        guard case let .steps(steps, _, _) = route, let step = steps.first, step.resumesAPlayer else {
            Issue.record("Expected a direct resume")
            return
        }
        let input = FakeInputDriver()
        let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [screen.app]),
                                      accessibility: FakeAccessibilityReader(snapshots: [screen], frontmost: screen.app), players: player)
        let result = await executor.executeStep(step, approvedTarget: screen.elements.last)
        #expect(input.recordedPrimitives().isEmpty && !result.effectApplied && result.outcome != .success)
    }

    @Test(arguments: [HostSystem.mac, .windows], [(true, false), (false, true), (false, false)])
    func theApplicationMustStillBeOpenAndStopped(system: HostSystem, changes: (closed: Bool, playing: Bool)) async throws {
        let screen = VideoBrowser.all[0].page("Page", [])
        let app = AppRef(bundleID: system == .mac ? "com.spotify.client" : "Spotify.exe", name: "Spotify", pid: 42)
        let applications = FakeApplicationController(runningApplications: [screen.app, app])
        var context = RouterSessionContext(sessionOpen: true, audioPlaying: false)
        context.openPlayer = .open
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
        if changes.closed || changes.playing {
            #expect(input.recordedPrimitives().isEmpty && !result.effectApplied && result.outcome != .success)
        } else {
            #expect(input.recordedPrimitives().count == 1 && result.effectApplied && result.outcome == .success)
        }
    }
}
