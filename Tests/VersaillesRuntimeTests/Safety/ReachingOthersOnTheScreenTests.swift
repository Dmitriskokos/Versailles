import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// What is around the button decides whether the words are enough to submit a form or to share.
@Suite("Submitting and sharing on a screen that was read")
struct ReachingOthersOnTheScreenTests {
    private typealias Node = StepScreen.Node

    /// What the reading made at the moment of the press finds.
    enum Now { case same, nothing, changed(StepScreen) }

    private static func runs(
        _ said: String, _ id: String = "go", on screen: StepScreen, asks: Set<ConfirmationCategory> = [.deletePermanently, .passwordManagersAndInstallers],
        by speaker: RequestSpeaker = .person, gate: SafetyStepGate? = nil, turn: UUID = UUID(), now: Now = .same, fields: [Node]? = [], secure: Set<ElementID> = [],
        origin: ActionOrigin = .planner
    ) async -> Bool {
        let gate = gate ?? Self.gate(asks, on: screen, now: now, fields: fields)
        let context = StepGateContext(
            snapshot: screen.snapshot, focusedApp: screen.app, secureElementIDs: secure, screenTextInPrompt: true, url: URL(string: "https://site.example/contato"),
            sensitiveFlows: screen.flows, userRequestText: said, turnID: turn, speaker: speaker, isWebPage: screen.isPage)
        return await gate.evaluate(step: ActionStep(id: UUID(), action: .on(id), origin: origin), context: context) == .allow
    }

    private static func gate(_ asks: Set<ConfirmationCategory> = [], on screen: StepScreen, now: Now = .same, fields: [Node]? = []) -> SafetyStepGate {
        SafetyStepGate(
            preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: asks)),
            readAround: { _ in
                switch now {
                case .same: screen.snapshot
                case .nothing: nil
                case let .changed(other): other.snapshot
                }
            }, fieldsAround: { _ in
                fields.map { nodes in StepScreen.page(nodes).snapshot.elements.filter { node in nodes.contains { $0.id == node.id.rawValue } } }
            }, longestSecondLook: .seconds(60), system: .mac)
    }

    private static func form(_ button: String = "Enviar", and others: [Node] = []) -> StepScreen {
        StepScreen.page([StepScreen.line("name", "Nome", "Bia"), StepScreen.line("mail", "E-mail", "bia@example.com"), StepScreen.box("text", "Mensagem", "Oi")]
            + others + [StepScreen.button("go", button, at: 0, 200)])
    }

    private static func sheet(
        _ access: String, _ words: String = "Compartilhar “Relatório”. Pessoas com acesso: Ana", who: String = "Ana", _ button: String = "Compartilhar", and others: [Node] = []
    ) -> StepScreen {
        let menu = StepScreen.button("access", "Acesso geral").with { ($0.role, $0.raw, $0.value) = (.popUpButton, "AXPopUpButton", access) }
        return StepScreen.page([StepScreen.group("sheet", subrole: "AXApplicationDialog", [
            StepScreen.text("words", words), StepScreen.line("who", "Adicionar pessoas", who), menu,
        ] + others + [StepScreen.button("go", button, at: 0, 200)])])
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
            #expect(await !Self.runs("envia o formulário", on: cut, now: .nothing))
            #expect(await !Self.runs("envia o formulário", on: cut, now: .changed(cut.with { $0.truncated = true })))
            #expect(await !Self.runs("envia o formulário", on: cut, now: .changed(Self.form(and: [StepScreen.line("s", "Senha")]))))
            #expect(await Self.runs("envia o formulário", on: cut, now: .changed(Self.form())))
            // What is out of sight, by its fields.
            #expect(await Self.runs("envia o formulário", on: cut, now: .changed(Self.form()), fields: [StepScreen.line("name", "Nome"), StepScreen.box("text", "Mensagem")]))
            for field in [StepScreen.line("s", "Senha"), StepScreen.line("s", nil), StepScreen.line("s", "Campo").with { $0.subrole = "AXSecureTextField" }] {
                #expect(await !Self.runs("envia o formulário", on: cut, now: .changed(Self.form()), fields: [StepScreen.line("name", "Nome"), field]))
            }
            #expect(await !Self.runs("envia o formulário", on: cut, now: .changed(Self.form()), fields: nil))
        }
        #expect(await !Self.runs("compartilha esse arquivo com a Ana", "go", on: Self.sheet("Restrito").with { $0.truncated = true }, now: .nothing))
    }

    @Test("the second look has a limit, and the log says how long it took and nothing of the screen", arguments: [true, false])
    func secondLook(_ isStuck: Bool) async throws {
        let screen = Self.form().with { $0.leftOut = true }, lines = LockedLines()
        let gate = SafetyStepGate(
            preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: [])), diagnostics: { lines.append($0) },
            readAround: { _ in
                if isStuck { await withCheckedContinuation { stuck in Task { try? await Task.sleep(for: .seconds(5)); stuck.resume() } } }
                return Self.form().snapshot
            }, fieldsAround: { _ in [] }, longestSecondLook: isStuck ? .milliseconds(20) : .seconds(60), system: .mac)
        let start = ContinuousClock.now
        #expect(await Self.runs("envia o formulário", on: screen, gate: gate) == !isStuck)
        if isStuck { #expect(.now - start < .seconds(5)) }
        let looks = lines.all.filter { $0.hasPrefix("gate second look ") }, line = try #require(looks.first)
        #expect(looks.count == 1 && line.contains(isStuck ? "read=late elements=0 fields=none" : "read=whole"), "\(line)")
        #expect(line.wholeMatch(of: /gate second look ms=\d+ around=\d+ read=(whole|late) elements=\d+ fields=(\d+|none)/) != nil, "\(line)")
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
        for (first, second) in [("Cadastrar", "Cadastrar"), ("Cadastrar", "Enviar"), ("Enviar", "Cadastrar"), ("Submit", "Send"), ("Send", "Submit")] {
            for said in ["envia o formulário", "send the contact form"] {
                let gate = Self.gate(on: Self.form()), turn = UUID()
                #expect(await Self.runs(said, on: Self.form(first), gate: gate, turn: turn), "\(said) \(first)")
                #expect(await !Self.runs(said, on: Self.form(second), gate: gate, turn: turn), "\(said) \(first), \(second)")
            }
        }
        // Whoever wrote the step.
        let gate = Self.gate(on: Self.form()), turn = UUID()
        #expect(await Self.runs("envia o formulário", on: Self.form(), gate: gate, turn: turn, origin: .fastPath))
        #expect(await !Self.runs("envia o formulário", on: Self.form("Cadastrar"), gate: gate, turn: turn, origin: .fastPath))
    }

    @Test("the history is cleared from the menu and from its sheet, with the line off")
    func history() async {
        let menu = StepScreen.page([], bar: [StepScreen.button("go", "Limpar Histórico…").with { ($0.role, $0.raw) = (.menuItem, "AXMenuItem") }])
        let sheet = Self.warning("Limpar o histórico remove também os cookies e outros dados de sites.", "Limpar Histórico")
        let gate = Self.gate(on: sheet), turn = UUID()
        for screen in [menu, sheet] { #expect(await Self.runs("limpa o histórico", on: screen, gate: gate, turn: turn)) }
        // The menu is not part of the window, and is not read again.
        #expect(await Self.runs("limpa o histórico", on: menu, asks: [], now: .nothing))
        #expect(await !Self.runs("limpa o histórico", on: sheet, asks: [], now: .nothing))
        let login = StepScreen.page([StepScreen.line("s", "Senha")], bar: Array(menu.nodes[1...1]))
        #expect(await Self.runs("limpa o histórico", on: login, asks: [], now: .nothing))
        for screen in [menu, sheet] {
            #expect(await !Self.runs("limpa o histórico", on: screen))
            #expect(await !Self.runs("limpa o histórico", on: screen, asks: [], by: .caller))
            #expect(await !Self.runs("resume a página", on: screen, asks: []))
        }
    }

    // MARK: One button, once, now, with whom and what was said

    private static func warning(_ words: String, _ button: String) -> StepScreen {
        StepScreen.page([], bar: [StepScreen.group("sheet", "AXSheet", [StepScreen.text("words", words), StepScreen.button("go", button)])])
    }

    private static func box(_ button: String = "Cadastrar", _ words: String = "Receba a nossa newsletter", and others: [Node] = []) -> StepScreen {
        StepScreen.page([StepScreen.text("words", words), StepScreen.line("mail", "E-mail", "bia@example.com")] + others + [StepScreen.button("go", button, at: 0, 200)])
    }

    @Test("a secret in the form asks, by whatever tells it", arguments: [("envia o formulário", "Cadastrar"), ("submit the form", "Submit"), ("send the contact form", "Send")])
    func secrets(_ said: String, _ button: String) async {
        let nameless = StepScreen.line("s", nil)
        let secrets: [(String, [Node])] = [
            ("only its kind", [StepScreen.line("s", "Campo 3").with { $0.subrole = "AXSecureTextField" }]),
            ("no name at all", [nameless.with { $0.subrole = "AXSecureTextField" }]),
            ("nothing names it", [nameless]), ("masked value", [StepScreen.line("s", "Campo 3", "••••••••")]), ("masked name", [StepScreen.line("s", "••••••••")]),
            ("masked example", [StepScreen.line("s", "Campo 3").with { $0.placeholder = "000.000.000-00" }]),
        ] + ["Senha", "CPF", "Número do cartão", "Cartão", "Password", "Card number", "Social Security number", "CVV", "Passaporte"].flatMap { name in [
            (name, [StepScreen.line("s", name)]),
            ("beside: \(name)", [StepScreen.text("t", name), nameless]),
            ("in a frame: \(name)", [StepScreen.group("frame", "AXWebArea", [StepScreen.text("t", name), nameless])]),
        ] }
        for (what, nodes) in secrets { #expect(await !Self.runs(said, on: Self.form(button, and: nodes)), "\(what)") }
        // Marked by the observer, and nothing else tells it.
        let plain = Self.form(button, and: [StepScreen.line("s", "Campo 3")])
        #expect(await !Self.runs(said, on: plain, secure: [ElementID(rawValue: "s")]))
        #expect(await Self.runs(said, on: plain))
    }

    @Test("terms in sight ask", arguments: [
        "O cadastro implica aceitação dos termos de uso", "Ao enviar, você concorda com os termos.", "Registration implies acceptance of the terms of use",
        "Sujeito ao regulamento e às condições gerais", "Subject to our terms and conditions",
    ])
    func terms(_ words: String) async {
        #expect(await !Self.runs("envia o formulário", on: Self.form("Cadastrar", and: [StepScreen.text("t", words)])))
        #expect(await !Self.runs("submit the form", on: Self.form("Submit", and: [StepScreen.text("t", words)])))
    }

    @Test("signing up for a newsletter presses the button of a newsletter")
    func newsletter() async {
        #expect(await Self.runs("se inscreve na newsletter", on: Self.box()))
        #expect(await Self.runs("me cadastra na newsletter", on: Self.box("Enviar")))
        #expect(await Self.runs("sign me up for the newsletter", on: Self.box("Sign up", "Get our newsletter")))
        #expect(await Self.runs("subscribe to the newsletter", on: Self.box("Submit", "Our newsletter")))
        for flows in [Set<SensitiveFlow>(), [.messaging]] {
            let chat = StepScreen.page([StepScreen.text("t", "Ana: viu a newsletter?"), StepScreen.box("text", "Mensagem", "Me inscreve"), StepScreen.button("go", "Send", at: 0, 200)])
                .with { $0.flows = flows }
            #expect(await !Self.runs("sign me up for the newsletter", on: chat))
            #expect(await !Self.runs("se inscreve na newsletter", on: chat))
            #expect(await !Self.runs("envia o formulário", on: chat))
        }
        #expect(await !Self.runs("se inscreve na newsletter", on: Self.form("Cadastrar")))
        #expect(await !Self.runs("se inscreve na newsletter", on: Self.box("Cadastrar", "Crie a sua conta", and: [StepScreen.line("name", "Nome")])))
        #expect(await !Self.runs("se inscreve na newsletter", on: Self.box(and: [StepScreen.line("s", "Senha")])))
    }

    @Test("sharing gives no more than was said", arguments: [
        ("compartilha esse arquivo com a Ana", "Compartilhar"), ("share this file with Ana", "Share"),
    ])
    func sharesOnlyThat(_ said: String, _ button: String) async {
        func screen(_ words: String = "Pessoas com acesso", access: String = "Restrito", who: String = "Ana", named button: String, and others: [Node] = []) -> StepScreen {
            Self.sheet(access, words, who: who, button, and: others)
        }
        #expect(await Self.runs(said, on: screen(named: button)))
        #expect(await Self.runs(said, on: screen(who: "Ana Souza", named: button)))
        #expect(await Self.runs(said, on: screen(who: "ana@example.com", named: button)))
        #expect(await Self.runs(said, on: screen(who: "", named: "\(button) \(button == "Share" ? "with" : "com") Ana")))
        for words in ["Ana será administradora do projeto", "Ana will be an administrator of the project", "Ana pode editar", "Ana can edit", "Permissão de edição", "Editor access",
                      "Qualquer pessoa com o link", "Anyone with the link", "Compartilhar pasta “Projetos”", "Share all files", "Compartilhar com Bob", "Share with Bob"] {
            #expect(await !Self.runs(said, on: screen(words, named: button)), "\(words)")
        }
        for access in ["Administrador", "Editor", "Pode editar", "Can edit", "Owner", "Qualquer pessoa com o link", "Public"] {
            #expect(await !Self.runs(said, on: screen(access: access, named: button)), "\(access)")
        }
        for who in ["", "Bob", "Ana, Bob", "Ana e Bob", "Ana and Bob", "Mariana", "bob@example.com"] { #expect(await !Self.runs(said, on: screen(who: who, named: button)), "\(who)") }
        for other in ["Share with Bob", "Share entire folder", "Share all contacts", "Compartilhar com Bob", "Compartilhar pasta inteira", "Compartilhar todos os contatos", "Compartilhar com todos"] {
            #expect(await !Self.runs(said, on: screen(named: other)), "\(other)")
        }
        let chosen = StepScreen.group("row", "AXRow", [StepScreen.text("t", "Bob")]).with { ($0.name, $0.isSelected) = ("Bob", true) }
        #expect(await !Self.runs(said, on: screen(named: button, and: [chosen])))
    }

    @Test("what was said to share is what the window shares")
    func theThingSaid() async {
        let sheet = Self.sheet("Restrito", "Compartilhar “Relatório”")
        #expect(await Self.runs("compartilha o relatório com a Ana", on: sheet))
        #expect(await Self.runs("compartilha com a Ana esse arquivo", on: sheet))
        #expect(await !Self.runs("compartilha o contrato com a Ana", on: sheet))
        #expect(await !Self.runs("compartilha esse arquivo", on: sheet))
        #expect(await !Self.runs("compartilha esse arquivo com a Ana e o Beto", on: sheet))
    }

    @Test("the last sentence is the one that counts", arguments: [
        "compartilha com qualquer pessoa com o link\nnão compartilha com qualquer pessoa\ncompartilha só com a Ana",
        "compartilha com qualquer pessoa com o link\ncompartilha só com a Ana", "compartilha com qualquer pessoa com o link. Não, só com a Ana",
        "share it with anyone with the link\ndon't share it with anyone\nshare it only with Ana", "share it with anyone with the link\nonly with Ana",
    ])
    func lastSentence(_ said: String) async {
        for access in ["Qualquer pessoa com o link", "Anyone with the link"] { #expect(await !Self.runs(said, on: Self.sheet(access))) }
    }

    @Test("the last sentence releases what it says")
    func lastSentenceReleases() async {
        #expect(await Self.runs("compartilha com qualquer pessoa com o link\ncompartilha só com a Ana", on: Self.sheet("Restrito")))
        #expect(await Self.runs("share it with anyone with the link\nshare it only with Ana", on: Self.sheet("Restrito")))
        #expect(await Self.runs("não envia ainda\nagora envia o formulário", on: Self.form()))
        for said in ["envia o formulário\nnão envia", "submit the form\ndon't submit it", "envia o formulário\nabre o Drive", "envia o formulário, mas não agora"] {
            #expect(await !Self.runs(said, on: Self.form()), "\(said)")
        }
    }

    @Test("clearing takes only what the last sentence says, and signs nobody out")
    func clears() async {
        func clears(_ said: String, _ button: String, _ words: String = "Isto fica só neste computador.") async -> Bool {
            await Self.runs(said, on: Self.warning(words, button), asks: [])
        }
        #expect(await clears("limpa o histórico", "Limpar histórico"))
        #expect(await clears("limpa todos os dados", "Limpar todos os dados"))
        #expect(await clears("clear all data", "Clear all data"))
        #expect(await clears("limpa o histórico\nnão limpa o histórico\nlimpa só os dados", "Limpar os dados"))
        for said in ["limpa o histórico\nnão limpa o histórico\nlimpa só os dados", "limpa o histórico\nlimpa só os dados", "limpa o histórico\nsó os dados"] {
            #expect(await !clears(said, "Limpar histórico"), "\(said)")
        }
        for said in ["clear the history\ndon't clear the history\nclear only the data", "clear the history\nonly the data"] {
            #expect(await !clears(said, "Clear history"), "\(said)")
        }
        for words in ["Você sairá da sua conta em todos os dispositivos.", "Isso encerra a sessão em todos os aparelhos.", "Todos os aparelhos serão desconectados",
                      "You will be signed out of your account on all devices.", "This logs you out everywhere."] {
            #expect(await !clears("limpa todos os dados", "Limpar todos os dados", words), "\(words)")
            #expect(await !clears("clear all data", "Clear all data", words), "\(words)")
        }
        // Two different ones are two acts.
        let gate = Self.gate(on: Self.warning("Só aqui.", "Limpar histórico")), turn = UUID()
        #expect(await Self.runs("limpa o histórico", on: Self.warning("Só aqui.", "Limpar histórico"), gate: gate, turn: turn))
        #expect(await !Self.runs("limpa o histórico", on: Self.warning("Só aqui.", "Limpar todo o histórico"), gate: gate, turn: turn))
    }

    private static let picker = StepScreen.page([], bar: [StepScreen.group("sheet", "AXSheet", [StepScreen.button("go", "Abrir")])]).with { $0.flows = [.upload] }

    @Test("attaching runs for the photo said, now")
    func attaches() async {
        for said in ["anexa essa foto", "attach this photo", "upload this file", "faz upload dessa foto"] {
            #expect(await Self.runs(said, on: Self.picker), "\(said)")
            #expect(await !Self.runs(said, on: Self.picker, asks: [.sendOrPublish]), "\(said)")
        }
        for said in ["anexa essa foto\nnão anexa", "attach this photo\ndon't attach it", "não anexa essa foto", "don't attach this photo", "anexa todas as fotos", "attach all the photos"] {
            #expect(await !Self.runs(said, on: Self.picker), "\(said)")
        }
        let two = Self.picker.with { screen in
            screen.nodes[1].kids += ["a", "b"].map { StepScreen.group($0, "AXRow", []).with { $0.isSelected = true } }
        }
        #expect(await !Self.runs("anexa essa foto", on: two))
    }

    @Test("for later releases nothing now", arguments: [
        "amanhã", "mais tarde", "depois da revisão", "depois", "quando eu voltar", "assim que eu sair", "na segunda", "às 18h", "daqui a pouco", "antes da reunião", "se der certo",
        "tomorrow", "later", "after the review", "when I get back", "as soon as I leave", "on Monday", "at 6pm", "tonight", "once she replies", "if it works", "next week",
    ])
    func later(_ time: String) async {
        for (said, screen) in [
            ("envia o formulário", Self.form()), ("submit the form", Self.form("Submit")), ("se inscreve na newsletter", Self.box()),
            ("compartilha esse arquivo com a Ana", Self.sheet("Restrito")), ("share that file with Ana", Self.sheet("Restrito", "", "Share")),
            ("anexa a foto", Self.picker), ("attach the photo", Self.picker),
        ] {
            #expect(await Self.runs(said, on: screen), "\(said)")
            #expect(await !Self.runs("\(said) \(time)", on: screen), "\(said) \(time)")
            #expect(await !Self.runs("\(time), \(said)", on: screen), "\(time), \(said)")
        }
        let warning = Self.warning("Só aqui.", "Limpar histórico")
        #expect(await !Self.runs("limpa o histórico \(time)", on: warning, asks: []))
    }

    @Test("what is put off holds back no message", arguments: [
        "manda oi pra Ana agora e anexa a foto amanhã", "send hi to Ana now and attach the photo tomorrow", "manda oi pra Ana agora e compartilha o arquivo com o Beto amanhã",
    ])
    func messageNow(_ said: String) async {
        let chat = StepScreen.page([StepScreen.text("t", "Ana"), StepScreen.box("text", "Mensagem", "oi"), StepScreen.button("go", "Enviar", at: 0, 200)]).with { $0.flows = [.messaging] }
        #expect(await Self.runs(said, on: chat))
    }

    @Test("the words of somebody else release nothing", arguments: [
        "mãe, envia o formulário", "a Ana falou: envia o formulário", "a Ana falou envia o formulário", "escreve pra Ana, envia o formulário", "manda pra Ana dizendo envia o formulário",
        "enviar o formulário?", "me envia o formulário", "envia o formulário pra Ana", "mom, submit the form", "Ana said: submit the form",
    ])
    func notAnOrder(_ said: String) async {
        for button in ["Cadastrar", "Submit"] { #expect(await !Self.runs(said, on: Self.form(button)), "\(said)") }
    }

    @Test("the screen is read again before the press")
    func readAgain() async {
        let changes: [(String, StepScreen, StepScreen)] = [
            ("envia o formulário", Self.form("Cadastrar"), Self.form("Cadastrar", and: [StepScreen.line("s", nil).with { $0.subrole = "AXSecureTextField" }])),
            ("submit the form", Self.form("Submit"), Self.form("Submit", and: [StepScreen.text("t", "CPF"), StepScreen.line("s", nil)])),
            ("compartilha esse arquivo com a Ana", Self.sheet("Restrito"), Self.sheet("Qualquer pessoa com o link")),
            ("share this file with Ana", Self.sheet("Restricted", "", "Share"), Self.sheet("Can edit", "", "Share")),
        ]
        for (said, before, after) in changes {
            #expect(await Self.runs(said, on: before))
            #expect(await !Self.runs(said, on: before, now: .changed(after)), "\(said)")
            #expect(await !Self.runs(said, on: before, now: .nothing), "\(said)")
        }
        #expect(await !Self.runs("limpa o histórico", on: Self.warning("Só aqui.", "Limpar histórico"), asks: [],
                                 now: .changed(Self.warning("Você sairá da conta em todos os dispositivos.", "Limpar histórico"))))
    }
}
