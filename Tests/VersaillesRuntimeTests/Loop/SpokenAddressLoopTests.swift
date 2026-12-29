import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

private actor RecordingApps: ApplicationController {
    let running: [AppRef]
    private(set) var openedApps: [String] = []
    private(set) var openedDefaultURLs: [URL] = []
    private(set) var openedWithApp: [(URL, AppRef)] = []

    init(running: [AppRef]) { self.running = running }

    func runningApplications() async throws -> [AppRef] { running }
    func open(application identifier: String) async throws -> AppRef {
        openedApps.append(identifier)
        return running.first { $0.name == identifier || $0.bundleID == identifier } ?? running[0]
    }
    func open(url: URL) async throws { openedDefaultURLs.append(url) }
    func open(url: URL, with application: AppRef) async throws { openedWithApp.append((url, application)) }
    func activate(_ app: AppRef) async throws {}
    func quit(_ app: AppRef, launchedSince start: Date) async throws {}
    func perform(_ command: WindowsCommand, in application: AppRef) async throws {}
}

@Suite("Spoken address chooses the right browser on all three systems")
struct SpokenAddressLoopTests {
    private static let cases: [(HostSystem, AppRef, AppRef)] = [
        (.mac, AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 1), AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit", pid: 2)),
        (.windows, AppRef(bundleID: "chrome.exe", name: "Chrome", pid: 3), AppRef(bundleID: "notepad.exe", name: "Notepad", pid: 4)),
        (.linux, AppRef(bundleID: "org.mozilla.firefox", name: "Firefox", pid: 5), AppRef(bundleID: "org.gnome.TextEditor", name: "Text Editor", pid: 6)),
    ]

    @Test("Uses frontmost browser when none was named, else the system default", arguments: cases)
    func frontmostOrDefaultBrowser(system: HostSystem, browser: AppRef, editor: AppRef) async throws {
        let url = try #require(URL(string: "https://example.com"))
        let step = ActionStep(id: UUID(), action: .openURL(url), origin: .fastPath)

        // Browser in front -> opens in that browser.
        let browserApps = RecordingApps(running: [browser])
        let browserSnapshot = AccessibilitySnapshot(app: browser, windowTitle: "Tab", elements: [], capturedAt: Date())
        let browserExecutor = ActionExecutor(
            input: FakeInputDriver(), applications: browserApps,
            accessibility: FakeAccessibilityReader(snapshots: [browserSnapshot], frontmost: browser), system: system)
        let browserCoordinator = SessionCoordinator(
            dependencies: SessionCoordinator.Dependencies(
                router: FakeTurnRouter { _, _ in .local(steps: [step]) }, gate: FakeStepGate(), executor: browserExecutor,
                observer: FakeObserver(snapshot: browserSnapshot), voice: FakeVoiceIO(), overlay: LoopFakeOverlay(),
                journal: ActionJournal(), eventBus: EventBus()),
            system: system)
        await browserCoordinator.runTurn(transcript: LoopTestFixtures.transcript("entra no example ponto com"))
        await browserCoordinator.stop()
        let openedWith = await browserApps.openedWithApp
        #expect(openedWith.map(\.0) == [url], "\(system)")
        #expect(openedWith.map(\.1.bundleID) == [browser.bundleID], "\(system)")
        #expect(await browserApps.openedDefaultURLs.isEmpty, "\(system)")

        // Non-browser in front -> opens in the system default browser.
        let editorApps = RecordingApps(running: [editor])
        let editorSnapshot = AccessibilitySnapshot(app: editor, windowTitle: "Doc", elements: [], capturedAt: Date())
        let editorExecutor = ActionExecutor(
            input: FakeInputDriver(), applications: editorApps,
            accessibility: FakeAccessibilityReader(snapshots: [editorSnapshot], frontmost: editor), system: system)
        let editorCoordinator = SessionCoordinator(
            dependencies: SessionCoordinator.Dependencies(
                router: FakeTurnRouter { _, _ in .local(steps: [step]) }, gate: FakeStepGate(), executor: editorExecutor,
                observer: FakeObserver(snapshot: editorSnapshot), voice: FakeVoiceIO(), overlay: LoopFakeOverlay(),
                journal: ActionJournal(), eventBus: EventBus()),
            system: system)
        await editorCoordinator.runTurn(transcript: LoopTestFixtures.transcript("entra no example ponto com"))
        await editorCoordinator.stop()
        #expect(await editorApps.openedDefaultURLs == [url], "\(system)")
        #expect(await editorApps.openedWithApp.isEmpty, "\(system)")
    }
}
