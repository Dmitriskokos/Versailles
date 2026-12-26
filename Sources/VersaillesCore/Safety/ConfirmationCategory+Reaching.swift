import Foundation

/// Submitting a form, sharing and attaching follow "Enviar ou publicar", and clearing the history or all the data follows "Apagar para
/// sempre" (the owner's decision, 26/12/2026).
///
/// They are narrower than a message. Only the words of the person at this Mac let them run, whoever wrote the step; the button has to say
/// that very thing and nothing else, and somebody has to have looked at what is around it. In doubt the question stays.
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

    /// Whether the person's words ask for this very step, one that no other act of its kind stands for.
    static func asksForThisVeryStep(_ step: ActionStep, reasons: [SafetyReason], context: SafetyContext, requestText: String?) -> Bool {
        let own = Set(reasons).subtracting(contextReasons), target = context.target, intent = RequestIntent(requestText)
        if own == [.permanentDelete] { return clearsWhatWasAsked(step, target: target, requestText: requestText) }
        let isAsked: Bool
        if own == [.send] {
            // "Enviar" ends most forms. On a page, a box for a message makes it look like a conversation.
            isAsked = intent.acts.contains(.submitForm) && isOrdinary(step, target) && target.sensitiveFlows.isSubset(of: target.isWebPage ? [.messaging] : [])
                && onlySubmits(target.element) && !SendingPlace.doesMoreThanSend(button: context)
        } else {
            guard onlyReaches(step, own: own, context: context) else { return false }
            let act: RequestIntent.Act = own == [.submit] ? .submitForm : own == [.sharing] ? .share : .attach
            // "Clica em compartilhar" says neither what nor with whom, and that button may let somebody in.
            isAsked = intent.acts.contains(act) || act == .submitForm && intent.asksToPress([target.element?.title, target.element?.label].compactMap { $0 })
        }
        guard isAsked, let place = target.reach, !place.doesMore, !SendingPlace.doesMoreThanSend(dialog: target.dialogText, elements: []) else { return false }
        let isForAnyone = place.isForAnyone || [target.element?.title, target.element?.label, target.dialogText].contains { $0.map { ReachingPlace.namesAnyone($0) } == true }
        return !isForAnyone || intent.isForAnyone
    }

    /// "Limpa o histórico", on the button that clears just that. Pressed twice, as a menu and its sheet are, it takes nothing more.
    static func clearsWhatWasAsked(_ step: ActionStep, target: TargetContext, requestText: String?) -> Bool {
        isOrdinary(step, target) && RequestIntent(requestText).asksToClearForGood(target.element, in: target.app)
    }

    /// Whether what is around `step` may decide about it, so the screen is worth reading.
    public static func dependsOnThePlace(_ step: ActionStep, reasons: [SafetyReason], requestText: String?) -> Bool {
        step.origin != .untrusted && (!reaching.isDisjoint(with: reasons) || reasons.contains(.send) && RequestIntent(requestText).acts.contains(.submitForm))
    }

    private static func isOrdinary(_ step: ActionStep, _ target: TargetContext) -> Bool {
        isClickLike(step.action) && target.app != nil && !names(of: target.element).isEmpty && DialogPurpose.of(step.action, target: target) == nil
            && target.sensitiveFlows.isSubset(of: [.messaging, .sharing, .upload])
            && !target.isShellSurface && !target.isSystemSettingsSurface && !target.isPasswordManagerSurface && !target.isSystemSecurityDialog && !target.isOwnConfirmationUI
    }

    private static func names(of element: ScreenElement?) -> [[String]] {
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
