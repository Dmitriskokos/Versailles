import Foundation

/// What the screen says for a button that does not say it by itself: "Ao continuar, você autoriza a cobrança" above "Continuar", the price
/// by the month after a free trial, the card already chosen beside "Comprar".
public enum ChargeNotice {
    /// Whether the name of `element` leaves it to the screen. Only then is the rest worth reading.
    public static func matters(for element: ScreenElement) -> Bool { PurchaseClick.unsaid(by: element) != nil }

    /// Whether pressing `element` charges, by what is written in `elements`.
    public static func isGiven(for element: ScreenElement, among elements: [ScreenElement]) -> Bool {
        guard let unsaid = PurchaseClick.unsaid(by: element) else { return false }
        return elements.contains { other in
            guard ![.textField, .textArea, .comboBox].contains(other.role) else { return false }
            let texts = [other.title, other.label, other.value, other.help].compactMap { $0 }
            if unsaid != .goesOn, texts.contains(where: { SubscriptionButton.isACard($0) || unsaid == .isATrial && PaidFollow.sells($0) }) { return true }
            return isNear(other.frame, element.frame) && texts.contains(where: warns)
        }
    }

    /// Whether what was not read may charge: where one pays, and after a free trial.
    public static func isDoubted(for element: ScreenElement, wherePaid: Bool) -> Bool { wherePaid || PurchaseClick.unsaid(by: element) == .isATrial }

    /// A warning is written beside its button. With no place, nobody knows.
    private static func isNear(_ one: Rect?, _ other: Rect?) -> Bool {
        guard let one, let other else { return true }
        return max(one.minY - other.maxY, other.minY - one.maxY) <= nearby
    }
    private static let nearby = 240.0

    /// Whether a sentence of `text` says that going on charges. "Você ainda não será cobrado" says the opposite, and "só será cobrado quando…"
    /// is about later.
    static func warns(_ text: String) -> Bool {
        text.split(whereSeparator: { ".!?;\n".contains($0) }).contains { sentence in
            let sentence = SafetyTextAnalysis.normalized(String(sentence))
            return sentence.range(of: charging, options: .regularExpression) != nil && sentence.range(of: notYet, options: .regularExpression) == nil
        }
    }
    private static let charging = #"\b(?:(?:sera|serao|vai ser|vao ser) (?:cobrad|debitad)|(?:vamos|iremos) cobrar|cobraremos|"#
        + #"(?:autoriza|concorda|aceita)\w*\b.{0,60}\b(?:cobranca|cobrancas|cobrar|debitar|debito|pagar|pagamento|compra)\b|"#
        + #"(?:pedido|compra) sera (?:feit|finalizad|concluid|efetuad|realizad)|(?:be|is|are) charged\b|(?:will|'ll) (?:charge|pay)\b|"#
        + #"(?:authorize|agree|consent)\b.{0,60}\b(?:charge|charges|pay|payment|purchase)\b|(?:order|purchase) will be (?:placed|completed|final))"#
    private static let notYet = #"\b(?:nao|nunca|not|never|nothing|until|without)\b|n't\b|\bno (?:charge|charges|payment|cost)\b|\bsem (?:cobranca|cobrancas|custo|cartao)\b|"#
        + #"\b(?:so|somente|apenas)\s+(?:sera|serao|vai|vamos)\b|\bonly be charged\b"#
}
