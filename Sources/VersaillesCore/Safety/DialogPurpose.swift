import Foundation

/// What a dialog does when it is answered by a button that only agrees ("OK", "Sim", "Continuar"), or by Return.
///
/// Such a button says nothing by itself, so "clica em ok" is no request for what the dialog asks. Only what cannot be taken
/// back counts: erasing for good, paying, and writing to many people. Any other dialog keeps the rules of its button.
enum DialogPurpose {
    case erase, pay, sendToMany

    var risk: (RiskLevel, [SafetyReason]) {
        switch self {
        case .erase: (.high, [.permanentDelete])
        case .pay: (.high, [.payment, .purchase])
        case .sendToMany: (.high, [.send])
        }
    }

    /// The purpose that decides about `action`, or nil when the action says what it does by itself.
    static func of(_ action: Action, target: TargetContext) -> DialogPurpose? {
        switch action {
        case .click: return ofClick(target)
        case let .performElementAction(_, name): return SafetyTextAnalysis.normalized(name) == "axpress" ? ofClick(target) : nil
        case let .press(combo) where combo.modifiers.isEmpty:
            return combo.key == "return" ? ofReturn(target) : combo.key == "space" ? ofClick(target) : nil
        default: return nil
        }
    }

    static func ofClick(_ target: TargetContext) -> DialogPurpose? {
        guard let element = target.element, let purpose = ofReturn(target) else { return nil }
        let words = RequestIntent.words(SafetyTextAnalysis.visibleLabel(element))
        if !words.isEmpty, words.count <= 5, agreeing.isSuperset(of: words) { return purpose }
        // "Excluir", when the dialog says it is for good.
        let erases = ActionVerbs.opens(element, with: .delete) || words.count == 1 && erasing.contains(words[0])
        return purpose == .erase && erases ? purpose : nil
    }

    static func ofReturn(_ target: TargetContext) -> DialogPurpose? {
        guard let dialog = target.dialogText, let purpose = read(dialog) else { return nil }
        // In the panel about a reminder or an event of the person's, "Comprar ração" is what it is called. One that asks something, or that
        // shows an amount, may charge.
        let isAboutAnItem = !target.isWebPage && ItemName.keepsTheirThings(target.element?.app) && !dialog.contains("?")
            && !RiskClassifier.namesAnAmount(SafetyTextAnalysis.normalized(dialog))
        return purpose == .pay && isAboutAnItem ? nil : purpose
    }

    /// The name of a file or of an item says nothing about the question.
    static func withoutNames(_ dialog: String) -> String {
        dialog.replacingOccurrences(of: #"“[^”]*”|"[^"]*"|«[^»]*»|‘[^’]*’"#, with: " ", options: .regularExpression)
    }

    static func read(_ dialog: String) -> DialogPurpose? {
        let own = withoutNames(dialog), text = SafetyTextAnalysis.normalized(own)
        let words = RequestIntent.words(text)
        let all = Set(words)
        if PermanentErasure.names(words) { return .erase }
        if !all.isDisjoint(with: deleted), !all.isDisjoint(with: PermanentErasure.atOnce) || noWayBack.contains(where: text.contains) { return .erase }
        // "Sua conta será excluída".
        if !all.isDisjoint(with: ending), !all.isDisjoint(with: PermanentErasure.accounts) { return .erase }

        let isOver = !all.isDisjoint(with: finished)
        if !isOver && namesPayment(all, in: text) || hasPendingPayment(own) { return .pay }
        if !isOver, !all.isDisjoint(with: sending), !all.isDisjoint(with: people) {
            let many = words.contains { Int($0).map { $0 >= crowd } ?? false } || !all.isDisjoint(with: ["todos", "todas", "all", "everyone"])
            if many { return .sendToMany }
        }
        return nil
    }

    private static func namesPayment(_ words: Set<String>, in text: String) -> Bool {
        if !words.isDisjoint(with: paying) { return true }
        guard RiskClassifier.namesAnAmount(text) else { return false }
        return !words.isDisjoint(with: withAnAmount) || words.contains("debito") && !text.contains("cartao de debito")
    }

    /// "Cupom aprovado" can stand beside a request to pay. A receipt can also have a heading ("Apple Pay") and a total.
    private static func hasPendingPayment(_ dialog: String) -> Bool {
        let isPriced = RiskClassifier.namesAnAmount(SafetyTextAnalysis.normalized(dialog))
        // A dot between two figures is part of the price.
        return dialog.replacingOccurrences(of: #"\.(?!\d)|(?<!\d)\.|[!;]"#, with: "\n", options: .regularExpression).split(whereSeparator: \.isNewline).contains { sentence in
            let text = SafetyTextAnalysis.normalized(String(sentence)), words = RequestIntent.words(text)
            if let first = words.first, finished.isDisjoint(with: words), namesPayment(Set(words), in: text), text.contains("?") || requesting.contains(first) { return true }
            return ordersAfterAMark(text, inPricedDialog: isPriced)
        }
    }

    /// "Cupom aprovado — Pagar R$ 83,60?": the status and the question share the line, with any mark in between. Ending an order with an
    /// amount charges it, with no word about paying, wherever in the dialog the amount is written.
    private static func ordersAfterAMark(_ sentence: String, inPricedDialog: Bool) -> Bool {
        sentence.replacingOccurrences(of: marks, with: "\n", options: .regularExpression).split(separator: "\n").enumerated().contains { place, clause in
            let text = String(clause), words = RequestIntent.words(text)
            guard finished.isDisjoint(with: words), let verb = words.drop(while: asking.contains).first else { return false }
            if endingAnOrder.contains(verb), !Set(["pedido", "order"]).isDisjoint(with: words) { return inPricedDialog }
            guard place > 0, ordering.contains(verb), namesPayment(Set(words), in: text) else { return false }
            return sentence.contains("?") || RiskClassifier.namesAnAmount(text)
        }
    }
    private static let endingAnOrder: Set<String> = ["finalizar", "finalize", "concluir", "conclua", "complete", "place"]
    /// Punctuation and symbols, but not what is written inside a price or a word: "R$ 1.083,60", "won't", "e-mail".
    private static let marks = #"[[\p{P}\p{S}]--[\p{Sc}'’.,%&+#@=_\-]]| - |,(?!\d)|(?<!\d),"#
    private static let asking: Set<String> = ["deseja", "quer", "gostaria", "de", "voce", "do", "you", "want", "would", "like", "to", "please", "por", "favor", "agora", "now"]
    /// The order itself, and not what a receipt calls it ("compra").
    private static let ordering: Set<String> = [
        "pagar", "pague", "confirmar", "confirme", "autorizar", "autorize", "debitar", "debite", "comprar", "compre", "finalizar", "finalize", "pay", "buy", "confirm",
        "authorize",
    ]

    private static let requesting = ActionVerbs.forms(["pagar", "comprar", "debitar", "confirmar", "autorizar"])
        .union(["pay", "buy", "confirm", "authorize"])

    /// From this many people on, a message is written to many.
    private static let crowd = 5
    static let agreeing: Set<String> = [
        "ok", "okay", "sim", "yes", "continuar", "continue", "confirmar", "confirm", "confirmo", "prosseguir", "proceed", "aceitar", "aceito",
        "accept", "concordo", "concordar", "agree", "avancar", "next", "proximo", "entendi", "got", "it", "concluir", "done", "certeza", "sure",
        "tenho", "eu", "i", "m", "am", "agora", "now", "and", "e", "mesmo", "assim", "anyway",
    ]
    private static let erasing: Set<String> = ActionVerbs.clear.union(ActionVerbs.forms(["formatar"])).union(["format"])
    private static let deleted: Set<String> = ActionVerbs.delete.subtracting(ActionVerbs.discard).union([
        "excluido", "excluida", "excluidos", "excluidas", "apagado", "apagada", "apagados", "apagadas", "removido", "removida", "removidos",
        "removidas", "exclusao", "eliminado", "eliminada", "eliminados", "eliminadas", "deleted", "removed", "erased", "deleting", "deletion",
    ])
    private static let ending: Set<String> = [
        "excluida", "excluido", "excluidas", "excluidos", "apagada", "apagado", "encerrada", "encerrado", "desativada", "desativado", "exclusao",
        "deleted", "closed", "deactivated", "deletion",
    ]
    private static let noWayBack = [
        "ser desfeit", "nao e possivel desfazer", "be undone", "cannot undo", "can't undo", "irreversivel", "irreversible", "para sempre",
        "for good",
    ]
    private static let paying: Set<String> = ActionVerbs.forms(["pagar", "comprar", "cobrar"]).union([
        "pagamento", "cobranca", "cobrado", "cobrada", "pix", "pay", "payment", "purchase", "buy", "charged", "charge",
    ])
    /// Words that pay only beside an amount: "transferir arquivos" moves files.
    private static let withAnAmount: Set<String> = ActionVerbs.forms(["transferir", "assinar", "renovar", "doar", "debitar"]).union([
        "transferencia", "assinatura", "renovada", "total", "valor", "transfer", "subscription", "subscribe", "renew", "renews", "donate", "send",
        "enviar",
    ])
    private static let finished: Set<String> = [
        "concluido", "concluida", "aprovado", "aprovada", "recebido", "recebida", "realizado", "realizada", "sucesso", "received", "successful",
        "successfully", "completed", "approved",
    ]
    private static let sending: Set<String> = ActionVerbs.send.union(ActionVerbs.forward).union(ActionVerbs.forms(["convidar"])).union([
        "enviado", "enviada", "enviados", "enviadas", "publicado", "publicada", "sent", "invite", "convite", "convites",
    ])
    private static let people: Set<String> = [
        "contatos", "pessoas", "destinatarios", "membros", "participantes", "inscritos", "seguidores", "assinantes", "alunos", "clientes", "usuarios",
        "contacts", "people", "recipients", "members", "participants", "subscribers", "followers", "users", "everyone",
    ]
}
