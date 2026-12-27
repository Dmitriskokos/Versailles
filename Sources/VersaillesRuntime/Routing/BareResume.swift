import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders

extension TurnRouterEngine {
    /// "Continua" said alone: the stopped video in front plays, or the sound this Mac paused, or a known player that is open. With none
    /// of them the person is told: the play key goes to any player of the system, and with none it opens the music application. Nil when
    /// the words may be of something else.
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
        if context.videoPlays { return answer(SpokenMessages.alreadyPlaying()) }
        switch ScreenIntentResolver(on: plannerPromptBuilder.configuration.system)
            .resolve(.media(.play), on: snapshot, audioPlaying: context.audioPlaying) {
        case .alreadyDone:
            return answer(SpokenMessages.alreadyPlaying())
        case let .actions(actions) where actions != [ScreenIntentResolver.mediaKey]:
            return local(actions)
        // A muted video has no button for it: what the key paused is what is in front.
        case .actions where hasAVideo && context.audioPlaying == false && context.pausePending && context.openPlayer != .playing:
            return local([ScreenIntentResolver.mediaKey])
        default:
            // A video that shows no button to play it, or two that are stopped, is for the model.
            if hasAVideo { return nil }
            // What a player says of itself comes before what was paused.
            switch context.openPlayer {
            case .playing: return answer(SpokenMessages.alreadyPlaying())
            // Told to play, not toggled: safe even where the sound cannot be heard of.
            case .stopped: return local([ScreenIntentResolver.mediaKey], resumesAPlayer: true)
            // The key toggles: only into known silence, for a player that is open or what the key itself paused.
            case .open where context.audioPlaying == false: return local([ScreenIntentResolver.mediaKey])
            case nil where context.audioPlaying == false && context.pausePending: return local([ScreenIntentResolver.mediaKey])
            case .open, nil: return answer(SpokenMessages.nothingToResume())
            }
        }
    }
}
