import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// What is around the button decides whether the words are enough to submit a form or to share.
@Suite("Submitting and sharing on a screen that was read")
struct ReachingOthersOnTheScreenTests {
    private typealias Node = StepScreen.Node

    private static func runs(
        _ said: String, _ id: String, on screen: StepScreen, asks: Set<ConfirmationCategory> = [.deletePermanently, .passwordManagersAndInstallers],
        by speaker: RequestSpeaker = .person, gate: SafetyStepGate? = nil, turn: UUID = UUID(), again piece: StepScreen? = nil
    ) async -> Bool {
        let gate = gate ?? SafetyStepGate(
            preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: asks)), readAround: { _ in piece?.snapshot }, system: .mac)
        let context = StepGateContext(
            snapshot: screen.snapshot, focusedApp: screen.app, screenTextInPrompt: true, url: URL(string: "https://site.example/contato"),
            sensitiveFlows: screen.flows, userRequestText: said, turnID: turn, speaker: speaker, isWebPage: screen.isPage)
        return await gate.evaluate(step: ActionStep(id: UUID(), action: .on(id), origin: .planner), context: context) == .allow
    }

    private static func form(_ button: String = "Enviar", and others: [Node] = []) -> StepScreen {
        StepScreen.page([StepScreen.line("name", "Nome", "Bia"), StepScreen.line("mail", "E-mail", "bia@example.com"), StepScreen.box("text", "Mensagem", "Oi")]
            + others + [StepScreen.button("go", button, at: 0, 200)])
    }

    private static func sheet(_ access: String, _ words: String = "Compartilhar “Relatório”. Pessoas com acesso: Ana", and others: [Node] = []) -> StepScreen {
        let menu = StepScreen.button("access", "Acesso geral").with { ($0.role, $0.raw, $0.value) = (.popUpButton, "AXPopUpButton", access) }
        return StepScreen.page([StepScreen.group("sheet", subrole: "AXApplicationDialog", [
            StepScreen.text("words", words), StepScreen.line("who", "Adicionar pessoas", "Ana"), menu,
        ] + others + [StepScreen.button("go", "Compartilhar", at: 0, 200)])])
    }

    @Test("a plain form runs, with the line off, for the person at this Mac", arguments: ["Enviar", "Cadastrar", "Submit"])
    func plainForm(_ button: String) async {
        for flows in [Set<SensitiveFlow>(), [.messaging]] {
            let screen = Self.form(button).with { $0.flows = flows }
            #expect(await Self.runs("envia o formulário", "go", on: screen))
            #expect(await !Self.runs("envia o formulário", "go", on: screen, asks: [.sendOrPublish]))
            #expect(await !Self.runs("resume a página", "go", on: screen))
            for speaker in [RequestSpeaker.caller, .anyone, .overheard, .loudspeaker] {
                #expect(await !Self.runs("envia o formulário", "go", on: screen, by: speaker), "\(speaker)")
            }
        }
    }

    @Test("a form with something sensitive in it asks")
    func sensitiveForm() async {
        let secret = StepScreen.line("s", "Senha").with { $0.subrole = "AXSecureTextField" }
        let terms = StepScreen.button("t", "Aceito os termos de uso").with { ($0.role, $0.raw, $0.value) = (.checkbox, "AXCheckBox", "1") }
        for (index, other) in [secret, StepScreen.line("s", "CPF"), StepScreen.line("s", "Número do cartão"), StepScreen.line("s", "Plano de saúde"), terms,
                               StepScreen.text("s", "Ao enviar, você concorda com os termos.")].enumerated() {
            for button in ["Enviar", "Cadastrar"] { #expect(await !Self.runs("envia o formulário", "go", on: Self.form(button, and: [other])), "\(index)") }
        }
    }

    @Test("a screen read by half asks, unless what is around the button is read again and is plain")
    func readByHalf() async {
        for cut in [Self.form().with { $0.truncated = true }, Self.form().with { $0.leftOut = true }] {
            #expect(await !Self.runs("envia o formulário", "go", on: cut))
            #expect(await !Self.runs("envia o formulário", "go", on: cut, again: cut.with { $0.truncated = true }))
            #expect(await !Self.runs("envia o formulário", "go", on: cut, again: Self.form(and: [StepScreen.line("s", "Senha")])))
            #expect(await Self.runs("envia o formulário", "go", on: cut, again: Self.form()))
        }
        #expect(await !Self.runs("compartilha esse arquivo com a Ana", "go", on: Self.sheet("Restrito").with { $0.truncated = true }))
    }

    @Test("sharing with somebody runs, and with anyone at all only if it was said")
    func sharing() async {
        let withAna = "compartilha esse arquivo com a Ana"
        #expect(await Self.runs(withAna, "go", on: Self.sheet("Restrito")))
        #expect(await !Self.runs(withAna, "go", on: Self.sheet("Restrito"), asks: [.sendOrPublish]))
        #expect(await !Self.runs("abre o Drive", "go", on: Self.sheet("Restrito")))
        #expect(await !Self.runs(withAna, "go", on: Self.sheet("Restrito"), by: .caller))
        #expect(await !Self.runs(withAna, "go", on: Self.sheet("Qualquer pessoa com o link")))
        #expect(await !Self.runs(withAna, "go", on: Self.sheet("Anyone with the link")))
        #expect(await Self.runs("compartilha com qualquer pessoa com o link", "go", on: Self.sheet("Qualquer pessoa com o link")))
        let admin = StepScreen.button("role", "Papel").with { ($0.role, $0.raw, $0.value) = (.popUpButton, "AXPopUpButton", "Administrador") }
        #expect(await !Self.runs(withAna, "go", on: Self.sheet("Restrito", and: [admin])))
    }

    @Test("one request submits one form")
    func oneForm() async {
        let gate = SafetyStepGate(preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: [])), system: .mac), turn = UUID()
        #expect(await Self.runs("envia o formulário", "go", on: Self.form("Cadastrar"), gate: gate, turn: turn))
        #expect(await !Self.runs("envia o formulário", "go", on: Self.form("Cadastrar"), gate: gate, turn: turn))
    }

    @Test("the history is cleared from the menu and from its sheet, with the line off")
    func history() async {
        let gate = SafetyStepGate(preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: [])), system: .mac), turn = UUID()
        let menu = StepScreen.page([], bar: [StepScreen.button("go", "Limpar Histórico…").with { ($0.role, $0.raw) = (.menuItem, "AXMenuItem") }])
        let sheet = StepScreen.page([], bar: [StepScreen.group("sheet", "AXSheet", [
            StepScreen.text("words", "Limpar o histórico remove também os cookies e outros dados de sites."), StepScreen.button("go", "Limpar Histórico"),
        ])])
        for screen in [menu, sheet] { #expect(await Self.runs("limpa o histórico", "go", on: screen, gate: gate, turn: turn)) }
        for screen in [menu, sheet] {
            #expect(await !Self.runs("limpa o histórico", "go", on: screen))
            #expect(await !Self.runs("limpa o histórico", "go", on: screen, asks: [], by: .caller))
            #expect(await !Self.runs("resume a página", "go", on: screen, asks: []))
        }
    }
}
