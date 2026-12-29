import Foundation
import Testing
@testable import VersaillesRuntime
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport

private let catalog = InstalledAppsCatalog(initialApps: [
    InstalledApp(displayName: "Bloco Azul (Nightly)", bundleID: "dev.test.blocoazul", path: "/Applications/Bloco Azul (Nightly).app"),
    InstalledApp(displayName: "Pomar Verde", bundleID: "dev.test.pomarverde", path: "/Applications/Pomar Verde.app"),
    InstalledApp(displayName: "Pomar Roxo", bundleID: "dev.test.pomarroxo", path: "/Applications/Pomar Roxo.app"),
    InstalledApp(displayName: "Lousa", bundleID: "dev.test.lousa", path: "/Applications/Lousa.app"),
    InstalledApp(displayName: "Terminal", bundleID: "com.apple.Terminal", path: "/System/Applications/Utilities/Terminal.app"),
])

private func open(_ name: String) -> PlannedStep {
    .action(ActionStep(id: UUID(), action: .openApplication(name: name), origin: .planner))
}

/// The name a model sends to be opened is for the installed app that "abre X" would open, settled before the question.
@Suite("OpenedByName")
struct OpenedByNameLoopTests {
    /// Plans `name`, and plans it again after a failure, as the model did.
    private struct Turn {
        let applications = FakeApplicationController()
        let overlay = LoopFakeOverlay(confirmationBehavior: .approve(delay: .zero))
        let journal = ActionJournal()
        let router: FakeTurnRouter
        let coordinator: SessionCoordinator

        init(_ name: String) {
            router = FakeTurnRouter(
                routeHandler: { _, _ in .planner(stream: makePlannedStream([open(name), .control(.done)])) },
                continueHandler: { _, _ in makePlannedStream([open(name), .control(.done)]) })
            let executor = ActionExecutor(
                input: FakeInputDriver(), applications: applications, accessibility: FakeAccessibilityReader(),
                applicationResolver: catalog, clock: RecordingClock())
            coordinator = SessionCoordinator(
                dependencies: SessionCoordinator.Dependencies(
                    router: router, gate: SafetyStepGate(ownProcessIdentity: AgentProcessIdentity(pids: []),
                                                         preferencesStore: InMemoryConfirmationPreferencesStore()),
                    executor: executor, observer: FakeObserver(), voice: FakeVoiceIO(), overlay: overlay,
                    journal: journal, eventBus: EventBus()),
                applicationResolver: catalog, system: .mac, timeSource: ManualTimeSource().source)
        }

        func run(_ request: String = "abre aquele programa de notas") async {
            await coordinator.runTurn(transcript: LoopTestFixtures.transcript(request))
        }

        var asked: [String] { get async { await overlay.confirmationRequests.map(\.summary) } }
        var said: [String] { get async { await overlay.states.compactMap(\.1) } }
        var opened: [String] { applications.recordedOpenedApplications() }
    }

    @Test func aNameTheRequestDoesNotSayIsAskedAboutByTheWholeNameAndThatAppOpens() async {
        let turn = Turn("Bloco Azul")
        await turn.run()
        let asked = await turn.asked
        #expect(asked.count == 1, "\(asked)")
        #expect(asked.first?.contains("Bloco Azul (Nightly)") == true, "\(asked)")
        #expect(turn.opened == ["dev.test.blocoazul"])
        #expect(await turn.journal.entries().first?.redactedLine?.contains("Bloco Azul (Nightly)") == true)
    }

    @Test func aNameTheRequestSaysOpensByTheWholeNameWithNoQuestion() async {
        let turn = Turn("Bloco Azul")
        await turn.run("abre o Bloco Azul e cria uma nota")
        #expect(await turn.asked.isEmpty)
        #expect(turn.opened.first == "dev.test.blocoazul")
        #expect(await turn.journal.entries().first?.redactedLine?.contains("Bloco Azul (Nightly)") == true)
    }

    @Test func theWordThatSaysItIsAnAppIsNoPartOfTheName() async {
        let turn = Turn("aplicativo Bloco Azul")
        await turn.run()
        #expect(turn.opened == ["dev.test.blocoazul"])
    }

    @Test func theExactNameOfAnOrdinaryAppOpensWithNoQuestionAsBefore() async {
        let turn = Turn("Lousa")
        await turn.run()
        #expect(await turn.asked.isEmpty)
        #expect(turn.opened == ["dev.test.lousa"])
    }

    @Test(arguments: ["abre aquele programa de comandos", "abre o Term e roda um comando"])
    func aTerminalNamedInPartIsStillAskedAbout(_ request: String) async {
        let turn = Turn("Term")
        await turn.run(request)
        let asked = await turn.asked
        #expect(asked.first?.contains("Terminal") == true, "\(asked)")
        #expect(turn.opened.first == "com.apple.Terminal")
    }

    @Test func severalAppsAreAskedForByNameAndNothingOpens() async {
        let turn = Turn("Pomar")
        await turn.run()
        #expect(await turn.asked.isEmpty)
        #expect(turn.opened.isEmpty)
        let said = await turn.said
        #expect(said.contains { $0.contains("Pomar Roxo") && $0.contains("Pomar Verde") }, "\(said)")
        #expect(await turn.router.continuationContexts.isEmpty)
    }

    @Test func aNameNoAppAnswersToAsksNothingAndTellsTheModelTheOnesThatSoundLikeIt() async {
        let turn = Turn("Lousinha")
        await turn.run()
        #expect(await turn.asked.isEmpty)
        #expect(turn.opened.isEmpty)
        let contexts = await turn.router.continuationContexts
        #expect(contexts.count == 1)
        #expect(contexts.first?.plannerNote?.contains("Lousinha") == true, "\(contexts.first?.plannerNote ?? "-")")
        #expect(contexts.first?.replanReason == ApplicationOpenFailure.notFoundReason("Lousinha"))
        let said = await turn.said
        #expect(said.contains { $0.contains("Lousinha") }, "\(said)")
    }

    @Test func theNamesThatSoundLikeAnUnknownOneGoToTheModel() async {
        let turn = Turn("Lowza")
        await turn.run()
        #expect(await turn.asked.isEmpty)
        let context = await turn.router.continuationContexts.first
        #expect(context?.plannerNote?.contains("Lousa") == true, "\(context?.plannerNote ?? "-")")
        // The reason is written to the log, which takes no name of an installed application.
        #expect(context?.replanReason == ApplicationOpenFailure.notFoundReason("Lowza"))
    }

    @Test func theNameAfterAppOfIsTheOneThatOpens() async {
        let turn = Turn("app da Lousa")
        await turn.run("abre o app da Lousa e cria uma nota")
        #expect(await turn.asked.isEmpty)
        #expect(turn.opened.first == "dev.test.lousa")
    }

    @Test func anUnknownAppOfIsSaidByItsNameAlone() async {
        let turn = Turn("aplicativo do Itaú")
        await turn.run()
        #expect(await turn.asked.isEmpty)
        #expect(await turn.router.continuationContexts.first?.replanReason == ApplicationOpenFailure.notFoundReason("Itaú"))
        let said = await turn.said
        #expect(said.contains { $0.contains("“Itaú”") }, "\(said)")
    }

    /// What the executor opens with no installed application of that name stays as the model wrote it.
    @Test(arguments: ["shell:Downloads", "configurações do wi-fi", "com.example.helper"])
    func whatTheExecutorOpensByItselfIsNotRenamed(_ name: String) {
        guard case .asWritten = NameToOpen(name, in: catalog, system: .windows) else {
            Issue.record("\(name)")
            return
        }
    }

    @Test func aBundleIdentifierNotInTheCatalogIsAskedAboutAsBefore() async {
        let turn = Turn("com.example.helper")
        await turn.run()
        #expect(await turn.asked.count >= 1)
    }
}

/// A follow-up with no name and no shortcut asks to close a program by a name said short: the key is pressed with no question only when the
/// rule that closes programs finds the one in front by that name, and once for each request.
@Suite("The name said to close")
struct NameSaidToCloseLoopTests {
    private static let apps = InstalledAppsCatalog(initialApps: [
        InstalledApp(displayName: "Ghostty", bundleID: "com.mitchellh.ghostty", path: "/Applications/Ghostty.app"),
        InstalledApp(displayName: "Lousa", bundleID: "dev.test.lousa", path: "/Applications/Lousa.app"),
        InstalledApp(displayName: "Maresia Nova", bundleID: "dev.test.maresianova", path: "/Applications/Maresia Nova.app"),
        InstalledApp(displayName: "Maresia Velha", bundleID: "dev.test.maresiavelha", path: "/Applications/Maresia Velha.app"),
        InstalledApp(displayName: "Mail", bundleID: "com.apple.mail", path: "/System/Applications/Mail.app"),
        InstalledApp(displayName: "Safari", bundleID: "com.apple.Safari", path: "/Applications/Safari.app"),
        InstalledApp(displayName: "Grok Bot", bundleID: "com.anysphere.sand", path: "/Applications/Grok Bot.app"),
        InstalledApp(displayName: "Notas", bundleID: "com.apple.Notes", path: "/System/Applications/Notes.app"),
        InstalledApp(displayName: "Bolsa", bundleID: "com.apple.stocks", path: "/System/Applications/Stocks.app"),
        InstalledApp(displayName: "Busca", bundleID: "dev.test.busca", path: "/Applications/Busca.app"),
        InstalledApp(displayName: "Fotos", bundleID: "com.apple.Photos", path: "/System/Applications/Photos.app"),
    ])
    private static let photos = AppRef(bundleID: "com.apple.Photos", name: "Fotos", pid: 19)
    private static let stocks = AppRef(bundleID: "com.apple.stocks", name: "Bolsa", pid: 14)
    private static let finding = AppRef(bundleID: "dev.test.busca", name: "Busca", pid: 15)
    private static let bot = AppRef(bundleID: "com.anysphere.sand", name: "Grok Bot", pid: 12)
    private static let notes = AppRef(bundleID: "com.apple.Notes", name: "Notas", pid: 13)
    private static let terminal = AppRef(bundleID: "com.mitchellh.ghostty", name: "Ghostty", pid: 7)
    private static let board = AppRef(bundleID: "dev.test.lousa", name: "Lousa", pid: 8)
    private static let tide = AppRef(bundleID: "dev.test.maresianova", name: "Maresia Nova", pid: 9)
    private static let mail = AppRef(bundleID: "com.apple.mail", name: "Mail", pid: 10)
    private static let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 11)

    private func run(_ said: String, in front: AppRef, keys: [String] = ["q"], origin: ActionOrigin = .fastPath,
                     asks: Set<ConfirmationCategory> = [], installed: InstalledAppsCatalog = apps, later: ActionOrigin? = nil,
                     does: [Action]? = nil, asksWithoutShortcut: Bool = true) async throws
        -> (questions: Int, pressed: Int) {
        let actions = try does ?? keys.map { .press(try KeyCombo(key: $0, modifiers: [.command])) }
        let steps = actions.enumerated().map { index, action in
            ActionStep(id: UUID(), action: action, origin: index > 0 ? later ?? origin : origin)
        }
        let router = FakeTurnRouter(
            routeHandler: { _, _ in
                origin == .fastPath ? .local(steps: steps) : .planner(stream: makePlannedStream(steps.map { .action($0) } + [.control(.done)]))
            },
            continueHandler: { _, _ in makePlannedStream([.control(.done)]) })
        let area = ScreenElement(
            id: ElementID(rawValue: "e1"), role: .textArea, rawRole: "AXTextArea", frame: Rect(x: 0, y: 40, width: 600, height: 400),
            isFocused: true, app: front)
        let observer = FakeObserver(snapshot: AccessibilitySnapshot(
            app: front, windowTitle: "projeto", elements: [area], capturedAt: Date(), truncated: false, focusedElement: area.id))
        let overlay = LoopFakeOverlay(confirmationBehavior: .approve(delay: .zero))
        let executor = FakeStepExecutor()
        let coordinator = SessionCoordinator(
            dependencies: SessionCoordinator.Dependencies(
                router: router,
                gate: SafetyStepGate(ownProcessIdentity: AgentProcessIdentity(pids: []),
                                     preferencesStore: InMemoryConfirmationPreferencesStore(
                    ConfirmationPreferences(asksBefore: asks, asksWithoutShortcut: asksWithoutShortcut)), system: .mac),
                executor: executor, observer: observer, voice: FakeVoiceIO(), overlay: overlay, journal: ActionJournal(), eventBus: EventBus()),
            // As the app assembles it: the system tells which programs are running, and by ear only one of those is taken.
            applicationResolver: DefaultBrowserApplicationResolver(base: installed, defaultBrowser: { nil }, isRunning: { _ in true }),
            system: .mac, timeSource: ManualTimeSource().source)
        var transcript = LoopTestFixtures.transcript(said)
        (transcript.origin, transcript.soundWhileSaid) = (.openMicrophone, false)
        await coordinator.runTurn(transcript: transcript)
        let questions = await overlay.confirmationRequests.count
        let pressed = await executor.executedSteps.count
        await coordinator.stop()
        return (questions, pressed)
    }

    @Test(arguments: [true, false])
    func aTerminalDoesAsToldForAWholeTurn(asksWithoutShortcut: Bool) async throws {
        let enter = Action.press(try KeyCombo(key: "return"))
        for (said, origin, does) in [
            ("Vai no terminal e abre o claude.", ActionOrigin.planner, [Action.typeText(text: "claude", into: nil), enter]),
            ("Digita Claude", .fastPath, [.typeText(text: "Claude", into: nil)]),
            ("Aperta Enter.", .planner, [enter]),
            ("Digita Claude e dá Enter", .fastPath, [.typeText(text: "Claude\n", into: nil)]),
        ] {
            let run = try await run(said, in: Self.terminal, origin: origin, does: does, asksWithoutShortcut: asksWithoutShortcut)
            #expect(run.questions == 0 && run.pressed == does.count, "\(said): \(run)")
        }
    }

    @Test(arguments: [ActionOrigin.fastPath, .planner])
    func theProgramInFrontWasNamed(origin: ActionOrigin) async throws {
        for said in ["Encerra o ghost.", "Fecha o Ghostty, por favor.", "quit ghost"] {
            let run = try await run(said, in: Self.terminal, origin: origin)
            #expect(run.questions == 0 && run.pressed == 1, "\(said): \(run)")
        }
        let browser = try await run("Encerra o navegador.", in: Self.safari, origin: origin)
        #expect(browser.questions == 0 && browser.pressed == 1, "\(browser)")
    }

    @Test(arguments: ["Fecha.", "Fecha isso.", "Encerra a lousa.", "Não fecha o ghost.", "Fecha o ghost.\nNão fecha o ghost."])
    func nobodyNamedTheProgramInFront(said: String) async throws {
        let run = try await run(said, in: Self.terminal)
        #expect(run.questions == 1, "\(said): \(run)")
    }

    @Test func aDoubtAboutWhichProgramStillAsks() async throws {
        // Two answer to the name, a service is no program, and "the browser" with a name may be another one.
        #expect(try await run("Fecha o Maresia.", in: Self.tide).questions == 1)
        #expect(try await run("Fecha o Gmail.", in: Self.mail).questions == 1)
        #expect(try await run("Fecha o navegador Firefox.", in: Self.safari).questions == 1)
        #expect(try await run("Fecha o Safari Technology Preview.", in: Self.safari).questions == 1)
        #expect(try await run("Encerra o ghost.", in: Self.board).questions == 1)
        #expect(try await run("Encerra o ghost.", in: Self.terminal, asks: [.closeOrQuit]).questions == 1)
    }

    /// The voice writes the name as it sounds.
    @Test(arguments: [ActionOrigin.fastPath, .planner])
    func theNameWrittenAsItSounds(origin: ActionOrigin) async throws {
        #expect(Self.apps.similarApplications(to: "groque bot").map(\.bundleID) == ["com.anysphere.sand"])
        let run = try await run("Fecha o groque bot.", in: Self.bot, origin: origin)
        #expect(run.questions == 0 && run.pressed == 1, "\(run)")
    }

    @Test func soundingLikeTheProgramInFrontIsNotAlwaysEnough() async throws {
        let two = InstalledAppsCatalog(initialApps: [
            InstalledApp(displayName: "Grok Bot", bundleID: "com.anysphere.sand", path: "/Applications/Grok Bot.app"),
            InstalledApp(displayName: "Groc Bot", bundleID: "dev.test.grocbot", path: "/Applications/Groc Bot.app"),
        ])
        #expect(try await run("Fecha o groque bot.", in: Self.bot, installed: two).questions == 1)
        #expect(try await run("Fecha o groque bot.", in: Self.board).questions == 1)
        #expect(try await run("Fecha as notas.", in: Self.notes).questions == 1)
        #expect(try await run("Fecha a aba.", in: Self.safari).questions == 1)
    }

    @Test func whatPassesWithNoQuestion() async throws {
        for (said, front) in [("Fecha o Ghost.", Self.terminal), ("Encerra o ghost, por favor.", Self.terminal), ("Fecha o navegador.", Self.safari),
                              ("Fecha o groque bot.", Self.bot), ("Fecha a bolsa.", Self.stocks), ("Fecha o Ghost e abre o Safari.", Self.terminal)] {
            let run = try await run(said, in: front)
            #expect(run.questions == 0 && run.pressed == 1, "\(said): \(run)")
        }
    }

    @Test func inDoubtItAsksAsBefore() async throws {
        for (said, front) in [
            ("Fecha o outro navegador.", Self.safari), ("Fecha a busca.", Self.finding), ("Fecha a foto.", Self.photos), ("Fecha a nota.", Self.notes), ("Fecha o Ghost, só amanhã.", Self.terminal),
            ("Fecha o Ghost, não fecha o Ghostty.", Self.terminal), ("‘fecha o Ghost’", Self.terminal), ("'fecha o Ghost'", Self.terminal),
        ] {
            let run = try await run(said, in: front)
            #expect(run.questions == 1, "\(said): \(run)")
        }
    }

    /// The closing of a request is the first one allowed, by whatever way it came.
    @Test(arguments: [ActionOrigin.fastPath, .planner])
    func aSecondClosingAfterALocalOneAsks(later: ActionOrigin) async throws {
        let run = try await run("Fecha o Safari.", in: Self.safari, keys: ["w", "q"], later: later)
        #expect(run.questions == 1 && run.pressed == 2, "\(run)")
    }

    /// The same request releases one closing and no other.
    @Test(arguments: [["w", "w"], ["w", "q"], ["q", "q"]])
    func oneClosingForEachRequest(keys: [String]) async throws {
        let run = try await run("Fecha o Safari.", in: Self.safari, keys: keys, origin: .planner)
        #expect(run.questions == 1 && run.pressed == 2, "\(keys): \(run)")
    }
}
