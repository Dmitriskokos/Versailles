import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders

extension TurnRouterEngine {
    /// A bare resume needs a stopped video or a player that is still open. With neither, the key can launch a music application.
    func resumeDecision(
        _ transcript: Transcript, on snapshot: AccessibilitySnapshot?, context: RouterSessionContext, metrics initial: RoutingMetrics
    ) -> RouteDecision? {
        let grammar = FastPathEngine()
        guard grammar.saysResumeAlone(transcript), let snapshot,
              // Of a text just written, which the model goes on with.
              !context.earlier.contains(where: { $0.text != nil }) else { return nil }
        let hasAVideo = PlayerControls.player(in: snapshot) != nil
        // With no video, a button that plays or goes on may be what is meant: that is for the model.
        if !hasAVideo, grammar.seesAButtonThatGoesOn(on: snapshot)
            || !ScreenIntentResolver.buttons(in: snapshot.elements, named: ScreenControlVocabulary.play).isEmpty { return nil }
        func answer(_ text: String) -> RouteDecision {
            .planned(Self.stream(of: [.control(.answer(PlannerAnswer(text: text, readsScreen: false)))]), metrics: initial)
        }
        func local(_ actions: [Action], resumesAPlayer: Bool = false) -> RouteDecision {
            .steps(actions.map { action in
                var step = ActionStep(id: UUID(), action: action, origin: .fastPath,
                                      provenance: Self.provenance(for: action, snapshot: snapshot, snapshotGeneration: context.snapshotGeneration))
                step.movesThePlayer = ScreenIntentResolver.movesThePlayer(action, for: .media(.play), on: snapshot)
                step.resumesAPlayer = resumesAPlayer
                return step
            }, metrics: initial, route: .local)
        }
        if context.videoPlayback == .playing { return answer(SpokenMessages.alreadyPlaying()) }
        switch ScreenIntentResolver(on: plannerPromptBuilder.configuration.system)
            .resolve(.media(.play), on: snapshot, audioPlaying: context.audioPlaying) {
        case .alreadyDone:
            return answer(SpokenMessages.alreadyPlaying())
        case let .actions(actions) where actions != [ScreenIntentResolver.mediaKey]:
            guard case let .performElementAction(id, _)? = actions.first, context.videoPlayback == .stopped(id) else {
                return answer(SpokenMessages.pauseUnknown())
            }
            return local(actions)
        default:
            if hasAVideo { return answer(SpokenMessages.pauseUnknown()) }
            switch context.openPlayer {
            case .playing: return answer(SpokenMessages.alreadyPlaying())
            // Told to play, not toggled: safe even where the sound cannot be heard of.
            case .stopped: return local([ScreenIntentResolver.mediaKey], resumesAPlayer: true)
            case .open where context.audioPlaying == false: return local([ScreenIntentResolver.mediaKey], resumesAPlayer: true)
            case .open, nil: return answer(SpokenMessages.nothingToResume())
            }
        }
    }
}
