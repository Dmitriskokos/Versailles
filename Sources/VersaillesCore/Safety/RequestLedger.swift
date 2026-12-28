import Foundation

/// One request releases one action of its kind, not several (21/12/2026): "manda oi pra Ana" sends one message,
/// and a second Send in the same turn asks. More than one is released when the words ask for more ("pra Ana e
/// pro Beto", "duas mensagens", "para todos", "cada um").
///
/// The gate is pure; what was already released in this turn is kept here.
public actor RequestLedger {
    enum Kind: Hashable {
        case send
        /// "Responder", "Encaminhar": usually opens the message that Send then sends, so it is counted apart. With something to send
        /// beside it, it is Send.
        case openMessage
        case pay
        case close
        /// "Não salvar" belongs to the same closing.
        case discard
        case copy
        case paste
        case delete
        case attach
    }

    private var turnID: UUID?
    private var released: [Kind: Int] = [:]
    /// The steps of this request that close something and were not refused.
    private var closings: Set<UUID> = []

    /// A line typed into a terminal and not yet run: what the next Enter runs.
    public struct ShellLine: Sendable {
        public var text = ""
        /// The request that was let type all of it with no question: its Enter is released too.
        public var releasedTurn: UUID?
        /// Something was pasted into it after a question: nobody here knows what.
        public var holdsWhatNobodyRead = false
    }

    /// By the terminal's application. Kept from one request to the next: a line may be dictated in one and run in another.
    private var shellLines: [String: ShellLine] = [:]
    /// The terminal steps of this request as they were judged, until they are carried out.
    private var judgedSteps: [UUID: (app: String, action: Action, allowed: Bool)] = [:]
    private var judgedTurn: UUID?

    public init() {}

    public func shellLine(in app: String) -> ShellLine? { shellLines[app] }

    /// What the gate saw of a step bound for a terminal. Nothing changes in the line until it is carried out.
    public func judged(_ step: UUID, _ action: Action, in app: String, turnID: UUID?, allowed: Bool) {
        if judgedTurn != turnID { (judgedTurn, judgedSteps) = (turnID, [:]) }
        judgedSteps[step] = (app, action, allowed)
    }

    /// `step` was carried out, asked about or not. A step that was refused never gets here, so the line stays as it was.
    public func ran(_ step: UUID) {
        guard let (app, action, allowed) = judgedSteps.removeValue(forKey: step) else { return }
        switch action {
        case let .typeText(text, _):
            // With an Enter in it, the line ran as it was typed.
            guard SafetyTextAnalysis.returnKeyCount(in: text) == 0 else { return shellLines[app] = nil }
            var line = shellLines[app] ?? ShellLine()
            line.releasedTurn = allowed && (line.text.isEmpty || line.releasedTurn == judgedTurn) ? judgedTurn : nil
            line.text += text
            shellLines[app] = line
        // Shift+Return and the like only break the line in many programs: what was typed may still be waiting.
        case let .press(combo) where !allowed && (combo.key == "v" || combo.key == "insert"):
            var line = shellLines[app] ?? ShellLine()
            (line.holdsWhatNobodyRead, line.releasedTurn) = (true, nil)
            shellLines[app] = line
        case let .press(combo) where combo.key == "return" && combo.modifiers.isEmpty || combo.modifiers == [.control] && ["c", "u"].contains(combo.key):
            shellLines[app] = nil
        default:
            break
        }
    }

    private func start(_ turnID: UUID) {
        guard self.turnID != turnID else { return }
        (self.turnID, released, closings) = (turnID, [:], [])
    }

    /// A closing that runs only because its application was named: the first closing of the request, and no other.
    public func coversNamedClose(_ step: UUID, turnID: UUID) -> Bool {
        start(turnID)
        guard closings.subtracting([step]).isEmpty, closings.contains(step) || released[.close, default: 0] == 0 else { return false }
        closings.insert(step)
        released[.close] = 1
        return true
    }

    /// Every closing counts for the one above, whoever planned it and however it was let through.
    public func noteClosing(_ step: UUID, turnID: UUID) {
        start(turnID)
        closings.insert(step)
    }

    /// Records that the words of the request released `step`, and tells whether they still cover it.
    ///
    /// - Parameters:
    ///   - unasked: what the gate answers for the same step without the words.
    ///   - turnID: the turn of the request; the count starts over with a new one.
    public func covers(_ step: ActionStep, context: SafetyContext, unasked: SafetyEvaluation, turnID: UUID,
                       requestText: String?) -> Bool {
        start(turnID)
        if PlainForm.releases(step, reasons: unasked.reasons, context: context, requestText: requestText) {
            // A form and a message are both one thing sent, whichever rule releases them.
            return released.updateValue(1, forKey: .send) == nil
        }
        if let reach = PlainReach.releases(step, reasons: unasked.reasons, context: context, requestText: requestText) {
            let kind: Kind = switch reach {
            case .share: .send
            case .attach: .attach
            case .clear: .delete
            }
            return released.updateValue(1, forKey: kind) == nil
        }
        guard let category = ConfirmationCategoryPolicy.category(
            of: step, risk: unasked.risk, reasons: unasked.reasons, context: context, bundleIdentifier: nil),
            let kind = Self.kind(of: step.action, category: category, target: context.target),
            let asked = RequestIntent(requestText).timesAsked(category) else { return true }
        // A site may use the same "Responder" to open the box and to send it.
        let limit = kind == .openMessage ? asked * 2 : asked
        guard released[kind, default: 0] < limit else { return false }
        released[kind, default: 0] += 1
        return true
    }

    private static func kind(of action: Action, category: ConfirmationCategory, target: TargetContext) -> Kind? {
        let element = target.element
        switch category {
        case .sendOrPublish:
            switch action {
            case .click, .performElementAction:
                return OpeningButton.mayOpen(element) && !target.surroundings.hasSomethingToSend ? .openMessage : .send
            case let .typeText(text, _), let .setValue(_, text):
                return SafetyTextAnalysis.returnKeyCount(in: text) > 0 ? .send : nil
            default:
                return .send
            }
        case .payOrBuy: return .pay
        case .closeOrQuit: return ConfirmationCategoryPolicy.discards(action, element: element) ? .discard : .close
        case .copyAndPaste: return SafetyTextAnalysis.isPasteInvocation(action, element: element) ? .paste : .copy
        case .deleteRecoverably, .deletePermanently: return .delete
        case .terminalAndSystemSettings, .passwordManagersAndInstallers: return nil
        }
    }
}
