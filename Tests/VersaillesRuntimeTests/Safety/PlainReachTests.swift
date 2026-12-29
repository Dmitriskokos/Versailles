import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// "Compartilha esse arquivo com a Ana", "anexa essa foto" and "limpa o histórico" run without a question only in a window where all is
/// known and is what was said. Everything else asks, as before.
@Suite("Sharing, attaching and clearing what was said")
struct PlainReachTests {
    typealias Node = StepScreen.Node

    private static func runs(
        _ said: String, on screen: StepScreen, now: StepScreen? = nil, isRead: Bool = true, asks: Set<ConfirmationCategory> = [], by speaker: RequestSpeaker = .person, origin: ActionOrigin = .planner,
        injection: Double? = nil, secure: Set<ElementID> = [], gate: SafetyStepGate? = nil, turn: UUID = UUID()
    ) async -> Bool {
        let gate = gate ?? SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: asks)),
                                          readAround: { _ in isRead ? (now ?? screen).snapshot.renumbered() : nil }, longestSecondLook: .seconds(60), system: .mac)
        let context = StepGateContext(
            snapshot: screen.snapshot, focusedApp: screen.app, secureElementIDs: secure, screenTextInPrompt: true, injectionProbability: injection,
            url: screen.isPage ? URL(string: "https://site.example/arquivo") : nil, sensitiveFlows: screen.flows, userRequestText: said, turnID: turn, speaker: speaker, isWebPage: screen.isPage)
        return await gate.evaluate(step: ActionStep(id: UUID(), action: .on("go"), origin: origin), context: context) == .allow
    }

    // MARK: Screens

    private static func go(_ name: String) -> Node { StepScreen.button("go", name, at: 0, 200) }
    private static func text(_ id: String, _ words: String) -> Node { StepScreen.text(id, words) }
    private static func box(_ id: String, _ name: String, _ value: String?) -> Node { StepScreen.button(id, name).with { ($0.role, $0.raw, $0.value) = (.checkbox, "AXCheckBox", value) } }
    private static func menu(_ name: String, _ value: String) -> Node { StepScreen.button("menu", name).with { ($0.role, $0.raw, $0.value) = (.popUpButton, "AXPopUpButton", value) } }
    private static func row(_ id: String, _ name: String, chosen: Bool = true) -> Node { StepScreen.group(id, "AXRow", [text(id + "t", name)]).with { $0.isSelected = chosen } }

    /// On a page, the window that shares; `who` is what the field for people holds.
    private static func sharing(_ who: String?, _ words: String = "Compartilhar", access: String? = "Restrito", role: String? = "Leitor", button: String = "Compartilhar", and others: [Node] = [], field: Bool = true) -> StepScreen {
        let people = field ? [StepScreen.line("who", "Adicionar pessoas", who)] : []
        return StepScreen.page([StepScreen.group("sheet", subrole: "AXApplicationDialog", [text("words", words)] + people + (access.map { [menu("Acesso geral", $0)] } ?? []) + (role.map { [menu("Permissão", $0).with { $0.id = "reads" }] } ?? []) + others + [StepScreen.button("no", "Cancelar"), go(button)])])
    }
    private static func picking(_ rows: [Node], _ button: String = "Abrir", _ others: [Node] = []) -> StepScreen {
        StepScreen.page([], bar: [StepScreen.group("sheet", "AXSheet", others + rows + [StepScreen.button("no", "Cancelar"), go(button)])]).with { $0.flows = [.upload] }
    }
    private static func clearing(_ words: String, _ button: String = "Limpar Histórico", and others: [Node] = []) -> StepScreen {
        StepScreen(app: StepScreen.safari, title: "Safari", nodes: [StepScreen.group("sheet", "AXSheet", [text("words", words)] + others + [StepScreen.button("no", "Cancelar"), go(button)])])
    }

    private static let share = "compartilha esse arquivo com a Ana", attach = "anexa essa foto", clear = "limpa o histórico", sure = "Tem certeza de que deseja limpar o histórico de navegação?"
    private static var good: [(String, StepScreen)] { [(share, sharing("Ana")), (attach, picking([row("r", "IMG_1234.jpg")])), (clear, clearing(sure))] }

    // MARK: What runs

    @Test("the person said, alone, in a window that shares")
    func shares() async {
        #expect(await Self.runs(Self.share, on: Self.sharing("Ana")))
        #expect(await Self.runs("share this file with Ana", on: Self.sharing("Ana", "Share", access: "Restricted", button: "Share")))
        #expect(await Self.runs(Self.share, on: Self.sharing("", button: "Compartilhar com Ana", and: [Self.row("r", "Ana")])))
        #expect(await Self.runs(Self.share, on: Self.sharing("", and: [StepScreen.group("chip", "AXGroup", [Self.text("ct", "Ana"), StepScreen.button("x", "Remover Ana")])])))
        #expect(await Self.runs("compartilha o Relatório com a Ana", on: Self.sharing("Ana", "Compartilhar “Relatório.pdf”")))
        #expect(await Self.runs(Self.share, on: Self.sharing("Ana", "Compartilhar “Relatório”").with { $0.title = "Relatório - Drive" }), "the one that is open")
        #expect(await Self.runs(Self.share, on: Self.sharing("Ana", and: [Self.menu("Função", "Leitor").with { $0.id = "role" }, Self.box("n", "Notificar pessoas", "1"), StepScreen.box("m", "Mensagem", "")])))
    }

    @Test("the photo said, or a file by its name", arguments: [
        ("anexa essa foto", "IMG_1234.jpg", "Abrir"), ("attach this photo", "photo.png", "Open"), ("anexa a foto praia", "praia.jpg", "Abrir"), ("anexa o relatório de março no e-mail", "Relatório de março.pdf", "Abrir"),
        ("anexa o documento contrato", "contrato.docx", "Escolher"),
    ])
    func attaches(_ said: String, _ file: String, _ button: String) async {
        #expect(await Self.runs(said, on: Self.picking([Self.row("r", file)], button)))
        let side = [StepScreen.group("side", "AXOutline", [Self.row("s1", "Recentes", chosen: false), Self.row("s2", "Downloads")]), Self.text("n", "Nome"), Self.row("r0", "senhas.txt", chosen: false)]
        #expect(await Self.runs(said, on: Self.picking(side + [Self.row("r", file)], button)), "the folder open on the side is chosen too")
    }

    @Test("the history said, when the window warns of nothing else")
    func clears() async {
        #expect(await Self.runs(Self.clear, on: Self.clearing(Self.sure)))
        #expect(await Self.runs("clear the history", on: Self.clearing("Are you sure you want to clear your browsing history? This can't be undone.", "Clear History")))
        #expect(await Self.runs(Self.clear, on: Self.clearing("Limpar", and: [Self.menu("Limpar", "última hora"), Self.box("b", "Histórico de navegação", "1"), Self.box("c", "Senhas", "0")])))
        #expect(await Self.runs("limpa o histórico de navegação", on: Self.clearing("Limpar histórico de navegação?", "Limpar histórico de navegação", and: [Self.box("c", "Histórico de navegação", "1")])))
    }

    // MARK: Who, when and how often

    @Test("only for the person, with its line off, once, and never for what the screen says")
    func whoAndWhen() async {
        for (index, (said, screen)) in Self.good.enumerated() {
            for speaker in [RequestSpeaker.caller, .anyone, .overheard, .loudspeaker] { #expect(await !Self.runs(said, on: screen, by: speaker), "\(said) \(speaker)") }
            #expect(await !Self.runs(said, on: screen, asks: [index == 2 ? .deletePermanently : .sendOrPublish]))
            #expect(await Self.runs(said, on: screen, asks: [index == 2 ? .sendOrPublish : .deletePermanently]))
            #expect(await !Self.runs(said, on: screen, origin: .untrusted))
            #expect(await !Self.runs(said, on: screen, injection: 0.6))
            #expect(await !Self.runs(said, on: screen, secure: [ElementID(rawValue: "words")]))
            for origin in [ActionOrigin.planner, .fastPath] {
                let turn = UUID(), gate = SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: [])),
                                                         readAround: { _ in screen.snapshot.renumbered() }, longestSecondLook: .seconds(60), system: .mac)
                #expect(await Self.runs(said, on: screen, origin: origin, gate: gate, turn: turn))
                for app in [screen.app, StepScreen.messages, StepScreen.other] { #expect(await !Self.runs(said, on: screen.with { $0.app = app }, origin: origin, gate: gate, turn: turn), "again, in \(app.name)") }
            }
        }
    }

    @Test("a question, a doubt, another time or more than was said asks", arguments: [
        ("can I share this file with Ana?", 0), ("posso compartilhar esse arquivo com a Ana?", 0), ("eu já compartilhei esse arquivo com a Ana", 0), ("I shared this file with Ana", 0), ("compartilha esse arquivo com a Ana, cancela", 0),
        ("compartilha esse arquivo com a Ana amanhã", 0), ("compartilha esse arquivo com a Ana e o Bob", 0), ("compartilha esses arquivos com a Ana", 0), ("compartilha a pasta com a Ana", 0), ("compartilha a tela com a Ana", 0),
        ("compartilha com qualquer pessoa com o link", 0), ("compartilha esse arquivo", 0), ("compartilha esse arquivo com a Ana\nnão compartilha", 0), ("não compartilha esse arquivo com a Ana", 0),
        ("anexa a foto depois da revisão", 1), ("anexa todas as fotos", 1), ("anexa o arquivo", 1), ("anexa", 1), ("manda oi pra Ana agora e anexa a foto amanhã", 1), ("posso anexar essa foto?", 1),
        ("can I clear the history?", 2), ("posso limpar o histórico?", 2), ("eu já limpei o histórico", 2), ("limpa o histórico, cancela", 2), ("limpa o histórico semana que vem", 2), ("limpa os dados", 2), ("limpa tudo", 2),
        ("limpa o histórico de busca", 2), ("limpa o histórico\nnão limpa o histórico\nlimpa só os dados", 2),
    ])
    func otherWords(_ said: String, _ place: Int) async { #expect(await !Self.runs(said, on: Self.good[place].1)) }

    // MARK: Sharing asks

    @Test("somebody else in the window asks, wherever they are")
    func otherPeople() async {
        let bob = StepScreen.group("chip", "AXGroup", [Self.text("ct", "Bob Silva"), StepScreen.button("x", "Remover")])
        for who in ["", "Ana"] {
            #expect(await !Self.runs(Self.share, on: Self.sharing(who, "Pessoas com acesso: Ana", and: [bob])))
            for other in [bob, StepScreen.button("chip", "Bob Silva ✕"), Self.row("r", "Bob"), Self.row("r", "Bob", chosen: false), Self.box("c", "Incluir também Bob", "1"), Self.box("c", "Bob", "0"), StepScreen.line("cc", "Cc", "Bob")] {
                #expect(await !Self.runs(Self.share, on: Self.sharing(who, and: [other])))
            }
        }
        #expect(await !Self.runs(Self.share, on: Self.sharing("", "Pessoas com acesso: Ana")))
        #expect(await !Self.runs(Self.share, on: Self.sharing("", and: [Self.text("a", "Ana")])), "only in the list of who has it")
        #expect(await !Self.runs(Self.share, on: Self.sharing("", and: [Self.row("r1", "Ana Silva"), Self.row("r2", "Ana Souza")])))
        #expect(await !Self.runs(Self.share, on: Self.sharing("", and: [Self.row("r1", "Ana"), Self.row("r2", "Ana")])))
        #expect(await !Self.runs(Self.share, on: Self.sharing("Ana", and: [Self.row("r1", "Ana")])))
        #expect(await !Self.runs(Self.share, on: Self.sharing(nil, "Pessoas com acesso: Ana", field: false)))
        let area = StepScreen.page([StepScreen.group("sheet", subrole: "AXApplicationDialog", [Self.text("w", "Pessoas com acesso: Ana"), StepScreen.box("who", "Adicionar pessoas", "bob@example.com"), Self.go("Compartilhar")])])
        #expect(await !Self.runs(Self.share, on: area))
    }

    @Test("a name that is not just the one said asks", arguments: ["Ana Paula", "Ana Bob", "Ana bob@example.com", "ana@outro-dominio.example", "ana@example.com bob@example.com", "Ana Silva Ana Souza", "Ana, Bob", "Bob", "", nil])
    func otherNames(_ who: String?) async { #expect(await !Self.runs(Self.share, on: Self.sharing(who))) }

    @Test("a permission that is not to read asks", arguments: [
        "Leitura e gravação", "Colaborador", "Contributor", "Can contribute", "Maintain", "Moderador", "Coproprietário", "Pode comentar", "Gestor", "Co-host", "Full access", "Editor", "Administrador", "Qualquer pessoa com o link", "Anyone with the link", "",
    ])
    func permissions(_ access: String) async {
        #expect(await !Self.runs(Self.share, on: Self.sharing("Ana", access: access)))
        #expect(await !Self.runs(Self.share, on: Self.sharing("Ana", and: [Self.menu("Função", access).with { $0.id = "role" }])))
        if !access.isEmpty { #expect(await !Self.runs(Self.share, on: Self.sharing("Ana", and: [StepScreen.button("role", access)]))) }
    }

    @Test("a window that says more asks", arguments: [
        "Bob também receberá o link", "Cc: Bob", "Ana e mais 3 pessoas", "Ana and 3 others", "Membros do grupo Marketing também terão acesso", "Este arquivo contém senhas", "Grupo: Ana e equipe", "Ana será administradora do projeto", "Ana pode editar",
        "Ana can edit", "Compartilhar “Senhas do banco.xlsx”", "Compartilhar pasta inteira", "Compartilhar 3 arquivos",
    ])
    func warnings(_ words: String) async {
        #expect(await !Self.runs(Self.share, on: Self.sharing("Ana", words)))
        #expect(await !Self.runs(Self.share, on: Self.sharing("Ana", and: [Self.text("t", words)])))
        #expect(await !Self.runs(Self.share, on: Self.sharing("Ana", and: [StepScreen.group("g", "AXGroup", []).with { $0.name = words }])))
    }

    @Test("another thing, button or place asks")
    func otherShares() async {
        #expect(await !Self.runs("compartilha o Relatório com a Ana", on: Self.sharing("Ana", "Compartilhar “Orçamento”")))
        #expect(await !Self.runs("compartilha o Relatório com a Ana", on: Self.sharing("Ana")), "the window does not say what it shares")
        #expect(await !Self.runs(Self.share, on: Self.sharing("Ana", "Compartilhar “Senhas”").with { $0.title = "Senhas do banco - Drive" }))
        for button in ["Compartilhar com Bob", "Share with Bob", "Compartilhar pasta inteira", "Share entire folder", "Compartilhar todos os contatos", "Convidar", "Enviar", "Publicar na web"] {
            #expect(await !Self.runs(Self.share, on: Self.sharing("Ana", button: button)), "\(button)")
        }
        #expect(await !Self.runs(Self.share, on: Self.sharing("Ana").with { $0.nodes[1].kids[0].kids[5].value = "Compartilhar com todos" }), "what the button says besides its name")
        // With nobody chosen yet, "Compartilhar" on the page only opens the window. One with a field for people is no such button.
        #expect(await !Self.runs(Self.share, on: StepScreen.page([StepScreen.line("who", "Adicionar", ""), Self.text("side", "Comentário de Ana"), Self.go("Compartilhar com Ana")])))
    }

    @Test("it runs only where the window shows that nobody else gets in and that they only read")
    func reachOfTheShare() async {
        for (said, words, button, closed, reads) in [(Self.share, "Compartilhar", "Compartilhar", "Restrito", "Leitor"), ("share this file with Ana", "Share", "Share", "Restricted", "Viewer")] {
            #expect(await Self.runs(said, on: Self.sharing("Ana", words, access: closed, role: reads, button: button)))
            for (access, role) in [(nil, nil), (closed, nil), (nil, reads), (closed, "Editor"), (closed, "Pode editar"), (closed, "")] as [(String?, String?)] {
                #expect(await !Self.runs(said, on: Self.sharing("Ana", words, access: access, role: role, button: button)), "\(access ?? "-") \(role ?? "-")")
            }
            let good = Self.sharing("Ana", words, access: closed, role: reads, button: button)
            for open in ["Qualquer pessoa com o link pode ver", "Todos com o link", "Link público", "Público na web", "Anyone with the link can view", "Everyone on the web", "Public link"] {
                let behind = good.with { $0.nodes[1].kids.append(Self.text("behind", open)) }
                #expect(await !Self.runs(said, on: behind), "\(open)")
                #expect(await !Self.runs(said, on: good, now: behind), "\(open)")
                #expect(await !Self.runs(said, on: good.with { $0.title = open }), "\(open)")
            }
        }
    }

    @Test("on a page that already speaks of the person, “Compartilhar” asks")
    func looseShare() async {
        for (said, button) in [(Self.share, "Compartilhar"), ("compartilha isso com a Ana e o Bob", "Compartilhar"), ("share this file with Ana", "Share")] { for origin in [ActionOrigin.planner, .fastPath] {
            for page in [StepScreen.page([Self.text("t", "Comentário de Ana"), Self.go(button)]), StepScreen.page([Self.text("t", "Relatório"), Self.go(button)]).with { $0.title = "Ana - Drive" }] {
                #expect(await !Self.runs(said, on: page, origin: origin), "\(said)")
            }
            #expect(await Self.runs(said, on: StepScreen.page([Self.text("t", "Relatório de março"), Self.go(button)]), origin: origin), "it only opens the window")
        } }
    }

    // MARK: Attaching asks

    @Test("the file, and the folder open on the side, are the same in both readings")
    func sameFile() async {
        for (said, button) in [(Self.attach, "Abrir"), ("attach this photo", "Open")] {
            let one = Self.picking([Self.row("r", "IMG_1234.jpg")], button)
            #expect(await Self.runs(said, on: one, now: one))
            #expect(await !Self.runs(said, on: one, now: Self.picking([Self.row("r", "IMG_5678.jpg")], button)))
            func beside(_ folder: String) -> StepScreen { Self.picking([StepScreen.group("side", "AXOutline", [Self.row("s", folder)]), Self.row("r", "IMG_1234.jpg")], button) }
            #expect(await Self.runs(said, on: beside("Downloads"), now: beside("Downloads")))
            #expect(await !Self.runs(said, on: beside("Downloads"), now: beside("Documentos")))
        }
    }

    @Test("a notice that what is chosen goes at once asks, wherever it is", arguments: [
        "O arquivo é enviado imediatamente.", "As fotos são publicadas assim que você escolher.", "Ao selecionar, o arquivo será enviado ao grupo.", "Enviar automaticamente", "Files are sent immediately.", "Your photo is posted as soon as you pick it.",
        "Uploads automatically", "Once you choose a file, it is shared.",
    ])
    func sentAtOnce(_ notice: String) async {
        for (said, button) in [(Self.attach, "Abrir"), ("attach this photo", "Open")] {
            let picker = Self.picking([Self.row("r", "IMG_1234.jpg")], button), behind = picker.with { $0.nodes[$0.nodes.count - 1].kids = [Self.text("behind", notice)] }
            #expect(await !Self.runs(said, on: behind))
            #expect(await !Self.runs(said, on: picker, now: behind))
        }
    }

    @Test("another file asks", arguments: ["senhas.txt", "id_rsa", ".env", "holerite-marco.pdf", "Passaporte.pdf", "passaporte.jpg", "IMG_1.jpg.exe", "foto", "Fotos", "Documentos"])
    func otherFiles(_ file: String) async {
        for (said, button) in [("anexa essa foto", "Abrir"), ("attach this photo", "Open"), ("anexa a foto", "Abrir"), ("anexa a foto praia", "Abrir"), ("attach the document", "Open")] {
            #expect(await !Self.runs(said, on: Self.picking([Self.row("r", file)], button)), "\(said)")
        }
    }

    @Test("two files, none, or a window that says more asks")
    func otherPickers() async {
        let photo = Self.row("r", "IMG_1234.jpg")
        for rows in [[], [photo.with { $0.isSelected = false }], [photo, Self.row("b", "IMG_1235.jpg")], [photo, Self.row("b", "senhas.txt")], [photo, Self.row("b", "Documentos")], [photo, StepScreen.group("i", "AXImage", []).with { $0.isSelected = true }],
                     [photo, StepScreen.group("l", "AXRow", [StepScreen.group("c", "AXCell", [Self.text("x", "b.jpg")]).with { $0.isSelected = true }])]] {
            #expect(await !Self.runs(Self.attach, on: Self.picking(rows)))
        }
        for other in [Self.text("t", "Todos os membros do grupo vão receber"), Self.box("c", "Enviar para todos", "1"), Self.menu("Formato", "Original"), StepScreen.line("n", "Nome", "x"), StepScreen.button("b", "Publicar")] {
            #expect(await !Self.runs(Self.attach, on: Self.picking([photo], "Abrir", [other])))
        }
        for button in ["Enviar arquivo", "Upload", "Abrir e enviar", "Selecionar tudo"] { #expect(await !Self.runs(Self.attach, on: Self.picking([photo], button)), "\(button)") }
    }

    // MARK: Clearing asks

    @Test("only what the browser itself says is of browsing or of searches is cleared")
    func whatHistory() async {
        for (said, button, words) in [(Self.clear, "Limpar Histórico", Self.sure), ("clear the history", "Clear History", "Clear browsing history?")] {
            let good = Self.clearing(words, button)
            #expect(await Self.runs(said, on: good))
            for vague in ["Tem certeza?", "Limpar o histórico?", "Are you sure?", "Clear history?"] { #expect(await !Self.runs(said, on: Self.clearing(vague, button)), "\(vague)") }
            for app in [StepScreen.messages, StepScreen.finder, StepScreen.mail, StepScreen.other] { #expect(await !Self.runs(said, on: good.with { $0.app = app }), "\(app.name)") }
            for title in ["Lixeira", "Meus arquivos", "Dados do site", "Senhas salvas", "Conversa com Ana e mensagens", "Trash", "Files", "Site data", "Saved passwords", "Chat"] { #expect(await !Self.runs(said, on: good.with { $0.title = title }), "\(title)") }
            for flow in [SensitiveFlow.messaging, .upload, .accountAccess] { #expect(await !Self.runs(said, on: good.with { $0.flows = [flow] })) }
            // The same words in a dialog that a page draws.
            let drawn = StepScreen.page([StepScreen.group("sheet", subrole: "AXApplicationDialog", [Self.text("words", words), StepScreen.button("no", "Cancelar"), Self.go(button)])])
            #expect(await !Self.runs(said, on: drawn))
        }
        #expect(await !Self.runs("limpa o histórico de downloads", on: Self.clearing("Limpar histórico de downloads?", "Limpar histórico de downloads")))
        #expect(await Self.runs("limpa o histórico de busca", on: Self.clearing("Limpar histórico de busca?", "Limpar histórico de busca")))
    }

    @Test("a warning of anything besides the history asks", arguments: [
        "Isso também apaga suas senhas salvas e cartões.", "Todos os seus projetos, arquivos e a sua conta serão apagados permanentemente.", "O histórico será apagado para todos os participantes.",
        "This will delete your data from iCloud and all synced devices.", "Você sairá da sua conta em todos os dispositivos.", "You will be signed out on all devices.", "Os cookies e outros dados de sites também serão removidos.",
    ])
    func otherWarnings(_ words: String) async {
        for (said, button) in [("limpa o histórico", "Limpar Histórico"), ("clear the history", "Clear History")] {
            #expect(await !Self.runs(said, on: Self.clearing(words, button)))
            #expect(await !Self.runs(said, on: Self.clearing("Limpar o histórico?", button, and: [Self.text("t", words)])))
        }
    }

    @Test("a marked box, another period, another button and a menu ask")
    func otherClears() async {
        for box in ["Senhas e outros dados de login", "Passwords and other sign-in data", "Cookies"] { for value in ["1", nil] { #expect(await !Self.runs(Self.clear, on: Self.clearing(Self.sure, and: [Self.box("c", box, value)]))) } }
        #expect(await !Self.runs(Self.clear, on: Self.clearing(Self.sure, and: [Self.menu("Dispositivos", "Todos")])))
        #expect(await !Self.runs(Self.clear, on: Self.clearing(Self.sure, and: [Self.menu("Limpar", "Tudo da conta")])))
        for button in ["Limpar todos os dados", "Clear all data", "Limpar", "Apagar", "Limpar Histórico e Dados dos Sites", "Limpar histórico de busca"] { #expect(await !Self.runs(Self.clear, on: Self.clearing(Self.sure, button)), "\(button)") }
        for item in [StepScreen.page([], bar: [Self.go("Limpar Histórico…").with { ($0.role, $0.raw) = (.menuItem, "AXMenuItem") }]),
                     Self.clearing(Self.sure).with { $0.nodes[0].kids[2].role = .menuItem; $0.nodes[0].kids[2].raw = "AXMenuItem" }, StepScreen.page([Self.go("Limpar Histórico")])] {
            #expect(await !Self.runs(Self.clear, on: item))
        }
    }

    // MARK: The reading

    @Test("the dialog is found in a new reading that numbers all again")
    func numberedAgain() async {
        for (said, screen) in Self.good {
            let now = screen.snapshot.renumbered()
            #expect(Set(now.elements.map(\.id)).intersection(screen.snapshot.elements.map(\.id)) == [ElementID(rawValue: "go")])
            #expect(await Self.runs(said, on: screen, now: screen))
            // The same button, no longer in the dialog.
            let loose = screen.with { screen in let last = screen.nodes.count - 1; screen.nodes[last].kids.append(contentsOf: [Self.text("w", "x")]) ; screen.nodes = screen.nodes.map { node in node.with { Self.undoDialogs(&$0) } } }
            #expect(await !Self.runs(said, on: screen, now: loose), "\(said)")
        }
    }
    private static func undoDialogs(_ node: inout Node) {
        if node.raw == "AXSheet" { node.raw = "AXGroup" }
        node.subrole = nil
        for index in node.kids.indices { undoDialogs(&node.kids[index]) }
    }

    @Test("a reading that is not whole, or finds something else now, asks")
    func reading() async {
        for (said, screen) in Self.good {
            #expect(await Self.runs(said, on: screen))
            #expect(await !Self.runs(said, on: screen, isRead: false))
            for cut in [screen.with { $0.truncated = true }, screen.with { $0.leftOut = true }] {
                #expect(await !Self.runs(said, on: screen, now: cut))
                #expect(await !Self.runs(said, on: cut, now: screen))
            }
            #expect(await !Self.runs(said, on: screen, now: StepScreen.page([])))
        }
        #expect(await !Self.runs(Self.share, on: Self.sharing("Ana"), now: Self.sharing("Bob")))
        #expect(await !Self.runs(Self.share, on: Self.sharing("Ana"), now: Self.sharing("Ana", button: "Publicar na web")))
        #expect(await !Self.runs(Self.attach, on: Self.good[1].1, now: Self.picking([Self.row("r", "senhas.txt")])))
        #expect(await !Self.runs(Self.clear, on: Self.good[2].1, now: Self.clearing("Isso também apaga suas senhas.")))
    }
}
