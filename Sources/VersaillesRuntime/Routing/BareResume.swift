import VersaillesCore
import VersaillesPlatform
import VersaillesProviders

extension TurnRouterEngine {
    /// "Continua" said alone: the stopped player in front plays, or the sound a request just paused. With neither, the person is told: the
    /// play key goes to any player of the system, and with none it opens the music application. Nil when the words are of something else.
    func resumeDecision(
        _ transcript: Transcript, on snapshot: AccessibilitySnapshot?, context: RouterSessionContext, metrics initial: RoutingMetrics
    ) -> RouteDecision? {
        let grammar = FastPathEngine()
        guard grammar.saysResumeAlone(transcript), let snapshot,
              // Of a text just written, which the model goes on with.
              !context.earlier.contains(where: { $0.text != nil }), !grammar.seesAButtonThatGoesOn(on: snapshot) else { return nil }
        func answer(_ text: String) -> RouteDecision {
            .planned(Self.stream(of: [.control(.answer(PlannerAnswer(text: text, readsScreen: false)))]), metrics: initial)
        }
        let resolved = ScreenIntentResolver(on: plannerPromptBuilder.configuration.system)
            .resolve(.media(.play), on: snapshot, audioPlaying: context.audioPlaying)
        switch resolved {
        case .alreadyDone:
            return answer(SpokenMessages.alreadyPlaying())
        case let .actions(actions):
            guard actions != [ScreenIntentResolver.mediaKey]
                    || context.audioPlaying == false && context.lastActionLine == ScreenIntentResolver.mediaKey.line else {
                return answer(SpokenMessages.nothingToResume())
            }
            let steps = actions.map { action in
                var step = ActionStep(id: UUID(), action: action, origin: .fastPath,
                                      provenance: Self.provenance(for: action, snapshot: snapshot, snapshotGeneration: context.snapshotGeneration))
                step.movesThePlayer = ScreenIntentResolver.movesThePlayer(action, for: .media(.play), on: snapshot)
                return step
            }
            return .steps(steps, metrics: initial, route: .local)
        default:
            // Two players that are stopped: which one is for the model.
            return nil
        }
    }
}
