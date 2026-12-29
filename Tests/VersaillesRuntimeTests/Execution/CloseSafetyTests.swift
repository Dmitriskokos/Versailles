import Foundation
import Testing
@testable import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

@Suite("Close and TurnProgram safety across macOS, Windows and Linux")
struct CloseSafetyTests {
    private static func apps(for system: HostSystem) -> (browser: AppRef, mail: AppRef, files: AppRef, terminal: AppRef) {
        switch system {
        case .mac:
            (
                AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 10),
                AppRef(bundleID: "com.apple.mail", name: "Mail", pid: 11),
                AppRef(bundleID: "com.apple.finder", name: "Finder", pid: 12),
                AppRef(bundleID: "com.apple.Terminal", name: "Terminal", pid: 13)
            )
        case .windows:
            (
                AppRef(bundleID: #"c:\program files\google\chrome\application\chrome.exe"#, name: "Chrome", pid: 10),
                AppRef(bundleID: #"c:\program files\outlook\olk.exe"#, name: "Outlook", pid: 11),
                AppRef(bundleID: #"c:\windows\explorer.exe"#, name: "File Explorer", pid: 12),
                AppRef(bundleID: #"c:\windows\system32\wt.exe"#, name: "Terminal", pid: 13)
            )
        case .linux:
            (
                AppRef(bundleID: "google-chrome", name: "Chrome", pid: 10),
                AppRef(bundleID: "org.gnome.Evolution", name: "Evolution", pid: 11),
                AppRef(bundleID: "org.gnome.Nautilus", name: "Files", pid: 12),
                AppRef(bundleID: "org.gnome.Ptyxis", name: "Terminal", pid: 13)
            )
        }
    }

    private static func element(_ role: ElementRole, rawRole: String? = nil, in app: AppRef) -> ScreenElement {
        ScreenElement(
            id: ElementID(rawValue: "e1"), role: role, rawRole: rawRole ?? "AX\(role.rawValue.prefix(1).uppercased())\(role.rawValue.dropFirst())",
            frame: Rect(x: 10, y: 10, width: 80, height: 30), isEnabled: true, actions: ["AXPress"], app: app
        )
    }

    @Test("Opening an address, a folder, a tab/window/document shortcut, or clicking an item forgets the program",
          arguments: HostSystem.allCases)
    func openingInsideForgetsProgram(_ system: HostSystem) throws {
        let (browser, mail, files, terminal) = Self.apps(for: system)

        var urlTurn = TurnProgram()
        urlTurn.record(.openURL(URL(string: "https://youtube.com")!), resultApp: nil, front: browser, element: nil, system: system)
        #expect(urlTurn.single == nil, "\(system) openURL")

        var appThenURL = TurnProgram()
        appThenURL.record(.openApplication(name: browser.name), resultApp: browser, front: terminal, element: nil, system: system)
        appThenURL.record(.openURL(URL(string: "https://youtube.com")!), resultApp: nil, front: browser, element: nil, system: system)
        #expect(appThenURL.single == nil, "\(system) open app then URL")

        let shortcuts = system == .mac
            ? ["cmd+t", "cmd+n", "cmd+o", "cmd+shift+t", "cmd+shift+n"]
            : ["ctrl+t", "ctrl+n", "ctrl+o", "ctrl+shift+t", "ctrl+shift+n", "cmd+t", "cmd+n", "cmd+o"]
        for line in shortcuts {
            var turn = TurnProgram()
            turn.record(try #require(Action(line: "press \(line)", on: system)), resultApp: nil, front: browser, element: nil, system: system)
            #expect(turn.single == nil, "\(system) \(line)")
        }

        var openFile = TurnProgram()
        let fileRow = Self.element(.row, in: files)
        let openFileAction = system == .mac ? "press cmd+down" : "press return"
        openFile.record(try #require(Action(line: openFileAction, on: system)), resultApp: nil, front: files, element: fileRow, system: system)
        #expect(openFile.single == nil, "\(system) open file in file manager")

        for role in [ElementRole.link, .row, .cell, .tab, .menuItem, .menu] {
            var clickTurn = TurnProgram()
            let target = Self.element(role, in: mail)
            clickTurn.record(.click(target: .element(target.id), button: .left, count: 1), resultApp: nil, front: mail, element: target, system: system)
            #expect(clickTurn.single == nil, "\(system) click \(role)")

            var pressTurn = TurnProgram()
            pressTurn.record(.performElementAction(target.id, name: "AXPress"), resultApp: nil, front: mail, element: target, system: system)
            #expect(pressTurn.single == nil, "\(system) performElementAction \(role)")
        }

        var unknownClick = TurnProgram()
        unknownClick.record(.click(target: .point(Point(x: 20, y: 20)), button: .left, count: 1), resultApp: nil, front: mail, element: nil, system: system)
        #expect(unknownClick.single == nil, "\(system) click without element")

        var dockClick = TurnProgram()
        let dockItem = Self.element(.button, rawRole: "AXDockItem", in: files)
        dockClick.record(.click(target: .element(dockItem.id), button: .left, count: 1), resultApp: nil, front: files, element: dockItem, system: system)
        #expect(dockClick.single == nil, "\(system) dock item click")
    }

    @Test("Clicking an ordinary button or pressing Enter in a text field still keeps the program", arguments: HostSystem.allCases)
    func ordinaryButtonAndEnterKeepProgram(_ system: HostSystem) throws {
        let (_, _, _, terminal) = Self.apps(for: system)
        let button = Self.element(.button, in: terminal)
        var clickTurn = TurnProgram()
        clickTurn.record(.click(target: .element(button.id), button: .left, count: 1), resultApp: nil, front: terminal, element: button, system: system)
        #expect(clickTurn.single == terminal, "\(system) ordinary button click")

        let field = Self.element(.textField, in: terminal)
        var enterTurn = TurnProgram()
        enterTurn.record(try #require(Action(line: "press return", on: system)), resultApp: nil, front: terminal, element: field, system: system)
        #expect(enterTurn.single == terminal, "\(system) Enter in field")
    }

    @Test("Fast close without openApplication keeps expectedApplication and refuses when focus changed before execution",
          arguments: HostSystem.allCases)
    func focusChangeAfterDecisionRefusesClose(_ system: HostSystem) async throws {
        let (browser, _, _, terminal) = Self.apps(for: system)
        let installed = [browser, terminal].map {
            InstalledApp(displayName: $0.name, bundleID: $0.bundleID ?? $0.name, path: "/apps/\($0.name)")
        }
        let resolver = DefaultBrowserApplicationResolver(
            base: InstalledAppsCatalog(initialApps: installed),
            defaultBrowser: { nil },
            isRunning: { _ in true }
        )
        let frontSnapshot = AccessibilitySnapshot(app: terminal, elements: [], capturedAt: Date())
        let otherSnapshot = AccessibilitySnapshot(app: browser, elements: [], capturedAt: Date())
        let engine = TurnRouterEngine(
            fastPath: FastPathEngine(appResolver: resolver, system: system),
            generator: FakeGeneratorProvider(events: [.textDelta("done\n")])
        )
        let decision = try await engine.route(
            transcript: RoutingFixtures.transcript("fecha o Terminal"),
            snapshot: frontSnapshot,
            screenImage: nil,
            context: RouterSessionContext(sessionOpen: true, snapshotGeneration: 1),
            speculated: nil
        )
        guard case let .steps(steps, _, .local) = decision, let step = steps.first else {
            Issue.record("\(system) expected single local close step, got \(decision)")
            return
        }
        #expect(steps.count == 1)
        #expect(step.expectedApplication == terminal, "\(system) step must remember Terminal as expectedApplication")

        // Focus moves to the browser between decision and execution: nothing may be executed.
        let observer = FakeObserver(snapshot: otherSnapshot)
        let executor = FakeStepExecutor()
        let coordinator = SessionCoordinator(
            dependencies: .init(
                router: FakeTurnRouter { _, _ in .local(steps: [step]) },
                gate: FakeStepGate(),
                executor: executor,
                observer: observer,
                voice: FakeVoiceIO(),
                overlay: LoopFakeOverlay(),
                journal: ActionJournal(),
                eventBus: EventBus()
            ),
            applicationResolver: resolver,
            system: system
        )
        await coordinator.runTurn(transcript: RoutingFixtures.transcript("fecha o Terminal"))
        await coordinator.stop()
        #expect(await executor.executedSteps.isEmpty, "\(system) must not close the browser after focus changed")
    }

    @Test("After opening a URL or creating a new item, \"fecha ele\" is not kept locally and goes to the model",
          arguments: HostSystem.allCases)
    func afterOpeningInsideCloseItGoesToModel(_ system: HostSystem) async throws {
        let (browser, _, _, _) = Self.apps(for: system)
        let installed = [InstalledApp(displayName: browser.name, bundleID: browser.bundleID ?? browser.name, path: "/apps/\(browser.name)")]
        let resolver = DefaultBrowserApplicationResolver(
            base: InstalledAppsCatalog(initialApps: installed),
            defaultBrowser: { nil },
            isRunning: { _ in true }
        )
        let snapshot = AccessibilitySnapshot(app: browser, elements: [], capturedAt: Date())
        let firstActions: [Action] = [
            .openURL(URL(string: "https://youtube.com")!),
            try #require(Action(line: system == .mac ? "press cmd+n" : "press ctrl+n", on: system)),
            try #require(Action(line: system == .mac ? "press cmd+t" : "press ctrl+t", on: system)),
        ]
        for action in firstActions {
            let recent = RecentRequest()
            let observer = FakeObserver(snapshot: snapshot)
            let executor = FakeStepExecutor()
            let first = SessionCoordinator(
                dependencies: .init(
                    router: FakeTurnRouter { _, _ in .local(steps: [ActionStep(id: UUID(), action: action, origin: .fastPath)]) },
                    gate: FakeStepGate(), executor: executor, observer: observer,
                    voice: FakeVoiceIO(), overlay: LoopFakeOverlay(),
                    journal: ActionJournal(), eventBus: EventBus(), recentRequest: recent
                ),
                applicationResolver: resolver, system: system
            )
            await first.runTurn(transcript: RoutingFixtures.transcript("abre"))
            await first.stop()
            #expect(recent.program(now: .now) == nil, "\(system) \(action) must not keep browser for \"fecha ele\"")

            let generator = FakeGeneratorProvider(events: [.textDelta("done\n")])
            let engine = TurnRouterEngine(fastPath: FastPathEngine(appResolver: resolver, system: system), generator: generator)
            let second = SessionCoordinator(
                dependencies: .init(
                    router: InvokedRouter(engine: engine, agent: AgentProcessIdentity(), isOfOnePress: false, log: { _ in }),
                    gate: FakeStepGate(), executor: executor, observer: observer,
                    voice: FakeVoiceIO(), overlay: LoopFakeOverlay(),
                    journal: ActionJournal(), eventBus: EventBus(), recentRequest: recent
                ),
                applicationResolver: resolver, system: system
            )
            await second.runTurn(transcript: RoutingFixtures.transcript("fecha ele"))
            await second.stop()
            #expect(generator.recordedRequests().count == 1, "\(system) \(action) -> \"fecha ele\" must go to the model")
            let pressed = await executor.executedSteps.compactMap { if case .press = $0.action { try? $0.action.line(on: system) } else { nil } }
            #expect(!pressed.contains("press cmd+q") && !pressed.contains("press quit-app"), "\(system) \(action): \(pressed)")
        }
    }

    @Test("ActionExecutor checks frontmost right before pressing cmd+q on macOS and passes approvedApplication on Windows/Linux")
    func executorGuardsCloseTarget() async throws {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var calls = 0
            func next(initial: AppRef, other: AppRef, switchOnCall: Int) -> AppRef {
                lock.withLock {
                    calls += 1
                    return calls >= switchOnCall ? other : initial
                }
            }
        }
        struct FrontSwitchingReader: AccessibilityReader {
            let base: FakeAccessibilityReader
            let initial: AppRef
            let next: AppRef
            let switchOnCall: Int
            let counter = Counter()

            private func current() -> AppRef { counter.next(initial: initial, other: next, switchOnCall: switchOnCall) }

            func frontmostApplication() async throws -> AppRef? { current() }
            func frontmostResolution() async throws -> FrontmostResolution { .external(current()) }
            func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot { try await base.snapshot(query) }
            func element(at point: Point) async throws -> ScreenElement? { try await base.element(at: point) }
            func element(at point: Point, in app: AppRef) async throws -> ScreenElement? { try await base.element(at: point, in: app) }
            func perform(_ actionName: String, on element: ElementID) async throws { try await base.perform(actionName, on: element) }
            func setValue(_ value: String, on element: ElementID) async throws { try await base.setValue(value, on: element) }
            func focus(_ element: ElementID) async throws { try await base.focus(element) }
            func select(_ element: ElementID) async throws { try await base.select(element) }
            func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { base.changes(for: app) }
        }

        let macBrowser = AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 10)
        let macTerminal = AppRef(bundleID: "com.apple.Terminal", name: "Terminal", pid: 13)
        let reader = FrontSwitchingReader(
            base: FakeAccessibilityReader(frontmost: macTerminal),
            initial: macTerminal,
            next: macBrowser,
            switchOnCall: 2
        )
        let input = FakeInputDriver()
        let apps = FakeApplicationController(runningApplications: [macTerminal, macBrowser])
        let macExecutor = ActionExecutor(input: input, applications: apps, accessibility: reader, system: .mac)
        let macStep = ActionStep(id: UUID(), action: .press(try KeyCombo(key: "q", modifiers: [.command])), origin: .fastPath)
        let macResult = await macExecutor.executeStep(macStep, approvedTarget: nil, approvedDropTarget: nil, approvedApplication: macTerminal)
        #expect(macResult.outcome != ActionOutcome.success, "must fail when focus switched right before cmd+q")
        #expect(input.recordedPrimitives().isEmpty, "must press no key on the wrong program")

        for system in [HostSystem.windows, .linux] {
            let (browser, _, _, terminal) = Self.apps(for: system)
            let pcReader = FakeAccessibilityReader(frontmost: browser)
            let pcApps = FakeApplicationController(runningApplications: [terminal, browser])
            let pcExecutor = ActionExecutor(input: FakeInputDriver(), applications: pcApps, accessibility: pcReader, system: system)
            let quitStep = ActionStep(id: UUID(), action: .press(KeyCombo(.quitApp)), origin: .fastPath)
            let result = await pcExecutor.executeStep(quitStep, approvedTarget: nil, approvedDropTarget: nil, approvedApplication: terminal)
            #expect(result.outcome == ActionOutcome.success, "\(system) \(result.outcome)")
            #expect(pcApps.recordedCommands().map(\.command) == [.quitApp])
            #expect(pcApps.recordedCommands().map(\.application) == [terminal], "\(system) quit-app must receive Terminal, not the foreground browser")
        }
    }
}
