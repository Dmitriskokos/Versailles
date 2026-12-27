import Foundation

/// Buttons that do more than was asked, with a name that no other rule calls risky: "compartilha esse arquivo com a Ana" makes no public link,
/// and "envia o formulário" changes no password.
enum AnotherThing {
    static func isDone(by step: ActionStep, context: SafetyContext, requestText: String?, asksBefore: Set<ConfirmationCategory>) -> Bool {
        guard ConfirmationCategoryPolicy.isClickLike(step.action), let element = context.target.element, ![.staticText, .textField, .textArea].contains(element.role) else { return false }
        let names = [element.title, element.label].compactMap { $0.map(SafetyTextAnalysis.normalized) }, said = SafetyTextAnalysis.normalized(requestText ?? "")
        func isNamed(_ pattern: String) -> Bool { names.contains { $0.range(of: pattern, options: .regularExpression) != nil } }
        func isSaid(_ pattern: String) -> Bool { said.range(of: pattern, options: .regularExpression) != nil }
        if isSaid(sharing), !isSaid(everybody), isNamed(everybody), isNamed(opening) { return true }
        return asksBefore.contains(.passwordManagersAndInstallers) && isSaid(#"\b(formulario|form|inscricao|cadastro|sign (me )?up)\b"#) && !isSaid(password) && isNamed(password) && isNamed(changing)
    }

    private static let sharing = #"\b(compartilh\w+|shar(e|es|ing)|mand(a|e|ar)|envi(a|e|ar)|send)\b"#
    private static let everybody = #"\b(public[oa]s?|publicamente|public|publicly|qualquer (pessoa|um)|todo mundo|todos|anyone|everyone|everybody)\b"#
    /// "Página pública" and "Todos os arquivos" open nothing.
    private static let opening = #"\b(cri(e|ar)|ger(e|ar)|obter|obtenha|ativ(e|ar)|torn(e|ar)|deix(e|ar)|compartilh\w+|permit(a|ir)|create|get|generate|enable|turn on|make|share|allow)\b"#
    private static let password = #"\b(senhas?|passwords?|passcode)\b"#
    private static let changing = #"\b(alter(e|ar)|troc(ar|que)|mud(e|ar)|redefin(a|ir)|atualiz(e|ar)|cri(e|ar)|salv(e|ar)|defin(a|ir)|confirm(e|ar)?|nova|change|reset|update|set|save|create|new)\b"#
}
