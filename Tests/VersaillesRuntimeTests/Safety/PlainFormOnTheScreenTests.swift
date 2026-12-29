import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// "Envia o formulário" runs without a question only where all of the form is known. Everything else asks, as before.
@Suite("Sending a plain form of a page")
struct PlainFormOnTheScreenTests {
    typealias Node = StepScreen.Node
    private static let pt = "envia o formulário", en = "submit the form"

    private static func gate(_ screen: StepScreen, now: StepScreen? = nil, isRead: Bool = true, asks: Set<ConfirmationCategory> = [.payOrBuy, .deletePermanently, .passwordManagersAndInstallers]) -> SafetyStepGate {
        SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: asks)),
                       readAround: { _ in isRead ? (now ?? screen).snapshot.renumbered() : nil }, longestSecondLook: .seconds(60), system: .mac)
    }

    private static func runs(
        _ said: String, on screen: StepScreen, gate: SafetyStepGate? = nil, turn: UUID = UUID(), by speaker: RequestSpeaker = .person, secure: Set<ElementID> = [],
        origin: ActionOrigin = .planner, injection: Double? = nil, action: Action = .on("go")
    ) async -> Bool {
        let context = StepGateContext(
            snapshot: screen.snapshot, focusedApp: screen.app, secureElementIDs: secure, screenTextInPrompt: true, injectionProbability: injection,
            url: screen.isPage ? URL(string: "https://site.example/contato") : nil, sensitiveFlows: screen.flows, userRequestText: said, turnID: turn, speaker: speaker, isWebPage: screen.isPage)
        return await (gate ?? Self.gate(screen)).evaluate(step: ActionStep(id: UUID(), action: action, origin: origin), context: context) == .allow
    }

    private static func go(_ name: String) -> Node { StepScreen.button("go", name, at: 0, 200) }
    private static func box(_ id: String, _ name: String, _ value: String?) -> Node { StepScreen.button(id, name).with { ($0.role, $0.raw, $0.value) = (.checkbox, "AXCheckBox", value) } }
    private static func menu(_ name: String?, _ value: String) -> Node { StepScreen.button("menu", "").with { ($0.name, $0.role, $0.raw, $0.value) = (name, .popUpButton, "AXPopUpButton", value) } }

    private static func form(_ button: String = "Enviar", _ others: [Node] = []) -> StepScreen {
        StepScreen.page([StepScreen.line("name", "Nome", "Bia"), StepScreen.line("mail", "E-mail", "bia@example.com"), StepScreen.box("text", "Mensagem", "Oi")] + others + [go(button)])
    }
    private static func dialog(_ kids: [Node]) -> StepScreen { StepScreen.page([StepScreen.group("sheet", subrole: "AXApplicationDialog", kids)]) }

    // MARK: What runs

    @Test("a contact form and an enrolment run", arguments: [
        ("envia o formulário", "Enviar"), ("envia o formulário", "Cadastrar"), ("envia o formulário de contato", "Enviar mensagem"), ("faz a inscrição", "Inscrever-se"), ("faz o cadastro", "Cadastrar-se"),
        ("submit the form", "Submit"), ("send the contact form", "Send"), ("sign me up", "Sign up"),
    ])
    func plain(_ said: String, _ button: String) async {
        for flows in [Set<SensitiveFlow>(), [.messaging]] { #expect(await Self.runs(said, on: Self.form(button).with { $0.flows = flows })) }
        #expect(await Self.runs(said, on: Self.form(button), origin: .fastPath))
    }

    @Test("every common field, an ordinary sentence, a clear button and a search left empty are part of a plain form")
    func ordinaryParts() async {
        let names = ["Sobrenome", "Telefone *", "Empresa", "Cargo", "Assunto", "Quantidade de pessoas", "Data do evento", "Last name", "Phone number", "Company", "Job title", "City", "Your message (optional)"]
        let fields = names.enumerated().map { StepScreen.line("f\($0.offset)", $0.element, "x") }
        #expect(await Self.runs(Self.pt, on: Self.form("Enviar", fields + [Self.menu("Estado", "SP"), Self.box("off", "Quero receber novidades", "0")])))
        #expect(await Self.runs(Self.pt, on: Self.form("Enviar", [StepScreen.text("t", "Preencha o formulário e entraremos em contato em breve."), StepScreen.button("c", "Limpar")])))
        #expect(await Self.runs(Self.pt, on: Self.form("Enviar", [StepScreen.text("t", "Encontro da Primavera 2027")])))
        #expect(await Self.runs(Self.pt, on: Self.form("Enviar", [StepScreen.line("h", nil, "bia@example.com").with { $0.placeholder = "Seu e-mail" }])))
        // The search of the site is far from the form.
        let search = StepScreen.line("q", "Buscar", "").with { $0.subrole = "AXSearchField" }
        let page = Self.form("Enviar", [search])
        #expect(await Self.runs(Self.pt, on: page, gate: Self.gate(page, now: Self.form())))
        #expect(await !Self.runs(Self.pt, on: page))
    }

    @Test("an e-mail alone under “Receba a nossa newsletter” is a newsletter", arguments: [("se inscreve na newsletter", "Inscrever-se"), ("me inscreve na newsletter", "Inscrever"), ("subscribe to the newsletter", "Subscribe")])
    func newsletter(_ said: String, _ button: String) async {
        let mail = StepScreen.line("mail", "E-mail", "bia@example.com"), title = StepScreen.text("t", "Receba a nossa newsletter")
        #expect(await Self.runs(said, on: StepScreen.page([title, mail, Self.go(button)])))
        for other in ["Cadastrar", "Registrar", "Enviar", "Send", "Sign up", "Register"] {
            #expect(await Self.runs(said, on: StepScreen.page([title, mail, Self.go(other)])), "\(other)")
            #expect(await !Self.runs(said, on: StepScreen.page([mail, Self.go(other)])), "\(other)")
        }
        #expect(await !Self.runs(said, on: StepScreen.page([title, mail, StepScreen.text("p", "R$ 20 por mês"), Self.go(button)])))
        let account = [StepScreen.text("h", "Criar cadastro"), StepScreen.line("n", "Nome", "Bia"), mail, Self.box("c", "Quero receber a newsletter", "0"), Self.go("Cadastrar")]
        #expect(await !Self.runs(said, on: StepScreen.page(account)))
        let event = [StepScreen.text("h", "Inscrição na corrida"), StepScreen.line("n", "Nome", "Bia"), mail, StepScreen.text("f", "Assine nossa newsletter no rodapé"), Self.go("Registrar")]
        #expect(await !Self.runs(said, on: StepScreen.page(event)))
        // The news are offered below a form of something else.
        for (heading, other) in [("Cadastro", "Cadastrar"), ("Inscrição na aula aberta", "Registrar"), ("Registration", "Sign up"), ("Solicite um orçamento", "Enviar")] {
            let page = [StepScreen.text("h", heading), StepScreen.line("n", "Nome", "Bia"), mail, StepScreen.text("f", "Receba novidades"), Self.go(other)]
            #expect(await !Self.runs(said, on: StepScreen.page(page)), "\(heading)")
            #expect(await Self.runs(Self.pt, on: StepScreen.page(page)), "\(heading)")
        }
    }

    @Test("an e-mail to answer to and a message are a contact form, with no name asked")
    func noName() async {
        for (said, mail, text, button) in [(Self.pt, "E-mail", "Mensagem", "Enviar"), ("envia o formulário de contato", "Seu e-mail", "Sua mensagem", "Enviar mensagem"), (Self.en, "Email", "Message", "Submit"), ("send the contact form", "Your email", "Your message", "Send")] {
            let page = StepScreen.page([StepScreen.text("t", "Contato"), StepScreen.line("mail", mail, "bia@example.com"), StepScreen.box("text", text, "Oi"), Self.go(button)])
            for flows in [Set<SensitiveFlow>(), [.messaging]] {
                #expect(await Self.runs(said, on: page.with { $0.flows = flows }), "\(said)")
                #expect(await !Self.runs("send the form to Bob", on: page.with { $0.flows = flows }))
            }
        }
    }

    // MARK: Who, when and how often

    @Test("only for the person, with the line off, once, and never for what the screen says")
    func whoAndWhen() async {
        for speaker in [RequestSpeaker.caller, .anyone, .overheard, .loudspeaker] { #expect(await !Self.runs(Self.pt, on: Self.form(), by: speaker), "\(speaker)") }
        #expect(await !Self.runs(Self.pt, on: Self.form("Cadastrar"), gate: Self.gate(Self.form("Cadastrar"), asks: [.sendOrPublish])))
        #expect(await !Self.runs(Self.pt, on: Self.form(), gate: Self.gate(Self.form(), asks: [.sendOrPublish])))
        #expect(await !Self.runs(Self.pt, on: Self.form(), origin: .untrusted))
        #expect(await !Self.runs(Self.pt, on: Self.form(), injection: 0.6))
        for said in ["can I send the form?", "could I submit the form?", "posso enviar o formulário?", "resume a página", "envia o formulário amanhã", "envia o formulário\nnão envia"] {
            #expect(await !Self.runs(said, on: Self.form("Submit")), "\(said)")
        }
        for origin in [ActionOrigin.planner, .fastPath] {
            for (first, second) in [("Cadastrar", "Enviar"), ("Enviar", "Cadastrar"), ("Submit", "Send"), ("Enviar", "Enviar")] {
                #expect(await Self.sends(Self.pt, Self.form(first), Self.form(second), origin: origin) == [true, false], "\(first), \(second)")
            }
        }
        // "Envia o form" is also read as a message, whose rule may release the second one.
        #expect(await Self.sends("envia o form", Self.form("Cadastrar"), Self.form("Enviar", [StepScreen.line("s", "Campo 3", "x")])) == [true, false])
    }

    /// Whether each of `screens` is sent without a question, one after the other, in one request.
    private static func sends(_ said: String, _ screens: StepScreen..., origin: ActionOrigin = .planner) async -> [Bool] {
        let shown = Shown(), turn = UUID(), gate = SafetyStepGate.forTests(
            preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: [])), readAround: { _ in await shown.snapshot?.renumbered() }, longestSecondLook: .seconds(60), system: .mac)
        var sent: [Bool] = []
        for screen in screens {
            await shown.show(screen.snapshot)
            sent.append(await runs(said, on: screen, gate: gate, turn: turn, origin: origin))
        }
        return sent
    }

    private actor Shown {
        var snapshot: AccessibilitySnapshot?
        func show(_ new: AccessibilitySnapshot) { snapshot = new }
    }

    // MARK: What asks

    @Test("an e-mail, a conversation and a dialog are no form", arguments: ["Enviar", "Send", "Cadastrar"])
    func otherPlaces(_ button: String) async {
        let subject = StepScreen.line("sub", "Assunto", "Proposta"), body = StepScreen.box("body", "Mensagem", "Segue"), name = StepScreen.line("n", "Nome", "Bia")
        var places = ["Para", "To", "Cc", "Destinatário"].map { StepScreen.page([StepScreen.line("to", $0, "bob@example.com"), subject, body, Self.go(button)]) }
        places += ["Para:", "To: Bob", "Cc: Bob"].map { StepScreen.page([StepScreen.text("t", $0), name, subject, body, Self.go(button)]) }
        places += [
            StepScreen.page([subject, body, Self.go(button)]), StepScreen.page([StepScreen.text("t", "Ana"), body, Self.go(button)]),
            StepScreen.page([StepScreen.line("g", "Nome do grupo", "Família"), body, Self.go(button)]),
            StepScreen.page([name, body, StepScreen.group("log", subrole: "AXApplicationLog", [StepScreen.text("m", "Oi")]), Self.go(button)]),
            StepScreen.page([name, body, StepScreen.button("chip", "Bob Silva ✕"), Self.go(button)]),
            Self.dialog([name, StepScreen.line("mail", "E-mail", "bob@example.com"), body, Self.go(button)]),
            StepScreen(app: StepScreen.mail, title: "Nova mensagem", nodes: [name, body, Self.go(button)]),
        ]
        for (index, place) in places.enumerated() {
            for flows in [Set<SensitiveFlow>(), [.messaging]] { for said in [Self.pt, Self.en] {
                #expect(await !Self.runs(said, on: place.with { $0.flows = flows }), "\(index) \(said)")
            } }
        }
    }

    @Test("a field that is not a common one asks", arguments: [
        "Chave Pix", "Agência e conta", "IBAN", "Data de nascimento", "Nome da mãe", "RG", "CPF", "PIS", "Token", "API key", "Chave de recuperação", "Senha", "Chave de acesso", "Frase secreta", "Seed phrase",
        "Código", "OTP", "Número do cartão", "Card number", "Campo 3", "Plano de saúde", "Role", "Link", "",
    ])
    func otherFields(_ name: String) async {
        for said in [Self.pt, Self.en] {
            for field in [StepScreen.line("s", name, "x"), StepScreen.line("s", nil, "x").with { $0.placeholder = name }, StepScreen.box("s", name, "x"), Self.menu(name, "x")] {
                #expect(await !Self.runs(said, on: Self.form("Cadastrar", [field])))
            }
            #expect(await !Self.runs(said, on: Self.form("Cadastrar", [StepScreen.text("t", name), StepScreen.line("s", nil)])))
            #expect(await !Self.runs(said, on: Self.form("Cadastrar", [StepScreen.group("f", "AXWebArea", [StepScreen.text("t", name), StepScreen.line("s", nil)])])))
        }
    }

    @Test("a protected, hidden or marked field asks, and so does a box that is marked or not known")
    func protected() async {
        let common = StepScreen.line("s", "Telefone")
        #expect(await Self.runs(Self.pt, on: Self.form("Cadastrar", [common])))
        #expect(await !Self.runs(Self.pt, on: Self.form("Cadastrar", [common.with { $0.subrole = "AXSecureTextField" }])))
        #expect(await !Self.runs(Self.pt, on: Self.form("Cadastrar", [common]), secure: [ElementID(rawValue: "s")]))
        #expect(await !Self.runs(Self.pt, on: Self.form("Cadastrar", [common.with { $0.value = "••••••" }])))
        #expect(await !Self.runs(Self.pt, on: Self.form("Cadastrar", [common.with { $0.value = "4111 1111 1111 1111" }])))
        #expect(await !Self.runs(Self.pt, on: Self.form("Cadastrar", [common.with { $0.placeholder = "000.000.000-00" }])))
        for value in ["1", nil] { #expect(await !Self.runs(Self.pt, on: Self.form("Cadastrar", [Self.box("c", "Aceito", value)]))) }
        #expect(await !Self.runs(Self.pt, on: Self.form("Cadastrar", [Self.menu("Cargo", "Administrador")])))
    }

    @Test("money, terms and what else sending does ask", arguments: [
        "Será cobrada uma taxa de R$ 150", "Taxa de inscrição: R$ 150,00", "Taxa de inscrição", "Ao enviar, será cobrado R$ 29,90 por mês", "You will be charged $9.99 per month", "Entry fee", "150 reais",
        "Ao enviar, você autoriza o débito em conta", "By submitting you authorize us to debit your account", "A inscrição não pode ser cancelada", "Isso encerrará a sua conta",
        "Ao enviar, você autoriza o compartilhamento dos seus dados", "O cadastro implica aceitação dos termos de uso", "Registration implies acceptance of the terms of use", "Termos de uso",
        "Os outros participantes verão a sua resposta.", "cv.pdf", "ana@example.com", "Pessoas com acesso: Ana",
    ])
    func otherWords(_ words: String) async {
        for said in [Self.pt, Self.en] {
            #expect(await !Self.runs(said, on: Self.form("Cadastrar", [StepScreen.text("t", words)])))
            #expect(await !Self.runs(said, on: Self.form("Cadastrar", [StepScreen.group("g", "AXGroup", []).with { $0.name = words }])))
        }
    }

    @Test("a price far from the button asks too")
    func farAway() async {
        let page = Self.form("Cadastrar", [StepScreen.text("t", "Taxa de inscrição: R$ 150,00")])
        #expect(await !Self.runs(Self.pt, on: page, gate: Self.gate(page, now: Self.form("Cadastrar"))))
    }

    @Test("another button asks", arguments: ["Confirmar", "Comprar", "Enviar para Bob", "Enviar convite", "Send to all", "Publicar", "Assinar", "Cadastrar cartão", "Enviar e aceitar"])
    func otherButtons(_ button: String) async {
        for said in [Self.pt, "faz a inscrição"] { #expect(await !Self.runs(said, on: Self.form(button))) }
        let item = Self.form().with { $0.nodes[1].kids[3].role = .menuItem; $0.nodes[1].kids[3].raw = "AXMenuItem" }
        #expect(await !Self.runs(Self.pt, on: item), "an item of a menu")
    }

    // MARK: The reading

    @Test("a reading that is not whole, or finds something else now, asks")
    func reading() async {
        for button in ["Enviar", "Cadastrar"] {
            let form = Self.form(button)
            #expect(await !Self.runs(Self.pt, on: form, gate: Self.gate(form, isRead: false)))
            for now in [form.with { $0.truncated = true }, form.with { $0.leftOut = true }, Self.form("Publicar"), Self.form(button, [StepScreen.line("s", "Senha")]),
                        Self.form(button, [StepScreen.text("t", "Será cobrada uma taxa")]), StepScreen.page([])] {
                #expect(await !Self.runs(Self.pt, on: form, gate: Self.gate(form, now: now)))
            }
            for before in [form.with { $0.truncated = true }, form.with { $0.leftOut = true }, Self.form(button, [StepScreen.line("s", "Senha")])] {
                #expect(await !Self.runs(Self.pt, on: before, gate: Self.gate(before, now: form)))
            }
            #expect(await !Self.runs(Self.pt, on: Self.form(button, [StepScreen.group("frame", "AXWebArea", [])])), "a page inside it that says nothing")
        }
    }

    @Test("a value that no reading tells, a button that was not on the page, and a form that is now a dialog ask")
    func incomplete() async {
        func with(_ value: String?, _ name: String = "Telefone", _ role: ElementRole = .textField) -> StepScreen { Self.form("Enviar", [StepScreen.line("s", name, value).with { $0.role = role }]) }
        for said in [Self.pt, Self.en] {
            #expect(await Self.runs(said, on: with("1234")))
            #expect(await !Self.runs(said, on: with(nil)))
            for role in [ElementRole.textArea, .comboBox] { #expect(await !Self.runs(said, on: with(nil, "Mensagem", role))) }
            #expect(await !Self.runs(said, on: with(nil, "Estado", .popUpButton)))
            #expect(await !Self.runs(said, on: with("1234"), gate: Self.gate(with("1234"), now: with(nil))))
            #expect(await !Self.runs(said, on: with(nil), gate: Self.gate(with(nil), now: with("1234"))))
            // Hidden from the model in the first reading, and read by the gate now.
            #expect(await Self.runs(said, on: with("<hidden len=4>"), gate: Self.gate(with("<hidden len=4>"), now: with("1234"))))
            #expect(await !Self.runs(said, on: with("<hidden len=4>")))
            #expect(await !Self.runs(said, on: with("<hidden len=4>"), gate: Self.gate(with("<hidden len=4>"), now: Self.form("Enviar"))))

            let form = Self.form("Enviar"), outside = form.with { screen in screen.nodes.append(screen.nodes[1].kids.removeLast()) }
            #expect(await !Self.runs(said, on: outside, gate: Self.gate(outside, now: form)))
            #expect(await !Self.runs(said, on: form, gate: Self.gate(form, now: outside)))
            #expect(await !Self.runs(said, on: form, gate: Self.gate(form, now: Self.dialog(form.nodes[1].kids))))
            #expect(await !Self.runs(said, on: form.with { $0.nodes[1].kids.removeLast() }, gate: Self.gate(form, now: form)))
        }
    }

    @Test("the second look has a limit, and the log says how long it took and nothing of the screen", arguments: [true, false])
    func limit(_ isStuck: Bool) async throws {
        let lines = LockedLines()
        // Stuck until the test lets it go: the proof is that evaluate comes back with the reader still stuck,
        // whatever the clock of a busy machine says. No sleep to race against.
        let release = StuckReader()
        let gate = SafetyStepGate.forTests(
            preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: [])), diagnostics: { lines.append($0) },
            readAround: { _ in
                if isStuck { await release.wait() }
                return Self.form().snapshot
            }, longestSecondLook: isStuck ? .milliseconds(20) : .seconds(60), system: .mac)
        let running = Task { await Self.runs(Self.pt, on: Self.form(), gate: gate) }
        #expect(await running.value == !isStuck)
        // evaluate already returned above: a stuck reader must not have been needed for the answer.
        if isStuck { #expect(!release.isReleased) }
        release.open()
        let looks = lines.all.filter { $0.hasPrefix("gate second look ") }, line = try #require(looks.first)
        #expect(looks.count == 1 && line.wholeMatch(of: /gate second look ms=\d+ read=(whole|late) elements=\d+/) != nil && line.contains(isStuck ? "read=late" : "read=whole"), "\(line)")
    }

    /// A reader stuck until `open` is called. `wait` never returns on its own time.
    private final class StuckReader: @unchecked Sendable {
        private let lock = NSLock()
        private var continuations: [CheckedContinuation<Void, Never>] = []
        private var opened = false
        var isReleased: Bool { lock.withLock { opened } }
        func wait() async {
            await withCheckedContinuation { continuation in
                lock.withLock {
                    if opened { continuation.resume() } else { continuations.append(continuation) }
                }
            }
        }
        func open() {
            let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
                opened = true
                defer { continuations.removeAll() }
                return continuations
            }
            waiting.forEach { $0.resume() }
        }
    }

    // MARK: What stayed as it was

    @Test("the request for a message still sends it, and only it")
    func message() async {
        let chat = StepScreen.page([StepScreen.text("t", "Ana"), StepScreen.box("text", "Mensagem", "oi"), Self.go("Enviar")]).with { $0.flows = [.messaging] }
        for said in ["manda oi pra Ana", "manda oi pra Ana agora e anexa a foto amanhã", "send hi to Ana now and attach the photo tomorrow"] { #expect(await Self.runs(said, on: chat), "\(said)") }
    }
}
