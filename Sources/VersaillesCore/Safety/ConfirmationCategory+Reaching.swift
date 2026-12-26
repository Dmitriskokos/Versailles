import Foundation

/// Submitting a form, sharing and attaching follow "Enviar ou publicar", and clearing the history or all the data follows "Apagar para
/// sempre" (the owner's decision, 26/12/2026).
///
/// They are narrower than a message: the last sentence of the person at this Mac releases one button, once, now, with whom and what it says
/// (`ReachingOrder`), and what is around that button shows nothing more (`ReachingPlace`). In doubt the question stays.
extension ConfirmationCategoryPolicy {
    static let reaching: Set<SafetyReason> = [.submit, .sharing, .upload]

    /// Whether a step does only one of `reaching`, by a button that says so, in an ordinary place. `own`: its reasons but the session's.
    static func onlyReaches(_ step: ActionStep, own: Set<SafetyReason>, context: SafetyContext) -> Bool {
        guard own.count == 1, let reason = own.first, reaching.contains(reason), isOrdinary(step, context.target) else { return false }
        // What the button does by its name, and not by being in a place that shares.
        var button = context
        button.target.sensitiveFlows.subtract([.sharing, .upload])
        guard !SendingPlace.doesMoreThanSend(button: button) else { return false }
        return switch reason {
        case .submit: onlySubmits(context.target.element)
        case .sharing: names(of: context.target.element).allSatisfy { !ActionVerbs.share.isDisjoint(with: $0) && ReachingPlace.notShared.isDisjoint(with: $0) }
        default: true
        }
    }

    /// The order that asks for this very step, one that no other act of its kind stands for. Nil when none does.
    static func orderReleasing(_ step: ActionStep, reasons: [SafetyReason], context: SafetyContext, requestText: String?) -> ReachingOrder? {
        let own = Set(reasons).subtracting(contextReasons), target = context.target
        guard let place = target.reach, isOrdinary(step, target) else { return nil }
        let isOne = switch own {
        case [.permanentDelete]: true
        // "Enviar" ends most forms. On a page, a box for a message makes it look like a conversation.
        case [.send]: target.sensitiveFlows.isSubset(of: target.isWebPage ? [.messaging] : []) && onlySubmits(target.element) && !SendingPlace.doesMoreThanSend(button: context)
        default: onlyReaches(step, own: own, context: context)
        }
        return !isOne ? nil : ReachingOrder.last(in: requestText).first { order in
            let isThis = switch order {
            case let .press(name): names(of: target.element).allSatisfy { $0 == name }
            case let .clear(said): clears(target.element, as: said, in: target.app)
            default: true
            }
            return isThis && !own.isDisjoint(with: order.reasons) && place.holdsOnly(order, button: target.element)
        }
    }

    /// Whether a step that runs was released by an order, which counts once whoever wrote it.
    public static func isReleasedByAnOrder(_ evaluation: SafetyEvaluation, by step: ActionStep, context: SafetyContext, requestText: String?) -> Bool {
        !reaching.isDisjoint(with: evaluation.reasons) || orderReleasing(step, reasons: evaluation.reasons, context: context, requestText: requestText) != nil
    }

    /// "Limpa o histórico", on the button that clears just that, and not on "Limpar todos os dados".
    private static func clears(_ element: ScreenElement?, as said: [String], in app: AppRef?) -> Bool {
        let here = Set(app.map { RequestIntent.words(SafetyTextAnalysis.normalized($0.name)) } ?? [])
        guard let asked = PermanentErasure.clearedForGood(said.filter { !here.contains($0) }[...]) else { return false }
        return names(of: element).allSatisfy { name in
            ActionVerbs.clear.contains(name[0]) && PermanentErasure.clearedForGood(name.dropFirst()).map(asked.covers) == true
        }
    }

    /// Whether what is around `step` may decide about it, so the screen is worth reading again.
    public static func dependsOnThePlace(_ reasons: [SafetyReason], requestText: String?, asksBefore: Set<ConfirmationCategory>) -> Bool {
        let mayRun = Set(reasons).subtracting(asksBefore.contains(.sendOrPublish) ? reaching.union([.send]) : [])
            .subtracting(asksBefore.contains(.deletePermanently) ? [.permanentDelete] : [])
        return ReachingOrder.last(in: requestText).contains { !$0.reasons.isDisjoint(with: mayRun) }
    }

    private static func isOrdinary(_ step: ActionStep, _ target: TargetContext) -> Bool {
        isClickLike(step.action) && target.app != nil && !names(of: target.element).isEmpty && DialogPurpose.of(step.action, target: target) == nil
            && target.sensitiveFlows.isSubset(of: [.messaging, .sharing, .upload])
            && !target.isShellSurface && !target.isSystemSettingsSurface && !target.isPasswordManagerSurface && !target.isSystemSecurityDialog && !target.isOwnConfirmationUI
    }

    static func names(of element: ScreenElement?) -> [[String]] {
        [element?.title, element?.label].compactMap { $0.map { RequestIntent.words(SafetyTextAnalysis.normalized($0)) } }.filter { !$0.isEmpty }
    }

    /// The list is closed: "Cadastrar cartão" and "Registrar administrador" are not here.
    private static func onlySubmits(_ element: ScreenElement?) -> Bool {
        names(of: element).allSatisfy { submitting.isSuperset(of: $0) && !verbs.isDisjoint(with: $0) }
    }
    private static let verbs = ActionVerbs.forms(["enviar", "cadastrar", "registrar"]).union(["send", "submit", "register", "sign"])
    private static let submitting = verbs.union([
        "up", "me", "se", "o", "a", "the", "my", "meu", "agora", "now", "formulario", "form", "resposta", "respostas", "response", "newsletter", "na", "for", "to", "email", "e", "mail",
    ])
}
