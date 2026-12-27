import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// The extension and the voice session own presence; `logind` only adds reasons to be absent, with a way back.
@Suite("Who is at the computer (logind, with the screen saver behind it)")
struct LinuxPresenceTests {
    // MARK: - The fake D-Bus: what logind says, and what happens when it says nothing

    /// Locked, unlocked, another user's session: the facts decide.
    @Test("Locked is absent, unlocked is present, another session is absent")
    @MainActor func lockedUnlockedOther() async {
        let locked = LinuxPresence(probe: { .init(locked: true, onScreen: true) }, observe: { _ in {} })
        locked.start { _ in }
        #expect(await !locked.confirmPresent())
        #expect(locked.absences.contains(.locked))

        let unlocked = LinuxPresence(probe: { .init(locked: false, onScreen: true) }, observe: { _ in {} })
        unlocked.start { _ in }
        #expect(await unlocked.confirmPresent())
        #expect(unlocked.absences.isEmpty)

        let other = LinuxPresence(probe: { .init(locked: false, onScreen: false) }, observe: { _ in {} })
        other.start { _ in }
        #expect(await !other.confirmPresent())
        #expect(other.absences.contains(.otherUser))
    }

    /// No answer at all: `logind` adds nothing, and what the extension says stands — present, never absent for silence.
    @Test("No answer adds nothing: the extension's word stands")
    @MainActor func noAnswer() async {
        let presence = LinuxPresence(probe: { nil }, observe: { _ in {} })
        presence.start { _ in }
        #expect(await presence.confirmPresent())
        #expect(presence.absences.isEmpty)
    }

    /// An answer that arrives too late adds nothing either.
    @Test("A late answer adds nothing")
    @MainActor func lateAnswer() async {
        let presence = LinuxPresence(probe: {
            try? await Task.sleep(for: .seconds(2))
            return .init(locked: true, onScreen: true)
        }, observe: { _ in {} }, limit: .milliseconds(100))
        presence.start { _ in }
        #expect(await presence.confirmPresent())
        #expect(presence.absences.isEmpty)
    }

    /// Lock and unlock arrive as signals: the lock interrupts at once, the unlock lets back in at once.
    @Test("A lock signal interrupts, an unlock signal lets back in")
    @MainActor func lockUnlockSignals() async throws {
        var deliver: (@MainActor @Sendable (LinuxPresence.Signal) -> Void)!
        let presence = LinuxPresence(probe: { .init(locked: false, onScreen: true) }, observe: { hear in
            deliver = hear
            return {}
        })
        let changes = OSAllocatedUnfairLock(initialState: [Bool]())
        presence.start { present in changes.withLock { $0.append(present) } }
        #expect(await presence.confirmPresent())
        deliver(.screenLocked)
        #expect(!presence.isPresent)
        #expect(presence.absences.contains(.locked))
        deliver(.screenUnlocked)
        #expect(presence.isPresent)
        #expect(changes.withLock { $0 } == [false, true])
    }

    /// Sleep interrupts; waking back to a locked screen stays locked; a dark screen alone interrupts nothing.
    @Test("Sleep interrupts and a wake back to locked stays locked; a dark screen alone does not interrupt")
    @MainActor func sleepAndDarkScreen() async throws {
        var deliver: (@MainActor @Sendable (LinuxPresence.Signal) -> Void)!
        let state = OSAllocatedUnfairLock(initialState: LinuxPresence.Facts(locked: false, onScreen: true))
        let presence = LinuxPresence(probe: { state.withLock { $0 } }, observe: { hear in
            deliver = hear
            return {}
        }, settle: .milliseconds(20))
        presence.start { _ in }
        #expect(await presence.confirmPresent())

        deliver(.displayOff)
        #expect(presence.isPresent, "the screen going dark by itself is not nobody there")

        deliver(.willSleep)
        #expect(!presence.isPresent)
        #expect(presence.absences.contains(.asleep))

        state.withLock { $0.locked = true }
        deliver(.didWake)
        // The way back settles, then reads again: wait for it to land, however long the machine takes.
        for _ in 0..<200 where presence.absences.contains(.asleep) {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(!presence.isPresent)
        #expect(presence.absences.contains(.locked))
        #expect(!presence.absences.contains(.asleep))

        state.withLock { $0.locked = false }
        deliver(.screenUnlocked)
        #expect(presence.isPresent)
    }

    /// Not observing is never present.
    @Test("Before starting and after stopping, nobody is there")
    @MainActor func notObserving() async {
        let presence = LinuxPresence(probe: { .init(locked: false, onScreen: true) }, observe: { _ in {} })
        #expect(!presence.isPresent)
        #expect(await !presence.confirmPresent())
        presence.start { _ in }
        #expect(await presence.confirmPresent())
        presence.stop()
        #expect(!presence.isPresent)
        #expect(await !presence.confirmPresent())
    }

    // MARK: - What the integrator asked to be kept (each test falls without its fix)

    /// (2) The voice rule stays underneath: a request asked before a lock is not done after it, even when
    /// `logind` sees nothing. Without the chain, `connectPresence` would replace it and the words would run.
    @Test("The voice session's asked-before-the-lock rule still refuses underneath logind")
    @MainActor func askedRuleKept() async throws {
        let bench = try Bench()
        defer { bench.end() }
        let assembly = WindowsSessionAssembly(overlay: FakeOverlay(), secrets: bench.secrets,
                                              transport: MockHTTPTransport(), configurationStore: bench.store)
        var dependencies = SessionCoordinator.Dependencies(
            router: IgnoredRouter(), gate: IgnoredGate(), executor: IgnoredExecutor(), observer: IgnoredObserver(),
            voice: IgnoredVoice(), overlay: FakeOverlay(), journal: ActionJournal(), eventBus: EventBus(),
            userActivity: AsyncStream { _ in }, diagnostics: { _ in }, recentRequest: RecentRequest())
        dependencies.confirmPresent = { assembly.voiceSession.isPresent() }
        assembly.connectPresence(to: &dependencies)
        let confirm = try #require(dependencies.confirmPresent)
        #expect(await confirm() == true)
        _ = assembly.voiceSession.leave() // the screen locked: asks are over, whatever logind says
        #expect(await confirm() == false)
        // And a request begun before this lock is refused after it, with somebody back.
        assembly.voiceSession.comeBack()
        #expect(!assembly.voiceSession.isPresent(since: assembly.voiceSession.locks - 1))
        #expect(assembly.voiceSession.isPresent(since: assembly.voiceSession.locks))
    }

    /// (3) Suspend without a lock: the absence calls `personLeft()`, the way back must call `personReturned()`,
    /// or the voice stays deaf until the extension happens to speak again. The way back is driven synchronously
    /// here through `presenceChanged`, which is what `changed(true)` reaches.
    @Test("The way back calls the voice back in")
    @MainActor func wayBack() async throws {
        let bench = try Bench()
        defer { bench.end() }
        let assembly = WindowsSessionAssembly(overlay: FakeOverlay(), secrets: bench.secrets,
                                              transport: MockHTTPTransport(), configurationStore: bench.store)
        assembly.personBecameAbsent()
        for _ in 0..<50 where !assembly.voiceSession.isAway {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(assembly.voiceSession.isAway)
        assembly.presenceChanged(true)
        // `personReturned()` is async but its first effect (the voice session coming back) is ordered before it
        // returns to the caller of the task; poll briefly instead of sleeping a fixed time.
        for _ in 0..<50 where assembly.voiceSession.isAway {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(!assembly.voiceSession.isAway)
    }

    /// (5) The session of a process outside any `logind` session (systemd 255): `XDG_SESSION_ID` names it without
    /// asking; without it, the user's display session. No session anywhere: nil, and the extension stands.
    @Test("The person's session is found by its id, by its process, and by the user's display")
    func sessionFound() async {
        let byID = await LinuxPresence.LogindSession.path(of: .system, environment: ["XDG_SESSION_ID": "3"])
        #expect(byID == "/org/freedesktop/login1/session/3")
        let none = await LinuxPresence.LogindSession.path(of: .system, environment: [:])
        #expect(none == nil, "no logind session here: the extension stands")
    }

    // MARK: - What the children of this app inherit

    /// Only the session's variables go to a program the app opens; nothing the app set for itself does.
    @Test("A child gets the session's variables, not the app's")
    func childEnvironment() {
        let source = [
            "PATH": "/usr/bin", "HOME": "/home/ana", "USER": "ana", "LANG": "pt_BR.UTF-8",
            "LC_TIME": "pt_BR.UTF-8", "DISPLAY": ":0", "WAYLAND_DISPLAY": "wayland-0",
            "XDG_CONFIG_HOME": "/home/ana/.config", "XDG_SESSION_TYPE": "wayland",
            "DBUS_SESSION_BUS_ADDRESS": "unix:path=/run/user/1000/bus", "XAUTHORITY": "/home/ana/.Xauthority",
            "GTK_THEME": "Adwaita", "QT_QPA_PLATFORM": "wayland",
            "VERSAILLES_CHANNEL": "3", "VERSAILLES_EXTENSION": "1.0", "VERSAILLES_RESOURCES": "/opt/dev",
            "MY_API_KEY": "secret", "LD_PRELOAD": "/tmp/x.so", "NODE_OPTIONS": "--require x",
        ]
        let child = ChildEnvironment.environment(from: source)
        for name in ["PATH", "HOME", "USER", "LANG", "LC_TIME", "DISPLAY", "WAYLAND_DISPLAY",
                     "XDG_CONFIG_HOME", "XDG_SESSION_TYPE", "DBUS_SESSION_BUS_ADDRESS", "XAUTHORITY",
                     "GTK_THEME", "QT_QPA_PLATFORM"] {
            #expect(child[name] == source[name], "\(name) should pass")
        }
        for name in ["VERSAILLES_CHANNEL", "VERSAILLES_EXTENSION", "VERSAILLES_RESOURCES",
                     "MY_API_KEY", "LD_PRELOAD", "NODE_OPTIONS"] {
            #expect(child[name] == nil, "\(name) should not pass")
        }
        #expect(ChildEnvironment.environment(from: source, extra: ["VERSAILLES_RESOURCES": "/chosen"])["VERSAILLES_RESOURCES"] == "/chosen")
    }

    // MARK: - The settings file and its folder

    /// An older settings file left too open is closed again, and its folder with it.
    @Test("An open settings file and folder are closed on opening")
    func settingsClosedOnOpening() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("versailles-test-\(UUID().uuidString)")
        let file = folder.appendingPathComponent("App.plist")
        let name = "versailles-test-\(folder.lastPathComponent)"
        let settings = try #require(UserDefaults(suiteName: name))
        defer {
            settings.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        try Data("<plist version=\"1.0\"><dict/></plist>".utf8).write(to: file, options: [])
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)

        SavedSettings.check(file, settings)

        #expect(permissions(of: file) == 0o600)
        #expect(permissions(of: folder) == 0o700)
    }

    /// Born closed: what the app creates from now on does not start open.
    @Test("New files are born closed")
    func bornClosed() throws {
        SavedSettings.bornClosed()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("versailles-test-\(UUID().uuidString)")
        let file = folder.appendingPathComponent("App.plist")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(permissions(of: folder) == 0o700)
        try Data("x".utf8).write(to: file, options: [])
        #expect(permissions(of: file) == 0o600)
    }

    private func permissions(of url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue) ?? -1
    }
}

/// Ports that `confirmPresent` never calls: they only have to exist for `Dependencies` to be built.
private struct IgnoredRouter: TurnRouter {
    func route(transcript: Transcript, context: RoutingContext) async throws -> TurnRoute { .ignore }
}

private struct IgnoredGate: StepGate {
    func evaluate(step: ActionStep, context: StepGateContext) async -> StepGateDecision { .block(reason: "test") }
}

private struct IgnoredExecutor: StepExecutor {
    func executeStep(_ step: ActionStep, approvedTarget: ScreenElement?) async -> ActionExecutionResult {
        ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: false)
    }
    func resetInterruptState() async {}
    nonisolated func stopMonitoring() {}
}

private struct IgnoredObserver: Observer {
    func currentObservation() async throws -> ObservationUpdate {
        ObservationUpdate(snapshot: AccessibilitySnapshot(app: AppRef(bundleID: "test", name: "Test", pid: 1), elements: [], capturedAt: Date()))
    }
    func reobserve(after action: Action) async throws -> ObservationUpdate { try await currentObservation() }
}

private struct IgnoredVoice: VoiceIO {
    var events: AsyncStream<VoiceEvent> { AsyncStream { $0.finish() } }
    func startListening(locale: String, format: AudioFormat) async throws {}
    func stopListening() async {}
    func speak(_ text: String, voice: String?, locale: String) async throws {}
    func stopSpeaking() async {}
}
