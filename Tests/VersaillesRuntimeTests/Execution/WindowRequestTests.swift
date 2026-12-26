import Foundation
import Testing
@testable import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
@testable import VersaillesRuntime
import VersaillesTestSupport

/// A window on one half of the screen, two side by side, an application hidden: macOS does it, and no screen shows a control
/// for it. Every application here is invented.
@Suite("Windows placed and hidden")
struct WindowRequestTests {
    private static func app(_ name: String, _ id: String, _ others: [String] = []) -> InstalledApp {
        InstalledApp(displayName: name, bundleID: id, path: "/Applications/\(name).app", alternateNames: others)
    }

    private static let finder = CitedApplicationFinder(applications: InstalledAppsCatalog(initialApps: [
        app("Lumora", "com.example.lumora"), app("Bloco Azul", "com.example.blue"), app("Cartas", "com.example.letters", ["Letters"]),
    ]), openBundleIDs: { ["com.example.lumora", "com.example.letters"] })
    private static let front = AppRef(bundleID: "com.example.lumora", name: "Lumora", pid: 7)

    /// The same requests on every system, by the names of the Mac's keys.
    private func lines(_ request: String) -> [String]? {
        func lines(on system: HostSystem) -> [String]? {
            WindowRequest.actions(for: request, front: Self.front, applications: Self.finder, on: system)?.compactMap { try? $0.line(on: system) }
        }
        let onAMac = lines(on: .mac)
        #expect(lines(on: .windows) == onAMac?.map(Self.onWindows), "\(request)")
        #expect(lines(on: .linux) == onAMac, "\(request)")
        return onAMac
    }

    /// What does there what `line` does on a Mac. No key has it: Ctrl+H is the history of a browser, and Ctrl with an arrow goes back a word.
    private static func onWindows(_ line: String) -> String {
        [left: "press window-left", right: "press window-right", hide: "press hide-app"][line] ?? line
    }

    private static let left = "press ctrl+fn+left", right = "press ctrl+fn+right", hide = "press cmd+h"

    // MARK: The words

    @Test("One half of the screen, for an application or for the window in front", arguments: [
        ("Põe o Lumora na esquerda.", [left]), ("lumora na metade direita da tela", [right]), ("E o Cartas na direita.", ["open \"Cartas\"", right]),
        ("joga essa janela pra direita", [right]), ("abre o Bloco Azul do lado esquerdo, por favor", ["open \"Bloco Azul\"", left]),
        ("agora encosta a janela do Cartas à esquerda", ["open \"Cartas\"", left]),
        ("Open my Bloco Azul app on the left", ["open \"Bloco Azul\"", left]), ("Put Lumora on the left.", [left]), ("And Letters on the right.", ["open \"Cartas\"", right]), ("move this window to the right half of the screen", [right]),
        ("can you snap this window left", [left]),
        // As recognizers write them.
        ("abre o bloco azul na esquerda", ["open \"Bloco Azul\"", left]), ("abre um bloco azul na esquerda", ["open \"Bloco Azul\"", left]),
        ("open the bloco azul on the left", ["open \"Bloco Azul\"", left]),
    ])
    func oneHalf(_ request: String, _ expected: [String]) { #expect(lines(request) == expected) }

    @Test("Two windows, each on its side", arguments: [
        "põe o Lumora na esquerda e o Cartas na direita", "abre o Lumora e o Cartas lado a lado", "deixa Lumora e Cartas um do lado do outro",
        "put Lumora on the left and Letters on the right", "Lumora and Letters side by side",
        "Lumora à esquerda, Cartas à direita", "Lumora on the left, Letters on the right", "coloca Lumora e Cartas lado a lado pra mim",
        "put Lumora and Letters side by side for me", "divide a tela entre o Lumora e o Cartas", "divide a tela entre o Lumora e o Cartas, por favor",
        "split the screen between Lumora and Letters", "please split the screen between Lumora and Letters for me",
        "põe o Lumora de um lado e o Cartas do outro", "deixa o Lumora num lado e o Cartas no outro lado", "put Lumora on one side and Letters on the other",
    ])
    func sideBySide(_ request: String) { #expect(lines(request) == [Self.left, "open \"Cartas\"", Self.right]) }

    @Test("An application or a window out of the way", arguments: [
        ("Esconde o Lumora.", [hide]), ("oculta essa janela", [hide]), ("esconde o cartas", ["open \"Cartas\"", hide]),
        ("Hide Lumora", [hide]), ("please hide this window", [hide]), ("hide Letters now", ["open \"Cartas\"", hide]),
    ])
    func hides(_ request: String, _ expected: [String]) { #expect(lines(request) == expected) }

    @Test("Anything else on one side goes to whoever reads the screen", arguments: [
        "põe o texto na esquerda", "alinha isso à direita", "põe isso na esquerda", "arrasta a foto pra direita", "vira à direita", "passa pra esquerda",
        "clica no Lumora na direita", "põe o Lumora na esquerda e o texto na direita", "põe o Lumora na esquerda da planilha", "põe o bloco azul na esquerda", "abre uma janela na esquerda",
        "esconde os comentários", "esconde isso", "esconde o Bloco Azul", "põe o texto e a foto lado a lado", "o Lumora ficou à esquerda no mercado",
        "put France on the map", "put the text on the left", "scroll right", "move the picture to the right", "hide the comments", "hide this", "turn left",
        "Lumora left", "", "abre o Lumora", "divide a tela", "divide a tela entre o Lumora e o texto", "divide a conta entre o Lumora e o Cartas",
        "divide a tela entre o Lumora, o Cartas e o Safari", "split the screen", "split the bill between Lumora and Letters", "split the screen between Lumora and the text",
        "divide a tela entre o Lumora e o Cartas?", "Lumora de um lado e Cartas do outro?", "split the screen between Lumora and Letters?", "“split the screen between Lumora and Letters”",
        "põe o Lumora de um lado", "põe o Lumora do outro lado", "o Lumora de um lado e o texto do outro", "put Lumora on the other side",
        "put Lumora and Letters on the other side", "põe o Lumora e o Cartas do outro lado", "Lumora à esquerda, texto à direita", "esconde isso pra mim", "pra mim", "for me",
        "por que a tela se divide entre o Lumora e o Cartas?", "como divide a tela entre o Lumora e o Cartas?",
        "Lumora à esquerda, Cartas à direita?", "Lumora on the left, Letters on the right?", "“Lumora on the left, Letters on the right”", "Lumora and Letters side by side for me?",
        // The grammar has these, and looks for a panel of that name first.
        "esconde o Lumora pra mim", "hide Letters for me",
    ])
    func nearMisses(_ request: String) { #expect(lines(request) == nil) }

    // MARK: The turn

    private static func screen(focused: Bool = true) -> AccessibilitySnapshot {
        let field = ScreenElement(id: ElementID(rawValue: "e1"), role: .textArea, rawRole: "AXTextArea", label: "Texto", isFocused: true, app: front)
        return AccessibilitySnapshot(app: front, elements: focused ? [field] : [], capturedAt: Date(timeIntervalSince1970: 0),
                                     focusedElement: focused ? field.id : nil)
    }

    private func route(_ request: String, menu: Menu?, on system: HostSystem = .mac) async throws -> (decision: RouteDecision, modelCalls: Int) {
        let generator = FakeGeneratorProvider(events: [.textDelta("done\n"), .finished(GenerationUsage(model: "fake", total: .zero))])
        var engine = TurnRouterEngine(fastPath: FastPathEngine(system: system), generator: generator,
                                      plannerPromptBuilder: PlannerPromptBuilder(configuration: PlannerPromptConfiguration(isWindows: system == .windows, isLinux: system == .linux)))
        engine.citedApplications = Self.finder
        engine.menuCommand = menu
        var transcript = RoutingFixtures.transcript(request)
        transcript.origin = .typed
        let decision = try await engine.route(transcript: transcript, snapshot: Self.screen(), screenImage: nil,
                                              context: RouterSessionContext(sessionOpen: true), speculated: nil)
        return (decision, generator.recordedRequests().count)
    }

    @Test("No model is asked, whether or not an application has to come to the front first", arguments: [
        ("põe o Lumora na esquerda", [left]), ("abre o Cartas e o Lumora lado a lado", ["open \"Cartas\"", left, "open \"Lumora\"", right]),
        ("esconde o Cartas", ["open \"Cartas\"", hide]), ("put Letters on the right", ["open \"Cartas\"", right]), ("hide Lumora", [hide]),
        ("abre o Bloco Azul na direita", ["open \"Bloco Azul\"", right]),
    ])
    func needsNoModel(_ request: String, _ expected: [String]) async throws {
        for system in HostSystem.allCases {
            let routed = try await route(request, menu: nil, on: system)
            guard case let .steps(steps, _, route) = routed.decision else { Issue.record("not local"); return }
            #expect(route == .local && steps.allSatisfy { $0.origin == .fastPath } && routed.modelCalls == 0)
            #expect(steps.compactMap { try? $0.action.line(on: system) } == (system == .windows ? expected.map(Self.onWindows) : expected))
        }
    }

    @Test("The window in front is placed by its menu, and what is left are steps", arguments: [
        ("põe essa janela na esquerda", []), ("put Lumora on the left and Letters on the right", ["open \"Cartas\"", right]),
    ])
    func placesTheFrontWindow(_ request: String, _ left: [String]) async throws {
        let menu = Menu(.pressed)
        guard case let .steps(steps, metrics, _) = try await route(request, menu: menu).decision else { Issue.record("not local"); return }
        #expect(steps.compactMap { try? $0.action.line } == left && metrics.pressedMenuItem)
        let asked = await menu.asked
        #expect(asked.count == 1 && asked[0].app == Self.front && asked[0].titles == WindowHalf.left.itemTitles)
    }

    @Test("On Windows the window is placed by itself, and no menu is asked for it", arguments: [MenuCommandOutcome.pressed, .notPressed])
    func noMenuPlacesItOnWindows(_ outcome: MenuCommandOutcome) async throws {
        let menu = Menu(outcome)
        guard case let .steps(steps, _, _) = try await route("põe essa janela na esquerda", menu: menu, on: .windows).decision else { Issue.record("not local"); return }
        #expect(steps.compactMap { try? $0.action.line(on: .windows) } == [Self.onWindows(Self.left)])
        #expect(await menu.asked.isEmpty)
    }

    @Test("The window in front fills the screen by the item that only goes in", arguments: ["põe a janela em tela cheia", "maximiza a janela", "make this window full screen"])
    func fillsTheScreenByItsMenu(_ request: String) async throws {
        let menu = Menu(.pressed)
        let routed = try await route(request, menu: menu)
        guard case let .steps(steps, metrics, _) = routed.decision else { Issue.record("not local"); return }
        #expect(steps.isEmpty && metrics.pressedMenuItem && routed.modelCalls == 0)
        let asked = await menu.asked
        #expect(asked.count == 1 && asked[0].app == Self.front && asked[0].titles == ScreenIntentResolver.fullScreenMenuTitles(enter: true))
    }

    /// The key would take it out on the Mac; on Windows the window is maximized by its own command.
    @Test("A window that already fills the screen has no such item, and no key is sent", arguments: [
        ("põe a janela em tela cheia", HostSystem.mac), ("make this window full screen", .mac),
        ("põe a janela em tela cheia", .windows), ("make this window full screen", .windows),
    ])
    func alreadyFillsTheScreen(_ request: String, _ system: HostSystem) async throws {
        let menu = Menu(.notPressed)
        let routed = try await route(request, menu: menu, on: system)
        if system == .mac {
            #expect(await menu.asked.count == 1, "the item is there, but already filled: no key is sent")
            if case let .steps(steps, _, .local) = routed.decision { Issue.record("done with \(steps)") }
        } else { #expect(await menu.asked.isEmpty) }
    }

    @Test("Neither a question nor Windows asks for that item", arguments: [("põe a janela em tela cheia?", HostSystem.mac), ("põe a janela em tela cheia", .windows)])
    func noItemForTheFullScreen(_ request: String, _ system: HostSystem) async throws {
        let menu = Menu(.pressed)
        _ = try await route(request, menu: menu, on: system)
        #expect(await menu.asked.isEmpty)
    }

    @Test("Where macOS has no such command the person is told so, and nothing else is tried")
    func tellsItCannot() async throws {
        let routed = try await route("põe o Lumora na esquerda e o Cartas na direita", menu: Menu(.notPressed))
        guard case let .planned(stream, _) = routed.decision else { Issue.record("not told"); return }
        var told: [PlannedStep] = []
        for try await step in stream { told.append(step) }
        #expect(told == [.control(.answer(PlannerAnswer(text: SpokenMessages.windowNotPlaced(.left), readsScreen: false)))] && routed.modelCalls == 0)
        #expect(SpokenMessages.windowNotPlaced(.right, preferredLanguages: ["pt-BR"]).contains("na direita"))
        #expect(SpokenMessages.windowNotPlaced(.left, preferredLanguages: ["en-US"]).contains("on the left"))
    }

    @Test("The gate lets the keys run, also with nobody knowing what has the focus: the system takes them before any application", arguments: [left, right], HostSystem.allCases)
    func gate(_ line: String, _ system: HostSystem) throws {
        let action = try #require(Action(line: system == .windows ? Self.onWindows(line) : line, on: system))
        func verdict(_ origin: ActionOrigin, focused: Bool) -> SafetyVerdictKind {
            let step = ActionStep(id: UUID(), action: action, origin: origin)
            var target = TargetContext(app: Self.front, element: Self.screen(focused: focused).elements.first)
            target.system = system
            let context = SafetyContext(target: target, now: Date(timeIntervalSince1970: 0))
            return SafetyGate().evaluate(step: step, context: context, taint: .clean, asksBefore: Set(ConfirmationCategory.allCases),
                                         requestText: "põe o Lumora na esquerda").verdict
        }
        for focused in [true, false] { #expect(verdict(.fastPath, focused: focused) == .allow && verdict(.planner, focused: focused) == .allow) }
    }

    // MARK: The menu

    private actor Menu: MenuCommandPressing {
        let outcome: MenuCommandOutcome
        private(set) var asked: [(titles: [String], submenus: [String], app: AppRef)] = []
        init(_ outcome: MenuCommandOutcome) { self.outcome = outcome }

        func pressMenuItem(titledAnyOf titles: [String], in app: AppRef, timeout: Duration) async -> MenuCommandOutcome {
            asked.append((titles, [], app))
            return outcome
        }
        func pressMenuItem(titledAnyOf titles: [String], inSubmenuTitledAnyOf submenus: [String], in app: AppRef, timeout: Duration) async -> MenuCommandOutcome {
            asked.append((titles, submenus, app))
            return outcome
        }
    }

    private func press(
        _ line: String, menu: Menu?, in app: AppRef = front, applications: FakeApplicationController? = nil, on system: HostSystem = .mac
    ) async throws -> (outcome: ActionOutcome, keys: [InputPrimitive]) {
        let input = FakeInputDriver(), applications = applications ?? FakeApplicationController(runningApplications: [app])
        let executor = ActionExecutor(input: input, applications: applications,
                                      accessibility: FakeAccessibilityReader(snapshots: [Self.screen()], frontmost: app),
                                      clock: RecordingClock(), menuCommand: menu, style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) },
                                      system: system)
        let step = ActionStep(id: UUID(), action: try #require(Action(line: line, on: system)), origin: .fastPath,
                              provenance: StepProvenance(referencedElementIDs: [], textFromScreen: false, snapshotGeneration: 1))
        let result = await executor.executeStep(step, approvedTarget: nil, approvedDropTarget: nil, approvedApplication: app)
        return (result.outcome, input.recordedPrimitives())
    }

    @Test("The item of the Window menu is pressed, and never the keys: those may change desktops")
    func pressesTheMenuItem() async throws {
        let menu = Menu(.pressed)
        let pressed = try await press(Self.left, menu: menu)
        #expect(pressed.outcome == .success && pressed.keys.isEmpty)
        let asked = await menu.asked
        #expect(asked.count == 1 && asked[0].app == Self.front)
        #expect(asked[0].titles.contains("Left") && asked[0].titles.contains("Esquerda") && !asked[0].titles.contains("Right"))
        #expect(asked[0].submenus == WindowHalf.menuTitles)
        #expect(try await press(Self.hide, menu: menu).keys == [.press(KeyCombo(key: "h", modifiers: [.command]))], "any other shortcut goes as it was")
        #expect(try await press(Self.right, menu: Menu(.unconfirmed)).outcome == .success, "it may have happened")
    }

    @Test("Without the item the step fails with its reason, and no key is sent")
    func noSuchCommand() async throws {
        let pressed = try await press(Self.right, menu: Menu(.notPressed))
        #expect(pressed.keys.isEmpty)
        guard case let .failed(reason) = pressed.outcome else { Issue.record("not a failure"); return }
        #expect(ActionExecutor.windowNotPlaced(reason) == .right)
        #expect(ActionExecutor.windowNotPlaced("No application known to be in front") == nil)
    }

    @Test("With nobody to press a menu the keys are sent")
    func keysWithoutAMenu() async throws {
        #expect(try await press(Self.left, menu: nil).keys == [.press(KeyCombo(key: "left", modifiers: [.control, .function]))])
    }

    /// Its question is gone because nothing is written there: so nothing is, whatever happens to the menu.
    @Test("In a terminal the keys never go, with no menu to press and with the item greyed", arguments: [left, right], [false, true])
    func neverTypedInATerminal(_ line: String, _ hasMenu: Bool) async throws {
        let terminal = AppRef(bundleID: "com.apple.Terminal", name: "Terminal", pid: 8)
        let pressed = try await press(line, menu: hasMenu ? Menu(.notPressed) : nil, in: terminal)
        #expect(pressed.keys.isEmpty)
        guard case let .failed(reason) = pressed.outcome else { Issue.record("not a failure"); return }
        #expect(ActionExecutor.windowNotPlaced(reason) == (line == Self.left ? .left : .right))
    }

    /// On Linux the shell moves the window by itself, for a terminal as for any other.
    @Test("In a terminal of any system the window goes where something can put it, with no key, and nobody is told that it went when it did not", arguments: [
        (HostSystem.mac, "com.apple.Terminal", "Terminal"), (.windows, "windowsterminal.exe", "Terminal"), (.linux, "org.gnome.Ptyxis", "Ptyxis"),
    ])
    func aTerminalOnEverySystem(_ system: HostSystem, _ id: String, _ name: String) async throws {
        let terminal = AppRef(bundleID: id, name: name, pid: 8)
        try #require(SurfaceClassifier.isShellSurface(app: terminal, on: system))
        for (line, half) in [(Self.left, WindowHalf.left), (Self.right, .right)] {
            for goes in [true, false] {
                let menu = Menu(goes ? .pressed : .notPressed), applications = FakeApplicationController(runningApplications: [terminal])
                if !goes { applications.refuseCommands() }
                let pressed = try await press(system == .windows ? Self.onWindows(line) : line, menu: menu, in: terminal, applications: applications, on: system)
                #expect(pressed.keys.isEmpty)
                #expect(await menu.asked.count == (system == .windows ? 0 : 1))
                if goes {
                    #expect(pressed.outcome == .success)
                } else {
                    guard case let .failed(reason) = pressed.outcome else { Issue.record("not a failure"); return }
                    #expect(ActionExecutor.windowNotPlaced(reason) == half)
                }
            }
        }
    }

    @Test("What no key of Windows does is done to the window, and nothing is typed", arguments: WindowsCommand.allCases.filter(\.isDoneWithoutKeys))
    func withNoKey(_ command: WindowsCommand) async throws {
        let applications = FakeApplicationController(runningApplications: [Self.front]), line = "press \(command.rawValue)"
        let done = try await press(line, menu: nil, applications: applications, on: .windows)
        #expect(done.outcome == .success && done.keys.isEmpty)
        #expect(applications.recordedCommands().map(\.command) == [command] && applications.recordedCommands().map(\.application) == [Self.front])

        applications.refuseCommands()
        let refused = try await press(line, menu: nil, applications: applications, on: .windows)
        guard case let .failed(reason) = refused.outcome else { Issue.record("not a failure"); return }
        #expect(refused.keys.isEmpty && ActionExecutor.windowNotPlaced(reason) == [.windowLeft: .left, .windowRight: .right][command])
    }

    @Test("What goes with the Windows key is typed", arguments: WindowsCommand.allCases.filter { !$0.isDoneWithoutKeys })
    func withTheWindowsKey(_ command: WindowsCommand) async throws {
        let applications = FakeApplicationController(runningApplications: [Self.front])
        #expect(try await press("press \(command.rawValue)", menu: nil, applications: applications, on: .windows).keys == [.press(KeyCombo(command))])
        #expect(applications.recordedCommands().isEmpty)
    }
}
