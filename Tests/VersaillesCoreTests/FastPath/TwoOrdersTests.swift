import Foundation
import Testing
@testable import VersaillesCore

/// Two orders in one sentence: both are done here, or the model gets what is not. Neither is lost with nobody told.
@Suite("Two orders said in one breath")
struct TwoOrdersTests {
    private struct Apps: FastPathApplicationResolving {
        private static let apps = [("Safari", "com.apple.Safari"), ("Mail", "com.example.mail"), ("Calculadora", "com.example.calculator"), ("Calculator", "com.example.calculator")]
        func resolveApplication(named name: String) -> FastPathApplication? { resolveExactApplication(named: name) }
        func resolveExactApplication(named name: String) -> FastPathApplication? {
            Self.apps.first { TextNormalizer.normalize($0.0) == TextNormalizer.normalize(name) }.map { FastPathApplication(displayName: $0.0, bundleID: $0.1) }
        }
        func isApplicationRunning(bundleID: String) -> Bool? { true }
    }

    private static let engine = FastPathEngine(appResolver: Apps(), system: .mac)

    private static func read(_ text: String, _ origin: RequestOrigin = .shortcut, on snapshot: AccessibilitySnapshot? = nil) -> FastPathDecision {
        let now = Date(timeIntervalSince1970: 0)
        return engine.evaluate(
            transcript: Transcript(id: UUID(), text: text, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "test", origin: origin, soundWhileSaid: false),
            sessionOpen: true, snapshot: snapshot, lastActionLine: nil)
    }

    private static func screen(_ titles: [String], asLabels: Bool = false) -> AccessibilitySnapshot {
        let elements = titles.enumerated().map {
            ScreenElement(id: ElementID(rawValue: "e\($0.offset)"), role: .tab, rawRole: "AXRadioButton", title: asLabels ? nil : $0.element, label: asLabels ? $0.element : nil, isEnabled: true)
        }
        return AccessibilitySnapshot(app: AppRef(bundleID: "com.example.safari", name: "Safari", pid: 1), windowTitle: "Início", elements: elements, capturedAt: Date(timeIntervalSince1970: 0))
    }

    private static func lines(_ decision: FastPathDecision) -> [String] { decision.actions.map { (try? $0.line) ?? "?" } }

    /// Why `whole` loses one of the two; nil when it does not.
    private static func lost(_ whole: FastPathDecision, _ first: FastPathDecision, _ second: FastPathDecision, said last: String) -> String? {
        if whole.stop || whole.clarification != nil || whole.route == .ignore { return "\(whole.route), stop \(whole.stop), \(String(describing: whole.clarification))" }
        guard whole.route == .local else {
            guard !whole.actions.isEmpty else { return nil }
            let rest = TextNormalizer.normalize(whole.remainder ?? "")
            return rest.hasSuffix(TextNormalizer.normalize(last)) ? nil : "left for the model: \(rest)"
        }
        let isThere = [first, second].allSatisfy { one in
            one.actions.allSatisfy(whole.actions.contains) && (one.intent == nil || one.intent == whole.intent)
        }
        return isThere ? nil : "only \(lines(whole)) \(String(describing: whole.intent))"
    }

    /// One of each kind of order the grammar closes: a scroll, keys, a tab by its name, the sound, what plays, a window, a page, an opening.
    private static let portuguese = [
        "rola pra baixo", "continua rolando pra baixo", "vai pro topo", "próxima aba", "fecha a aba", "vai pra aba do Correio", "nova aba", "volta", "recarrega a página",
        "aumenta o volume", "muta o som", "pausa o vídeo", "próxima música", "tela cheia", "minimiza a janela", "abre o Safari", "abre os ajustes de som", "desfaz", "aperta escape", "cria uma nota",
    ]
    private static let english = [
        "scroll down", "keep scrolling down", "go to the top", "next tab", "close the tab", "go to the Budget tab", "new tab", "go back", "reload the page",
        "turn the volume up", "mute the sound", "pause the video", "next song", "full screen", "minimize the window", "open Safari", "open Sound settings", "undo", "press escape", "create a note",
    ]

    @Test("every pair, in both orders", arguments: [(portuguese, [" e ", " e depois ", " aí ", ", "]), (english, [" and ", " and then ", " then ", ", "])])
    func pairs(_ orders: [String], _ joints: [String]) {
        let alone = orders.map { ($0, Self.read($0)) }
        for (text, decision) in alone { #expect(FastPathEngine.isWholeOrder(decision), "\(text) is no order by itself: \(decision)") }
        for (row, (first, one)) in alone.enumerated() {
            for (column, (second, other)) in alone.enumerated() where second != first {
                // Each joint in turn: every order is said with all of them, before and after.
                let text = first + joints[(row + column) % joints.count] + second
                if let lost = Self.lost(Self.read(text), one, other, said: second) { Issue.record("\(text): \(lost)") }
            }
        }
    }

    @Test("one that only the model does, before or after", arguments: [
        "rola pra baixo e manda um e-mail pra Ana", "manda um e-mail pra Ana e rola pra baixo", "próxima aba, resume a página", "aumenta o volume e me diz que horas são",
        "me diz que horas são em Tóquio e rola pra baixo", "go forward and scroll down", "rola pra baixo e pode mandar o resumo", "Versailles traduz isso e rola pra baixo", "fecha a aba, abre docs.example.com.br", "scroll down and send an email to Ana", "send an email to Ana and scroll down", "next tab, summarize the page",
    ])
    func oneForTheModel(_ text: String) {
        let decision = Self.read(text)
        #expect(decision.route == .planner && decision.actions.isEmpty && decision.intent == nil, "\(text): \(decision)")
    }

    @Test("the opening is still done at once, and the rest goes on", arguments: [
        ("abre o Safari, próxima aba", "próxima aba"), ("abre a calculadora aí tela cheia", "tela cheia"), ("open Safari, mute the sound", "mute the sound"),
    ])
    func openingFirst(_ text: String, _ rest: String) {
        let decision = Self.read(text)
        #expect(decision.route == .planner && decision.actions.count == 1 && decision.remainder == rest, "\(text): \(decision)")
    }

    /// The near misses: one order, with a joining word or a comma inside of it or around it.
    @Test("one order stays one", arguments: [
        "rola pra baixo, por favor", "rola pra baixo aí", "olha só, rola pra baixo", "deixa eu ver, rola pra baixo", "rola pra baixo e pronto", "rola pra baixo, para baixo",
        "vai para 1 hora e 20 minutos", "abre os ajustes de data e hora", "entra no Mercado Livre e pesquisa fone de ouvido", "fecha a aba Romeu e Julieta", "cria um e-mail novo",
        "abre o youtube e pesquisa gatos", "abre o youtube e pesquisa gatos e volta", "digita volta e pausa", "e rola pra baixo", "rola pra baixo e deixa eu ver", "rola pra baixo, para eu ver", "abre o Safari e entra no gmail",
        "scroll down, please", "let me see, scroll down", "open Date and Time settings", "go to the Romeo and Juliet tab", "scroll down and check this", "chega, aumenta o volume", "rola pra baixo, chega", "scroll, down",
    ])
    func oneOrder(_ text: String) {
        let decision = Self.read(text)
        #expect(FastPathEngine.isWholeOrder(decision), "\(text): \(decision)")
    }

    @Test("what stops the assistant alone is another order after one", arguments: ["fecha a aba, pausa", "close the tab, pause"])
    func pauseAfter(_ text: String) { #expect(Self.read(text).route == .planner, "\(text)") }

    @Test("a stop is still a stop", arguments: ["pausa e rola pra baixo", "para, próxima aba"])
    func stops(_ text: String) { #expect(Self.read(text).stop, "\(text)") }

    /// Who quotes and who refuses decides first, on the whole sentence.
    @Test("talk in a room is nobody's order", arguments: [
        "ele falou, próxima aba e rola pra baixo", "ele falou próxima aba e rola pra baixo", "ele falou \"próxima aba e rola pra baixo\"", "no vídeo ele diz, fecha a aba e rola pra baixo",
        "ela disse: aumenta o volume e próxima aba", "eu não pedi isso, próxima aba e rola pra baixo", "acho que não continua rolando pra baixo, rola pra cima",
        "he said, next tab and scroll down", "he said next tab and scroll down", "he said \"next tab and scroll down\"", "in the video he says, close the tab and scroll down",
        "I didn't ask for that, next tab and scroll down",
    ])
    func talk(_ text: String) {
        let decision = Self.read(text, .openMicrophone)
        #expect(decision.route == .ignore && decision.actions.isEmpty, "\(text): \(decision)")
    }

    @Test("a refusal is no order, whoever hears it", arguments: ["não continua rolando pra baixo e rola pra cima", "don't keep scrolling down and scroll up"], [RequestOrigin.shortcut, .openMicrophone])
    func refusal(_ text: String, _ origin: RequestOrigin) {
        let decision = Self.read(text, origin)
        #expect(decision.route == .ignore && decision.actions.isEmpty, "\(text): \(decision)")
    }

    /// In a room, only what this Mac does by itself makes a second order, unless it was called: the rest may be said to somebody.
    @Test func inARoom() {
        for text in ["próxima aba e rola pra baixo", "next tab and scroll down", "Versailles, próxima aba e rola pra baixo"] {
            #expect(Self.read(text, .openMicrophone).actions.count == 2, "\(text): \(Self.read(text, .openMicrophone))")
        }
        #expect(Self.read("Versailles, rola pra baixo e traduz isso", .openMicrophone).route == .planner)
        for text in ["rola pra baixo e traduz isso", "rola pra baixo, pega o sal pra mim"] {
            #expect(Self.read(text, .openMicrophone).actions == Self.read("rola pra baixo").actions, "\(text)")
        }
    }

    @Test("between quotes nothing is joined", arguments: ["fecha a aba \"Rio, Volta Redonda\"", "fecha a aba “Compras e Próxima Música”", "close the tab \"Shopping and Next Song\""])
    func quoted(_ text: String) {
        guard case .closeTab = Self.read(text).intent else { return #expect(Bool(false), "\(text): \(Self.read(text))") }
        // What comes after them is.
        #expect(Self.read(text + ", rola pra baixo").route == .planner, "\(text)")
    }

    @Test("a name on screen is whole, and the same words with no such name are two orders", arguments: [
        ("fecha a aba de Compras e Próxima Música", "Compras e Próxima Música - Loja"), ("vai pra aba Compras e Próxima Música", "Compras e Próxima Música"),
        ("close the tab Shopping and next song", "Shopping and Next Song"),
    ])
    func onScreen(_ text: String, _ title: String) {
        for asLabels in [false, true] {
            let decision = Self.read(text, on: Self.screen(["Início", title], asLabels: asLabels))
            #expect(FastPathEngine.isWholeOrder(decision), "\(text): \(decision)")
        }
        #expect(Self.read(text, on: Self.screen(["Início", "Compras", "Shopping"])).route == .planner, "\(text)")
    }

    /// This runs at each partial: with more pieces or words than that, the sentence is left as the grammar read it.
    @Test func howMuchIsRead() {
        let slowly = "rola pra baixo e bem devagar e bem de leve"
        #expect(Self.read(slowly + " e próxima aba").actions.count == 2)
        #expect(Self.read(slowly + " e sem pressa e próxima aba").actions == Self.read("rola pra baixo").actions)
        let further = "rola pra baixo bem devagar até chegar na parte onde aparece o nome do autor e a data em que o texto foi publicado "
        #expect(Self.read(further + "e depois próxima aba").actions.count == 2)
        #expect(Self.read(further + "no site e depois próxima aba").actions == Self.read("rola pra baixo").actions)
    }
}
