import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders

extension TurnRouterEngine {
    /// A bare resume can also go back to a recent pause made by the media key.
    /// Without a media request the words may belong to the page or the preceding text.
    func resumeDecision(
        _ transcript: Transcript, on snapshot: AccessibilitySnapshot?, context: RouterSessionContext, metrics initial: RoutingMetrics
    ) -> RouteDecision? {
        let grammar = FastPathEngine()
        guard grammar.saysResumeAlone(transcript), let snapshot,
              // Of a text just written, which the model goes on with.
              !context.earlier.contains(where: { $0.text != nil }) else { return nil }
        let video = PlayerControls.player(in: snapshot)
        // With no video, a button that plays or goes on may be what is meant: that is for the model.
        if video == nil, grammar.seesAButtonThatGoesOn(on: snapshot)
            || !ScreenIntentResolver.buttons(in: snapshot.elements, named: ScreenControlVocabulary.play).isEmpty { return nil }
        let languages = answerLanguages ?? Locale.preferredLanguages
        func answer(_ text: String) -> RouteDecision {
            .planned(Self.stream(of: [.control(.answer(PlannerAnswer(text: text, readsScreen: false)))]), metrics: initial)
        }
        func local(_ actions: [Action], pause: MediaKeyPause? = nil) -> RouteDecision {
            .steps(actions.map { action in
                var step = ActionStep(id: UUID(), action: action, origin: .fastPath,
                                      provenance: Self.provenance(for: action, snapshot: snapshot, snapshotGeneration: context.snapshotGeneration))
                step.movesThePlayer = ScreenIntentResolver.movesThePlayer(action, for: .media(.play), on: snapshot)
                step.resumesAPlayer = true
                step.resumesAPause = pause
                if case .silent = context.videoPlayback, let frame = video?.frame {
                    step.silentPlayerFrame = frame
                    step.playerReadAt = snapshot.capturedAt
                    step.resumePosition = VideoPlayback.position(on: snapshot, in: frame)
                }
                return step
            }, metrics: initial, route: .local)
        }
        func unknown() -> RouteDecision { answer(SpokenMessages.pauseUnknown(preferredLanguages: languages)) }
        if context.videoPlayback == .playing { return answer(SpokenMessages.alreadyPlaying(preferredLanguages: languages)) }
        // A just-paused browser can keep its audio output open after the media key.
        let residualSound = video == nil && context.audioPlaying == true && context.mediaKeyPause?.allows(true) == true
        switch ScreenIntentResolver(on: plannerPromptBuilder.configuration.system)
            .resolve(.media(.play), on: snapshot, audioPlaying: residualSound ? false : context.audioPlaying) {
        case .alreadyDone:
            return answer(SpokenMessages.alreadyPlaying(preferredLanguages: languages))
        case let .actions(actions) where actions != [ScreenIntentResolver.mediaKey]:
            guard case let .performElementAction(id, _)? = actions.first,
                  context.videoPlayback == .stopped(id) || context.videoPlayback == .silent(id) && video?.frame != nil else { return unknown() }
            return local(actions)
        default:
            if video != nil { return unknown() }
            switch context.openPlayer {
            case .playing: return answer(SpokenMessages.alreadyPlaying(preferredLanguages: languages))
            case .stopped: return local([ScreenIntentResolver.mediaKey])
            case .open, nil:
                guard let pause = context.mediaKeyPause else { return context.openPlayer == nil ? nil : unknown() }
                guard pause.allows(context.audioPlaying), pause.isCurrent else { return unknown() }
                return local([ScreenIntentResolver.mediaKey], pause: pause)
            }
        }
    }
}
