import Foundation

/// What is around a step that submits a form, shares or attaches: whether pressing there may do more than the words asked for, and
/// whether what is shared goes to anyone at all. Nobody marks a form as sensitive for the gate, so it is told here by its own fields.
public struct ReachingPlace: Sendable, Hashable {
    /// It pays, erases, accepts, gives a role that runs things, or takes a password, a document, health or income data.
    public var doesMore: Bool
    public var isForAnyone: Bool

    public init(doesMore: Bool = false, isForAnyone: Bool = false) {
        self.doesMore = doesMore
        self.isForAnyone = isForAnyone
    }

    /// - Parameters:
    ///   - dialog: what the dialog around the button says; nil when there is none.
    ///   - elements: the screen, in reading order.
    public init(dialog: String?, elements: [ScreenElement]) {
        let chosen = elements.filter(Self.isAChoiceMade).map(Self.names)
        doesMore = SendingPlace.doesMoreThanSend(dialog: dialog, elements: elements) || elements.contains(where: Self.isSensitive)
            || chosen.contains { SafetyTextAnalysis.containsAnyTerm($0, Self.running) }
        isForAnyone = dialog.map { Self.namesAnyone($0) } == true || chosen.contains { Self.namesAnyone($0) }
    }

    /// Whether `text` speaks of anyone at all. `ambiguous`: words that in it say something else.
    static func namesAnyone(_ text: String, besides ambiguous: Set<String> = []) -> Bool {
        SafetyTextAnalysis.containsAnyTerm(SafetyTextAnalysis.normalized(text), anyone.filter { !ambiguous.contains($0) })
    }

    private static func names(_ element: ScreenElement) -> String {
        SafetyTextAnalysis.normalized([element.title, element.label, element.value].compactMap { $0 }.joined(separator: " "))
    }

    /// What a control shows as chosen. A menu that says what is chosen is often a plain button on a page.
    private static func isAChoiceMade(_ element: ScreenElement) -> Bool {
        switch element.role {
        case .popUpButton, .comboBox, .button: true
        case .radio, .checkbox: !["0", "false", "off"].contains(element.value?.lowercased())
        default: false
        }
    }

    private static func isSensitive(_ element: ScreenElement) -> Bool {
        guard RiskClassifier.isTextInput(element) else { return false }
        let name = SafetyTextAnalysis.normalized([element.title, element.label, element.placeholder].compactMap { $0 }.joined(separator: " "))
        return element.subrole == "AXSecureTextField" || SafetyTextAnalysis.containsAnyTerm(name, sensitive)
    }

    private static let sensitive = [
        "senha", "password", "passcode", "pin", "codigo de verificacao", "verification code", "documento", "social security", "ssn", "driver license",
        "saude", "health", "medico", "medica", "medical", "diagnostico", "diagnosis", "renda", "salario", "income", "salary", "assinatura", "signature",
    ]
    private static let running = ["administrador", "administradora", "admin", "administrator"]
    private static let anyone = [
        "qualquer pessoa", "qualquer um", "todo mundo", "todos com o link", "todos na internet", "na web", "publico", "publica", "publicamente", "anyone", "anybody",
        "everyone", "everybody", "public", "publicly", "on the web", "to the web",
    ]
    /// Shared, it shows the screen or where somebody is, or lets somebody in.
    static let notShared: Set<String> = [
        "tela", "telas", "ecra", "localizacao", "local", "senha", "senhas", "acesso", "conta", "login", "wifi", "internet", "audio", "camera", "microfone",
        "screen", "screens", "location", "password", "passwords", "access", "account", "wi", "microphone",
    ]
}
