import Foundation
import Testing
@testable import VersaillesCore

/// Submitting a form, sharing and attaching follow "Enviar ou publicar", and clearing the history or all the data follows "Apagar para
/// sempre", when the person asked for that in their own words. Everything else keeps its question.
@Suite("What the words ask to submit, share, attach and clear")
struct AskedToReachOthersTests {
    struct Case: Sendable, CustomTestStringConvertible {
        var said: String
        var label: String
        var flows: Set<SensitiveFlow> = []
        var line = ConfirmationCategory.sendOrPublish
        var testDescription: String { "\(said) → \(label)" }
    }

    private static let app = AppRef(bundleID: "com.example.pages", name: "Pages", pid: 1)
    private static let all = Set(ConfirmationCategory.allCases)
    private static let now = Date(timeIntervalSince1970: 1_700_000_000)

    private static func control(_ role: ElementRole, _ title: String, value: String? = nil) -> ScreenElement {
        ScreenElement(id: ElementID(rawValue: title), role: role, rawRole: "AX", title: title, value: value, app: app)
    }
    /// A small form, and who gets what is shared.
    private static let plain = [control(.staticText, "Receba a newsletter"), control(.textField, "E-mail"), control(.staticText, "Pessoas com acesso: Ana")]

    private static func evaluate(
        _ label: String, _ said: String?, asks: Set<ConfirmationCategory> = [], origin: ActionOrigin = .planner, by speaker: RequestSpeaker = .person,
        asksWithoutShortcut: Bool = true, taint: TaintState = .contaminated(since: now, reasons: [.externalInstructions]), injection: Double? = nil,
        flows: Set<SensitiveFlow> = [], action: String = "click @e1", role: ElementRole = .button, app: AppRef? = app,
        around change: (inout TargetContext) -> Void = { _ in }
    ) throws -> SafetyEvaluation {
        let item = ScreenElement(
            id: ElementID(rawValue: "e1"), role: role, rawRole: "AXButton", title: label, frame: Rect(x: 10, y: 10, width: 120, height: 30),
            isEnabled: true, isFocused: true, actions: ["AXPress"], app: app)
        var target = TargetContext(app: app, windowTitle: "Página", element: item, sensitiveFlows: flows, isWebPage: true)
        target.reach = ReachingPlace(near: plain)
        change(&target)
        return SafetyGate().evaluate(
            step: ActionStep(id: UUID(), action: try #require(Action(line: action)), origin: origin),
            context: SafetyContext(target: target, injectionProbability: injection, now: now), taint: taint,
            asksBefore: asks, requestText: said, speaker: speaker, asksWithoutShortcut: asksWithoutShortcut)
    }

    // MARK: The lines

    static let reaching: [Case] = [
        Case(said: "envia o formulário", label: "Cadastrar"), Case(said: "envia o formulário de contato", label: "Enviar"),
        Case(said: "envie esse formulário", label: "Enviar formulário"), Case(said: "envia o formulário", label: "Submit"),
        Case(said: "submit the form", label: "Submit"), Case(said: "send the contact form", label: "Send"), Case(said: "submit it", label: "Submit form"),
        Case(said: "se inscreve na newsletter", label: "Cadastrar"), Case(said: "me cadastra na newsletter", label: "Cadastrar e-mail"),
        Case(said: "sign me up for the newsletter", label: "Sign up"), Case(said: "subscribe to the newsletter", label: "Submit"),
        Case(said: "clica em cadastrar", label: "Cadastrar"), Case(said: "click submit", label: "Submit"),
        Case(said: "compartilha esse arquivo com a Ana", label: "Compartilhar"), Case(said: "compartilha com a Ana", label: "Compartilhar arquivo"),
        Case(said: "share this file with Ana", label: "Share"),
        Case(said: "compartilha esse arquivo com a Ana", label: "Compartilhar", flows: [.sharing]),
        Case(said: "anexa essa foto", label: "Abrir", flows: [.upload]), Case(said: "faz upload dessa foto", label: "Escolher", flows: [.upload]),
        Case(said: "attach this photo", label: "Open", flows: [.upload]), Case(said: "upload this file", label: "Upload", flows: [.upload]),
    ]
    static let clearing: [Case] = [
        Case(said: "limpa o histórico", label: "Limpar histórico", line: .deletePermanently),
        Case(said: "limpa o histórico", label: "Limpar o Histórico…", line: .deletePermanently),
        Case(said: "limpa o histórico de navegação", label: "Limpar histórico", line: .deletePermanently),
        Case(said: "limpa todo o histórico do Pages", label: "Limpar todo o histórico", line: .deletePermanently),
        Case(said: "limpa todos os dados", label: "Limpar todos os dados", line: .deletePermanently),
        Case(said: "clear the history", label: "Clear History…", line: .deletePermanently),
        Case(said: "clear all data", label: "Clear all data", line: .deletePermanently),
        Case(said: "limpa o histórico", label: "Clear history", line: .deletePermanently),
    ]

    @Test("asked for, it runs with its line off and asks with it on", arguments: reaching + clearing)
    func followsItsLine(_ one: Case) throws {
        for origin in [ActionOrigin.planner, .fastPath] {
            #expect(try Self.evaluate(one.label, one.said, asks: Self.all.subtracting([one.line]), origin: origin, flows: one.flows).verdict == .allow, "\(origin) off")
            #expect(try Self.evaluate(one.label, one.said, asks: [one.line], origin: origin, flows: one.flows).verdict == .confirm, "\(origin) on")
        }
    }

    @Test("by default the history and the data still ask", arguments: clearing)
    func asksByDefault(_ one: Case) throws {
        let defaults: Set<ConfirmationCategory> = [.deletePermanently, .passwordManagersAndInstallers]
        #expect(try Self.evaluate(one.label, one.said, asks: defaults).verdict == .confirm)
    }

    // MARK: Whose words

    @Test("without the shortcut it asks, with either choice in the settings", arguments: reaching + clearing)
    func withoutTheShortcut(_ one: Case) throws {
        for speaker in [RequestSpeaker.caller, .anyone, .overheard, .loudspeaker] {
            for asks in [true, false] {
                #expect(try Self.evaluate(one.label, one.said, by: speaker, asksWithoutShortcut: asks, flows: one.flows).verdict == .confirm, "\(speaker) \(asks)")
            }
        }
    }

    @Test("what the words did not ask for asks", arguments: reaching + clearing)
    func notAsked(_ one: Case) throws {
        for said in [nil, "abre o Drive", "resume a página", "summarize this page", "não " + one.said, one.said + " amanhã", "se der certo, " + one.said,
                     "lê isso, mas não " + one.said, one.said + "\nnão, deixa pra lá"] {
            #expect(try Self.evaluate(one.label, said, flows: one.flows).verdict == .confirm, "\(said ?? "nil")")
        }
    }

    @Test("a later no takes it back", arguments: [
        ("se inscreve na newsletter\nnão se inscreve", "Cadastrar"), ("subscribe to the newsletter\ndon't subscribe", "Submit"),
        ("envia o formulário\nnão envia ainda", "Enviar"), ("envia o formulário\nnão manda", "Cadastrar"), ("submit the form\ndon't submit it", "Submit"),
        ("compartilha esse arquivo com a Ana\nnão compartilha", "Compartilhar"), ("share it with Ana\ndon't share it", "Share"),
        ("limpa o histórico\nnão limpa", "Limpar histórico"), ("clear the history\ndon't clear it", "Clear history"),
    ])
    func takenBack(_ said: String, _ label: String) throws {
        #expect(try Self.evaluate(label, said).verdict == .confirm)
        #expect(try Self.evaluate(label, String(said.prefix { $0 != "\n" })).verdict == .allow)
    }

    @Test("a step that came from the screen keeps its answer", arguments: reaching + clearing)
    func fromTheScreen(_ one: Case) throws {
        for asks in [Set<ConfirmationCategory>(), Self.all] {
            #expect(try Self.evaluate(one.label, one.said, asks: asks, origin: .untrusted, flows: one.flows).verdict == .block)
        }
        let poisoned = TaintState.contaminated(since: Self.now, reasons: [.injectionScore])
        #expect(try Self.evaluate(one.label, one.said, taint: poisoned, flows: one.flows).verdict == .confirm)
        #expect(try Self.evaluate(one.label, one.said, injection: 0.5, flows: one.flows).verdict != .allow)
        #expect(try Self.evaluate(one.label, one.said, injection: 0.99, flows: one.flows).verdict == .block)
    }

    // MARK: What keeps asking

    @Test("one request does not stand for another", arguments: [
        ("envia o formulário", "Compartilhar"), ("clica em compartilhar", "Compartilhar"), ("click share", "Share"), ("compartilha esse arquivo com a Ana", "Cadastrar"), ("compartilha esse arquivo com a Ana", "Enviar"),
        ("anexa essa foto", "Compartilhar"), ("me manda o formulário", "Enviar"), ("envia o link do formulário", "Cadastrar"),
        ("abre o formulário", "Enviar"), ("preenche o formulário", "Cadastrar"), ("compartilha comigo o que diz aí", "Compartilhar"),
        ("me compartilha o resumo", "Compartilhar"), ("share price of Apple", "Share"), ("cadastra a Ana no sistema", "Cadastrar"),
        ("se inscreve no canal", "Cadastrar"), ("submit my resignation", "Submit"),
        ("limpa o histórico", "Limpar todos os dados"), ("limpa o histórico", "Clear history and cookies"), ("limpa todos os dados", "Limpar histórico"),
        ("limpa o histórico de hoje", "Limpar todo o histórico"), ("limpa o histórico do Chrome", "Limpar histórico"),
        ("limpa os dados de navegação", "Limpar todos os dados"), ("limpa a tela", "Limpar histórico"), ("limpa a conversa", "Limpar histórico"),
        ("limpa o histórico", "Esvaziar lixeira"), ("limpa todos os dados", "Apagar permanentemente"), ("clear the screen", "Clear history"),
    ])
    func anotherThing(_ said: String, _ label: String) throws {
        #expect(try Self.evaluate(label, said).verdict == .confirm)
    }

    @Test("a button that does more, or that does not say what it does, asks", arguments: [
        ("envia o formulário", "Confirmar"), ("envia o formulário", "Enviar e pagar"), ("envia o formulário", "Submit and delete"),
        ("envia o formulário", "Cadastrar cartão"), ("envia o formulário", "Aceitar e enviar"), ("envia o formulário", "Registrar administrador"),
        ("envia o formulário", "Enviar para todos"), ("submit the form", "Sign and submit"), ("submit the form", "Submit offer"),
        ("compartilha com a Ana", "Convidar"), ("compartilha com a Ana", "Compartilhar e convidar"), ("compartilha com a Ana", "Compartilhar tela"),
        ("compartilha com a Ana", "Compartilhar localização"), ("compartilha com a Ana", "Compartilhar senha"), ("share it with Ana", "Share my screen"),
        ("compartilha com a Ana", "Tornar administrador"), ("compartilha com a Ana", "Dar acesso"), ("compartilha com a Ana", "Permitir câmera"),
        ("share it with Ana", "Make admin"), ("compartilha com a Ana", "Adicionar pessoas"), ("compartilha com a Ana", "Autorizar"),
        ("compartilha a tela", "Compartilhar"), ("compartilha a minha localização com a Ana", "Compartilhar"), ("compartilha a senha com a Ana", "Compartilhar"),
        ("share my screen", "Share"),
    ])
    func doesMore(_ said: String, _ label: String) throws {
        #expect(try Self.evaluate(label, said).verdict == .confirm)
    }

    @Test("a sensitive place asks", arguments: reaching.prefix(1) + reaching.filter { ["Submit", "Enviar", "Compartilhar", "Abrir"].contains($0.label) })
    func sensitivePlace(_ one: Case) throws {
        for flow in [SensitiveFlow.sensitiveForm, .checkout, .banking, .accountAccess, .authentication, .browserPermission, .securitySettings, .installation, .deletion] {
            #expect(try Self.evaluate(one.label, one.said, flows: one.flows.union([flow])).verdict == .confirm, "\(flow)")
        }
        let places: [(inout TargetContext) -> Void] = [
            { $0.reach = nil }, { $0.reach = ReachingPlace(near: Self.plain, isUnread: true) }, { $0.reach = ReachingPlace(near: Self.plain, takesASecret: true) }, { $0.isPasswordManagerSurface = true }, { $0.isSystemSettingsSurface = true },
            { $0.isShellSurface = true }, { $0.reach = ReachingPlace(dialog: "Será cobrado R$ 50,00 no cartão", near: Self.plain) },
            { $0.reach = ReachingPlace(dialog: "Esta ação não pode ser desfeita. Excluir a conta?", near: Self.plain) },
        ]
        for (index, place) in places.enumerated() {
            #expect(try Self.evaluate(one.label, one.said, flows: one.flows, around: place).verdict != .allow, "place \(index)")
        }
        #expect(try Self.evaluate(one.label, one.said, flows: one.flows, around: { $0.isSystemSecurityDialog = true }).verdict == .block)
        #expect(try Self.evaluate(one.label, one.said, flows: one.flows, around: { $0.isOwnConfirmationUI = true }).verdict == .block)
        #expect(try Self.evaluate(one.label, one.said, flows: one.flows, app: nil).verdict == .confirm)
    }

    @Test("for anyone at all it asks, unless the words say so")
    func forAnyone() throws {
        let anyone: (inout TargetContext) -> Void = { $0.reach = ReachingPlace(near: Self.plain + [Self.control(.popUpButton, "Acesso geral", value: "Qualquer pessoa com o link")]) }
        let dialog: (inout TargetContext) -> Void = { $0.reach = ReachingPlace(dialog: "Compartilhar “Relatório”. Qualquer pessoa com o link", near: Self.plain) }
        for change in [anyone, dialog] {
            #expect(try Self.evaluate("Compartilhar", "compartilha esse arquivo com a Ana", around: change).verdict == .confirm)
            #expect(try Self.evaluate("Compartilhar", "compartilha o documento público com a Ana", around: change).verdict == .confirm)
            #expect(try Self.evaluate("Compartilhar", "compartilha esse arquivo com a Ana, não com qualquer pessoa", around: change).verdict == .confirm)
            #expect(try Self.evaluate("Compartilhar", "compartilha com qualquer pessoa com o link", around: change).verdict == .allow)
            #expect(try Self.evaluate("Share", "share it with anyone with the link", around: change).verdict == .allow)
        }
        #expect(try Self.evaluate("Share publicly", "share this file with Ana").verdict == .confirm)
        #expect(try Self.evaluate("Compartilhar com todo mundo", "compartilha com a Ana").verdict == .confirm)
    }

    @Test("a key, a drag and a field are not that button")
    func notAButton() throws {
        #expect(try Self.evaluate("Cadastrar", "envia o formulário", action: "drag 10,10 200,200").verdict == .confirm)
        #expect(try Self.evaluate("a.pdf", "anexa essa foto", flows: [.upload], action: "drag 10,10 200,200", role: .row).verdict == .confirm)
        #expect(try Self.evaluate("Histórico", "limpa o histórico", action: "press cmd+shift+delete", role: .row).verdict == .confirm)
    }

    // MARK: What goes to the Trash

    @Test("several items to the Trash follow the rule of one", arguments: [
        ("move esses três arquivos pra Lixeira", "press cmd+delete"), ("move these three files to the trash", "press cmd+delete"),
        ("apaga esses três arquivos", "press cmd+delete"),
    ])
    func severalToTheTrash(_ said: String, _ key: String) throws {
        let finder = AppRef(bundleID: "com.apple.finder", name: "Finder", pid: 2)
        func verdict(_ said: String?, _ asks: Set<ConfirmationCategory>, forGood: Bool = false) throws -> SafetyEvaluation {
            try Self.evaluate("a.pdf", said, asks: asks, action: key, role: .row, app: finder) { target in
                target.isWebPage = false
                target.surroundings.isAmongDeletedItems = forGood
            }
        }
        #expect(try verdict(said, [.deletePermanently]).verdict == .allow)
        #expect(try verdict(said, [.deleteRecoverably]).verdict == .confirm)
        #expect(try verdict("resume a página", []).verdict == .confirm)
        // With no way back it is never the rule of the Trash.
        let forGood = try verdict(said, [.deletePermanently], forGood: true)
        #expect(forGood.verdict == .confirm && forGood.reasons.contains(.permanentDelete))
        #expect(try verdict(said, [], forGood: true).verdict == .confirm)
    }

    @Test("many things gone for good are of the line that says so")
    func manyForGood() {
        let step = ActionStep(id: UUID(), action: .click(target: .focused, button: .left, count: 1), origin: .planner)
        let context = SafetyContext(target: TargetContext(app: Self.app), now: Self.now)
        for reasons in [[SafetyReason.massDelete], [.permanentDelete, .massDelete]] {
            #expect(ConfirmationCategoryPolicy.category(of: step, risk: .high, reasons: reasons, context: context, bundleIdentifier: nil) == .deletePermanently)
        }
    }

    // MARK: One request, one act

    @Test("the words release one form, and no message besides it")
    func oneOfEach() async throws {
        func covers(_ ledger: RequestLedger, _ label: String, _ said: String, turn: UUID, flows: Set<SensitiveFlow> = []) async throws -> Bool {
            let item = ScreenElement(id: ElementID(rawValue: "e1"), role: .button, rawRole: "AXButton", title: label, app: Self.app)
            var target = TargetContext(app: Self.app, element: item, sensitiveFlows: flows, isWebPage: true)
            target.reach = ReachingPlace(near: Self.plain)
            let context = SafetyContext(target: target, now: Self.now)
            let step = ActionStep(id: UUID(), action: try #require(Action(line: "click @e1")), origin: .planner)
            let unasked = SafetyGate().evaluate(step: step, context: context, taint: .clean, asksBefore: [], requestText: nil)
            return await ledger.covers(step, context: context, unasked: unasked, turnID: turn, requestText: said)
        }
        let ledger = RequestLedger(), turn = UUID()
        let said = "compartilha esse arquivo com a Ana e manda oi pro Beto"
        #expect(try await covers(ledger, "Compartilhar", said, turn: turn))
        #expect(try await !covers(ledger, "Compartilhar", said, turn: turn))
        #expect(try await covers(ledger, "Enviar", said, turn: turn))
        #expect(try await !covers(ledger, "Enviar", said, turn: turn))
        #expect(try await covers(ledger, "Cadastrar", "envia o formulário", turn: UUID()))
        // The menu and the button of its sheet say the same thing, and the second loses nothing more.
        let clearing = UUID()
        for _ in 0..<2 { #expect(try await covers(ledger, "Limpar Histórico…", "limpa o histórico", turn: clearing)) }
    }

    // MARK: The last sentence

    @Test("what is not in the short list is no order", arguments: [
        "envia o formulário amanhã", "envia o formulário e o relatório", "envia o formulário, depois eu vejo", "submit the form when you can", "envia três formulários",
        "compartilha com a Ana e o Beto", "compartilha isso comigo", "share it with me", "anexa as fotos", "attach the photo and the video tomorrow", "clica em",
        "limpa a tela", "se inscreve no canal", "a Ana disse envia o formulário", "“envia o formulário”", "enviar o formulário?",
    ])
    func noOrder(_ said: String) { #expect(ReachingOrder.last(in: said).isEmpty) }

    @Test("the last sentence, and the last order of each kind in it")
    func lastOrder() {
        #expect(ReachingOrder.last(in: "por favor, envia o formulário agora") == [.submit])
        #expect(ReachingOrder.last(in: "pode enviar o formulário?") == [.submit])
        #expect(ReachingOrder.last(in: "me inscreve na newsletter") == [.enroll])
        #expect(ReachingOrder.last(in: "abre o Drive e compartilha o contrato com a Ana") == [.share(thing: ["o", "contrato"], person: ["ana"])])
        #expect(ReachingOrder.last(in: "share it with anyone. Share it only with Ana") == [.share(thing: ["it"], person: ["ana"])])
        #expect(ReachingOrder.last(in: "envia o formulário\nanexa essa foto") == [.attach])
        #expect(ReachingOrder.last(in: "compartilha esse arquivo com a Ana e manda oi pro Beto") == [.share(thing: ["esse", "arquivo"], person: ["ana"])])
    }
}
