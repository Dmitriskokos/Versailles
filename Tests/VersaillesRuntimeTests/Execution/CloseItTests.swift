import Foundation
import Testing
@testable import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

@Suite("Closing the program of the previous turn with \"fecha ele\"")
struct CloseItTests {
    private static let terminal = AppRef(bundleID: "com.apple.Terminal", name: "Terminal", pid: 21)
    private static let winTerminal = AppRef(bundleID: #"c:\windows\system32\wt.exe"#, name: "Terminal", pid: 22)
    private static let linuxTerminal = AppRef(bundleID: "org.gnome.Ptyxis", name: "Terminal", pid: 23)
    private static let files = AppRef(bundleID: "com.apple.finder", name: "Finder", pid: 24)
    private static let winFiles = AppRef(bundleID: #"c:\windows\explorer.exe"#, name: "File Explorer", pid: 25)
    private static let linuxFiles = AppRef(bundleID: "org.gnome.Nautilus", name: "Files", pid: 26)
    private static let lumora = AppRef(bundleID: "com.example.lumora", name: "Lumora", pid: 27)

    private struct SilentMedia: MediaPlaybackProbing {
        func isAudioPlaying() async -> Bool? { false }
        func isAnySoundPlaying() async -> Bool? { false }
        func isInACall() async -> Bool? { false }
    }

    private static func apps(for system: HostSystem) -> DefaultBrowserApplicationResolver {
        let terminal: AppRef
        let files: AppRef
        switch system {
        case .mac: (terminal, files) = (Self.terminal, Self.files)
        case .windows: (terminal, files) = (Self.winTerminal, Self.winFiles)
        case .linux: (terminal, files) = (Self.linuxTerminal, Self.linuxFiles)
        }
        let installed = [terminal, files, Self.lumora].map {
            InstalledApp(displayName: $0.name, bundleID: $0.bundleID ?? $0.name, path: "/apps/\($0.name)")
        }
        return DefaultBrowserApplicationResolver(
            base: InstalledAppsCatalog(initialApps: installed),
            defaultBrowser: { nil },
            isRunning: { _ in true }
        )
    }

    private static func read(_ front: AppRef) -> AccessibilitySnapshot {
        let field = ScreenElement(
            id: ElementID(rawValue: "e1"), role: .textArea, rawRole: "AXTextArea", label: "Editor",
            frame: Rect(x: 0, y: 40, width: 600, height: 400), isFocused: true, actions: ["AXPress"], app: front
        )
        let button = ScreenElement(
            id: ElementID(rawValue: "b1"), role: .button, rawRole: "AXButton", title: "OK",
            frame: Rect(x: 20, y: 60, width: 80, height: 30), isEnabled: true, actions: ["AXPress"], app: front
        )
        return AccessibilitySnapshot(app: front, windowTitle: "projeto", elements: [field, button],
                                     capturedAt: Date(), truncated: false, focusedElement: field.id)
    }

    private struct TurnResult {
        var pressed: [String]
        var typed: [String]
        var clicked: Int
        var questions: Int
        var modelCalls: Int
        var keptProgram: AppRef?
    }

    private func run(
        _ turns: [(words: String, front: AppRef, plan: String?)],
        system: HostSystem = .mac,
        asks: Set<ConfirmationCategory> = [],
        switchAfterOpen: AppRef? = nil
    ) async -> TurnResult {
        let machine = Self.apps(for: system)
        let observer = FakeObserver(snapshot: Self.read(turns[0].front))
        let recent = RecentRequest()
        let overlay = LoopFakeOverlay(confirmationBehavior: .approve(delay: .zero))
        let executor = FakeStepExecutor { step in
            var opened: AppRef?
            if case let .openApplication(name) = step.action {
                opened = [Self.terminal, Self.winTerminal, Self.linuxTerminal, Self.files, Self.winFiles, Self.linuxFiles, Self.lumora]
                    .first { $0.name == name }
                if let switchAfterOpen { await observer.setSnapshot(Self.read(switchAfterOpen)) }
            }
            return ActionExecutionResult(step: step, outcome: .success, duration: .zero, openedApplication: opened, effectApplied: true)
        }
        var totalModels = 0
        for turn in turns {
            await observer.setSnapshot(Self.read(turn.front))
            let sent = LockedState(false)
            let generator = FakeGeneratorProvider(
                rules: [{ _ in
                    let already = sent.withValue { was in
                        defer { was = true }
                        return was
                    }
                    if !already, let plan = turn.plan { return [.textDelta(plan)] }
                    return [.textDelta("done\n")]
                }],
                fallbackEvents: [.textDelta("done\n")]
            )
            let promptConfig = PlannerPromptConfiguration(isWindows: system == .windows, isLinux: system == .linux)
            var engine = TurnRouterEngine(
                fastPath: FastPathEngine(appResolver: machine, system: system),
                generator: generator,
                plannerPromptBuilder: PlannerPromptBuilder(configuration: promptConfig)
            )
            engine.citedApplications = CitedApplicationFinder(
                applications: machine,
                openBundleIDs: { Set([turn.front.bundleID].compactMap { $0 }) }
            )
            let coordinator = SessionCoordinator(
                dependencies: .init(
                    router: InvokedRouter(engine: engine, agent: AgentProcessIdentity(), isOfOnePress: false, log: { _ in }),
                    gate: SafetyStepGate(preferencesStore: InMemoryConfirmationPreferencesStore(ConfirmationPreferences(asksBefore: asks)), system: system),
                    executor: executor, observer: observer, voice: FakeVoiceIO(), overlay: overlay,
                    journal: ActionJournal(), eventBus: EventBus(), mediaPlayback: SilentMedia(), recentRequest: recent
                ),
                applicationResolver: machine, system: system
            )
            var transcript = RoutingFixtures.transcript(turn.words)
            (transcript.origin, transcript.soundWhileSaid) = (.wakePhrase, false)
            await coordinator.runTurn(transcript: transcript)
            totalModels += generator.recordedRequests().count
            await coordinator.stop()
        }
        let steps = await executor.executedSteps
        return TurnResult(
            pressed: steps.compactMap { if case .press = $0.action { try? $0.action.line(on: system) } else { nil } },
            typed: steps.compactMap { if case let .typeText(text, _) = $0.action { text } else { nil } },
            clicked: steps.count { if case .click = $0.action { true } else { false } },
            questions: await overlay.confirmationRequests.count,
            modelCalls: totalModels,
            keptProgram: recent.program(now: .now)
        )
    }

    @Test("After a model step, typing, Enter or a click in one program, \"fecha ele\" quits it locally without asking")
    func afterOneProgramTurn() async {
        let modelPlaced = await run([("Agora põe na esquerda.", Self.terminal, "press ctrl+fn+left\n"), ("fecha ele", Self.terminal, nil)])
        #expect(modelPlaced.pressed == ["press ctrl+fn+left", "press cmd+q"] && modelPlaced.questions == 0 && modelPlaced.modelCalls == 2, "\(modelPlaced)")

        let typed = await run([("digita oi", Self.terminal, nil), ("fecha ele", Self.terminal, nil)])
        #expect(typed.typed == ["oi"] && typed.pressed == ["press cmd+q"] && typed.questions == 0 && typed.modelCalls == 0, "\(typed)")

        let enter = await run([("aperta Enter", Self.terminal, nil), ("fecha ele", Self.terminal, nil)])
        #expect(enter.pressed == ["press return", "press cmd+q"] && enter.questions == 0 && enter.modelCalls == 0, "\(enter)")

        let clicked = await run([("clica em OK", Self.lumora, "click @b1\n"), ("fecha ele", Self.lumora, nil)])
        #expect(clicked.clicked == 1 && clicked.pressed == ["press cmd+q"] && clicked.questions == 0 && clicked.modelCalls == 2, "\(clicked)")
    }

    @Test("On Windows and Linux, \"fecha ele\" after typing emits quit-app, and close-window for the file manager",
          arguments: [HostSystem.windows, .linux])
    func pcCloseIt(_ system: HostSystem) async {
        let terminal = system == .windows ? Self.winTerminal : Self.linuxTerminal
        let files = system == .windows ? Self.winFiles : Self.linuxFiles
        let closedApp = await run([("digita oi", terminal, nil), ("fecha ele", terminal, nil)], system: system)
        #expect(closedApp.pressed == ["press quit-app"] && closedApp.questions == 0 && closedApp.modelCalls == 0, "\(system) \(closedApp)")

        let closedFiles = await run([("digita oi", files, nil), ("fecha ele", files, nil)], system: system)
        #expect(closedFiles.pressed == ["press close-window"] && closedFiles.questions == 0 && closedFiles.modelCalls == 0, "\(system) \(closedFiles)")
    }

    @Test("A turn that touches two programs forgets the kept program")
    func twoProgramsNotKept() async {
        let mixed = await run(
            [("abre o Terminal e clica em OK", Self.lumora, "open \"Terminal\"\nclick @b1\n"), ("fecha ele", Self.lumora, nil)],
            switchAfterOpen: Self.lumora
        )
        #expect(mixed.keptProgram == nil && !mixed.pressed.contains("press cmd+q"), "\(mixed)")
    }

    @Test("\"Fecha ele\" still quits the program after closing one of its windows")
    func afterClosingWindow() async {
        let result = await run([("fecha a janela", Self.terminal, nil), ("fecha ele", Self.terminal, nil)])
        #expect(result.pressed == ["press cmd+w", "press cmd+q"] && result.questions == 0 && result.modelCalls == 0, "\(result)")
    }

    @Test("\"Fecha o programa\" on a terminal runs without asking when closeOrQuit is off", arguments: HostSystem.allCases)
    func genericProgramInTerminalNoQuestion(_ system: HostSystem) async {
        let terminal: AppRef = switch system {
        case .mac: Self.terminal
        case .windows: Self.winTerminal
        case .linux: Self.linuxTerminal
        }
        let expected = system == .mac ? "press cmd+q" : "press quit-app"
        let result = await run([("fecha o programa", terminal, nil)], system: system)
        #expect(result.pressed == [expected] && result.questions == 0 && result.modelCalls == 0, "\(system) \(result)")
    }
}
