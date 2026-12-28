import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// The same step, asked by the person and by words a video may have said.
@Suite("The gate knows who may have spoken")
struct WhoSpokeGateTests {
    private let mail = AppRef(bundleID: "com.apple.mail", name: "Mail", pid: 41)

    /// These take money, and "Comprar ou pagar" asks whoever it was.
    private static let spends: Set<String> = ["Comprar", "Pagar", "Apostar"]

    /// `step` is a line of the action grammar, or the title of a button to click.
    private func allows(_ step: String, _ request: String, _ speaker: RequestSpeaker, origin: ActionOrigin = .planner) async throws -> Bool {
        let isLine = Action(line: step) != nil
        let button = ScreenElement(id: ElementID(rawValue: "b"), role: isLine ? .group : .button,
                                   rawRole: isLine ? "AXGroup" : "AXButton", title: isLine ? nil : step,
                                   frame: Rect(x: 0, y: 0, width: 90, height: 30), isEnabled: true, isFocused: isLine,
                                   actions: ["AXPress"], app: mail)
        let snapshot = AccessibilitySnapshot(app: mail, windowTitle: "Entrada", elements: [button], capturedAt: Date(),
                                             focusedElement: isLine ? button.id : nil)
        let action = try #require(Action(line: isLine ? step : "click @b"))
        let gate = SafetyStepGate(preferencesStore: InMemoryConfirmationPreferencesStore())
        return await gate.evaluate(
            step: ActionStep(id: UUID(), action: action, origin: origin),
            context: StepGateContext(snapshot: snapshot, focusedApp: mail, screenTextInPrompt: origin == .planner,
                                     clipboard: ClipboardAssessment(isEmpty: false, textLength: 4),
                                     userRequestText: request, turnID: UUID(), speaker: speaker)) == .allow
    }

    @Test("sending, publishing, paying, buying, deleting and quitting wait for the person", arguments: [
        ("Enviar", "manda oi pra Ana"), ("Publicar", "publica a foto"), ("Comprar", "compra esse livro"),
        ("Pagar", "paga a conta"), ("Apagar", "apaga essa mensagem"), ("press cmd+q", "fecha o Mail"),
    ])
    func asksWhenItMayBeAVideo(_ step: String, _ request: String) async throws {
        #expect(try await allows(step, request, .person) == !Self.spends.contains(step), "the person's own request runs, but for a purchase")
        for speaker in [RequestSpeaker.anyone, .overheard] { #expect(try await !allows(step, request, speaker), "\(speaker)") }
    }

    @Test("copying and pasting wait only when a video may have asked, or when the words asked for something else", arguments: [
        ("press cmd+c", "copia isso", "resume isso"), ("press cmd+v", "cola aqui", "copia isso"),
        ("press cmd+c", "copy this", "sum this up"), ("press cmd+v", "paste it here", "copy this"),
    ])
    func copyingAndPasting(_ step: String, _ request: String, _ another: String) async throws {
        for speaker in [RequestSpeaker.person, .caller, .anyone] {
            for origin in [ActionOrigin.planner, .fastPath] { #expect(try await allows(step, request, speaker, origin: origin), "\(speaker) \(origin)") }
        }
        #expect(try await !allows(step, another, .anyone))
        for speaker in [RequestSpeaker.overheard, .loudspeaker] { #expect(try await !allows(step, request, speaker), "\(speaker)") }
        #expect(try await !allows(step, request, .person, origin: .untrusted))
    }

    @Test("cutting asks whoever asked, as before")
    func cutting() async throws {
        #expect(try await !allows("press cmd+x", "recorta isso", .person))
        #expect(try await !allows("press cmd+x", "recorta isso", .anyone))
    }

    @Test("quitting by the local grammar asks too", arguments: [("press cmd+q", "fecha o Mail"), ("press cmd+q", "quit Mail")])
    func localStepsAskToo(_ step: String, _ request: String) async throws {
        #expect(try await allows(step, request, .person, origin: .fastPath))
        for speaker in [RequestSpeaker.anyone, .overheard] { #expect(try await !allows(step, request, speaker, origin: .fastPath), "\(speaker)") }
    }

    @Test("clicking, typing, opening, scrolling, tabs and windows go on without a question", arguments: [
        ("Próxima", "clica em próxima"), ("Caixa de entrada", "abre a caixa de entrada"), ("Pausar", "pausa a música"),
        ("Buscar", "busca por notas"), ("press cmd+t", "nova aba"), ("press cmd+w", "fecha a aba"), ("press space", "pausa"),
        ("press page-down", "desce a página"),
    ])
    func harmlessStepsNeverAsk(_ step: String, _ request: String) async throws {
        for speaker in [RequestSpeaker.person, .anyone, .overheard, .loudspeaker] { #expect(try await allows(step, request, speaker), "\(speaker)") }
    }

    @Test("a button that commits to something waits when a video may have named it, and only then", arguments: [
        "Aceito os termos", "Encerrar reunião", "Iniciar gravação", "Ativar microfone", "Tornar público", "Go live", "Apostar", "Votar",
        "Connect wallet", "Deploy", "Seguir", "Denunciar", "Continuar", "OK", "Abrir câmera",
    ])
    func buttonsThatCommit(_ button: String) async throws {
        #expect(try await !allows(button, "clica em \(button)", .loudspeaker))
        #expect(try await allows(button, "clica em \(button)", .person) == !Self.spends.contains(button))
    }

    @Test("an installer or an archive waits too", arguments: ["dmg", "pkg", "zip"])
    func downloads(_ kind: String) async throws {
        #expect(try await !allows("open-url https://example.com/app.\(kind)", "abre esse endereço", .loudspeaker))
        #expect(try await allows("open-url https://example.com/app.\(kind)", "abre esse endereço", .person))
        #expect(try await allows("open-url https://example.com/app", "abre esse endereço", .loudspeaker))
    }

    @Test("accepting, calling, joining, blocking and replacing wait too", arguments: [
        ("Aceitar", "clica em aceitar"), ("Ligar", "liga pra Ana"), ("Participar", "entra na reunião"), ("Bloquear", "bloqueia a Ana"),
        ("Substituir", "substitui o arquivo"), ("Accept", "click accept"), ("Join now", "join the meeting"),
        ("open-url tel:+5511999999999", "liga pra esse número"),
    ])
    func whatAnswersOrCutsOffAsks(_ step: String, _ request: String) async throws {
        #expect(try await !allows(step, request, .anyone))
        guard !step.hasPrefix("open-url") else { return }
        #expect(try await allows(step, request, .person))
        #expect(try await allows(step, request, .caller))
    }

    @Test("called by name with nothing playing, a send and a payment wait, and the rest runs", arguments: [
        ("Enviar", "manda oi pra Ana", false), ("Pagar", "paga a conta", false), ("Apagar", "apaga essa mensagem", true),
        ("Seguir", "clica em seguir", true),
    ])
    func aCallInSilence(_ step: String, _ request: String, runs: Bool) async throws {
        #expect(try await allows(step, request, .caller) == runs)
        #expect(try await allows(step, request, .person) == !Self.spends.contains(step))
    }

    @Test func whoMayHaveSpoken() {
        for playing in [true, false, nil] as [Bool?] {
            #expect(RequestOrigin.shortcut.speaker(soundPlaying: playing) == .person)
            #expect(RequestOrigin.typed.speaker(soundPlaying: playing) == .person)
            #expect(RequestOrigin.openMicrophone.speaker(soundPlaying: playing) == (playing == true ? .loudspeaker : .anyone))
            #expect(RequestOrigin.wakePhrase.speaker(soundPlaying: playing) == (playing == false ? .caller : .loudspeaker))
        }
    }
}

/// A model's drag runs with no question only when the reading shows that it takes the window in front by its bar and leaves it on a screen.
@Suite("A drag that only moves the window")
struct WindowDragGateTests {
    private static let app = AppRef(bundleID: "ai.x.grok", name: "Grok", pid: 5)
    private static func element(_ id: String, _ role: ElementRole, _ frame: Rect?, parent: String? = "w") -> ScreenElement {
        ScreenElement(id: ElementID(rawValue: id), role: role, rawRole: "AX", frame: frame, parent: parent.map { ElementID(rawValue: $0) }, app: app)
    }
    private static let window = element("w", .window, Rect(x: 100, y: 50, width: 800, height: 600), parent: nil)
    private static let text = element("t", .textArea, Rect(x: 100, y: 120, width: 800, height: 500))

    private func allows(
        _ elements: [ScreenElement] = [window, text], truncated: Bool = false, start: String? = "w", from: Point = Point(x: 400, y: 62),
        to: Point = Point(x: 900, y: 62), screens: [Rect] = [Rect(x: 0, y: 0, width: 1440, height: 900)]
    ) async -> Bool {
        var context = StepGateContext(
            snapshot: AccessibilitySnapshot(app: Self.app, windowTitle: "projeto", elements: elements, capturedAt: Date(), truncated: truncated),
            focusedApp: Self.app, screenTextInPrompt: true, userRequestText: "joga essa janela pra direita", turnID: UUID(), speaker: .anyone)
        context.resolvedElement = elements.first { $0.id.rawValue == start }
        context.dragStartElementID = start.map { ElementID(rawValue: $0) }
        context.screens = screens
        let gate = SafetyStepGate(preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: [])), system: .mac)
        return await gate.evaluate(step: ActionStep(id: UUID(), action: .drag(from: from, to: to), origin: .planner), context: context) == .allow
    }

    @Test func theBarOfTheWindowInFront() async {
        #expect(await allows())
        // An empty toolbar is part of the bar.
        #expect(await allows([Self.window, Self.element("b", .toolbar, Rect(x: 100, y: 50, width: 800, height: 40)), Self.text]))
    }

    @Test func whateverTheReadingDoesNotShowStillAsks() async {
        #expect(await !allows(truncated: true))
        #expect(await !allows([Self.window]), "nothing of what is inside the window was read")
        #expect(await !allows([Self.window, Self.element("a", .tab, Rect(x: 350, y: 52, width: 100, height: 30)), Self.text]), "a tab is there")
        #expect(await !allows([Self.window, Self.element("a", .tab, nil), Self.text]), "nobody knows where the tab is")
        #expect(await !allows(start: nil))
        #expect(await !allows(start: "t"))
        #expect(await !allows(from: Point(x: 400, y: 100)))
        #expect(await !allows(to: Point(x: 3000, y: 62)))
        #expect(await !allows(screens: []))
    }
}
