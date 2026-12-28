import CLinux
import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// The extension has its word and `logind` has its own; somebody is here only when neither says otherwise.
@Suite("Who is at the computer (logind and the GNOME extension)", .timeLimit(.minutes(1)))
struct LinuxPresenceTests {
    /// A presence that says what the test says, and hears what the test sends.
    @MainActor private final class Told {
        var facts: LinuxPresence.Facts? = .init(locked: false, onScreen: true)
        var deliver: (@MainActor @Sendable (LinuxPresence.Signal) -> Void)!
        var changes: [Bool] = []
        /// How long each wait to ask again was asked to be.
        var waits: [Duration] = []
        private var waiting: [CheckedContinuation<Void, Never>] = []
        /// How many questions were answered, and the ones whose answer is still on its way.
        private(set) var answered = 0
        private(set) var held: [CheckedContinuation<Void, Never>] = []
        private var holdsNext = false
        private(set) var presence: LinuxPresence!

        init() {
            presence = LinuxPresence(probe: { await self.answer() }, observe: { hear in
                self.deliver = hear
                return {}
            }, limit: .seconds(30), sleep: { duration in await self.wait(duration) })
            presence.start { self.changes.append($0) }
        }

        private func wait(_ duration: Duration) async {
            waits.append(duration)
            await withCheckedContinuation { waiting.append($0) }
        }

        /// The next question is answered with what the system says as it is asked, and only when ``answerOldest()`` lets it arrive.
        func holdNext() { holdsNext = true }
        func answerOldest() { held.removeFirst().resume() }

        private func answer() async -> LinuxPresence.Facts? {
            let facts = facts
            if holdsNext {
                holdsNext = false
                await withCheckedContinuation { held.append($0) }
            }
            answered += 1
            return facts
        }

        /// Lets the next wait end, once there is one: what asks has read by then.
        func step() async {
            await until { !self.waiting.isEmpty }
            waiting.removeFirst().resume()
        }
    }

    // MARK: - The rule

    @Test("Locked is absent, unlocked is present, another session is absent")
    @MainActor func lockedUnlockedOther() async {
        let bench = Told()
        #expect(await bench.presence.confirmPresent())
        bench.facts = .init(locked: true, onScreen: true)
        #expect(await !bench.presence.confirmPresent())
        #expect(bench.presence.absences == [.locked])
        // Asking again lets go of what is over: a signal that never came does not keep the person out.
        bench.facts = .init(locked: false, onScreen: false)
        #expect(await !bench.presence.confirmPresent())
        #expect(bench.presence.absences == [.otherUser])
        bench.facts = .init(locked: false, onScreen: true)
        #expect(await bench.presence.confirmPresent())
    }

    @Test("No answer changes nothing while nothing happened")
    @MainActor func noAnswer() async {
        let bench = Told()
        bench.facts = nil
        #expect(await bench.presence.confirmPresent())
        bench.deliver(.screenLocked)
        #expect(await !bench.presence.confirmPresent())
    }

    @Test("A late answer changes nothing")
    @MainActor func lateAnswer() async {
        let presence = LinuxPresence(probe: {
            try? await Task.sleep(for: .seconds(20))
            return .init(locked: true, onScreen: true)
        }, observe: { _ in {} }, limit: .milliseconds(100))
        presence.start { _ in }
        #expect(await presence.confirmPresent())
    }

    @Test("Waking with no answer stays away, asks again ever less often, and comes back with the answer")
    @MainActor func wakeWithNoAnswer() async {
        let bench = Told()
        bench.facts = nil
        bench.deliver(.willSleep)
        bench.deliver(.didWake)
        #expect(!bench.presence.isPresent)
        for _ in 0..<8 { await bench.step() }
        await until { bench.waits.count == 9 }
        #expect(!bench.presence.isPresent)
        #expect(bench.waits.prefix(9) == [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(32),
                                          .seconds(60), .seconds(60), .seconds(60)])
        bench.facts = .init(locked: false, onScreen: true)
        await bench.step()
        await until { bench.presence.isPresent }
        #expect(bench.changes == [false, true])
    }

    @Test("Back from another user with no answer is away until there is one")
    @MainActor func switchedBackWithNoAnswer() async {
        let bench = Told()
        bench.facts = nil
        bench.deliver(.sessionResigned)
        bench.deliver(.sessionActivated)
        await bench.step()
        await until { bench.waits.count == 2 }
        #expect(bench.presence.absences == [.otherUser])
        bench.facts = .init(locked: false, onScreen: true)
        await bench.step()
        await until { bench.presence.isPresent }
    }

    @Test("A wake back to a locked screen stays locked, and the password lets in")
    @MainActor func wakeLocked() async {
        let bench = Told()
        bench.facts = .init(locked: true, onScreen: true)
        bench.deliver(.willSleep)
        bench.deliver(.didWake)
        await bench.step()
        await until { bench.presence.absences == [.locked] }
        bench.facts = .init(locked: false, onScreen: true)
        bench.deliver(.screenUnlocked)
        #expect(bench.presence.isPresent)
        #expect(bench.changes == [false, true])
    }

    @Test("A signal that comes first ends the wait for an answer")
    @MainActor func signalEndsTheDoubt() async {
        let bench = Told()
        bench.facts = nil
        bench.deliver(.willSleep)
        bench.deliver(.didWake)
        bench.deliver(.screenUnlocked)
        #expect(bench.presence.isPresent)
    }

    @Test("Asleep is not ended by an answer that comes before the wake")
    @MainActor func asleepUntilAwake() async {
        let bench = Told()
        bench.deliver(.willSleep)
        #expect(await !bench.presence.confirmPresent())
        #expect(bench.presence.absences == [.asleep])
    }

    @Test("With logind silent, the extension's word ends the wait; a lock logind knows stays")
    @MainActor func extensionSaysHere() async {
        let bench = Told()
        bench.facts = nil
        bench.deliver(.willSleep)
        bench.deliver(.didWake)
        bench.presence.extensionSaysHere()
        await until { bench.presence.isPresent }

        bench.facts = .init(locked: true, onScreen: true)
        bench.deliver(.screenLocked)
        bench.presence.extensionSaysHere()
        for _ in 0..<100 { await Task.yield() }
        #expect(bench.presence.absences == [.locked])
    }

    @Test("An older answer that says locked keeps the refusal and is asked again at once, and until answered", arguments: [true, false])
    @MainActor func olderLockedAnswer(isAnsweredAtOnce: Bool) async {
        let bench = Told()
        await until { bench.answered == 1 }
        bench.facts = .init(locked: true, onScreen: true)
        bench.deliver(.screenLocked)
        // Asked while locked, and answered only after the unlock and the word of the extension.
        bench.holdNext()
        let asked = Task { await bench.presence.confirmPresent() }
        await until { !bench.held.isEmpty }
        bench.facts = isAnsweredAtOnce ? .init(locked: false, onScreen: true) : nil
        bench.deliver(.screenUnlocked)
        bench.presence.extensionSaysHere()
        bench.answerOldest()
        #expect(await !asked.value)
        if !isAnsweredAtOnce {
            await until { !bench.waits.isEmpty }
            #expect(bench.presence.absences == [.locked])
            bench.facts = .init(locked: false, onScreen: true)
            await bench.step()
        }
        await until { bench.presence.isPresent }
        #expect(bench.changes == [false, true, false, true])
    }

    @Test("A lock right after an unlock stays, whatever an older answer said", arguments: [true, false])
    @MainActor func lockRightAfterUnlock(olderSaidLocked: Bool) async {
        let bench = Told()
        await until { bench.answered == 1 }
        bench.facts = .init(locked: olderSaidLocked, onScreen: true)
        bench.holdNext()
        let asked = Task { await bench.presence.confirmPresent() }
        await until { !bench.held.isEmpty }
        bench.deliver(.screenUnlocked)
        bench.facts = .init(locked: true, onScreen: true)
        bench.deliver(.screenLocked)
        bench.answerOldest()
        #expect(await !asked.value)
        for _ in 0..<100 { await Task.yield() }
        #expect(bench.presence.absences == [.locked])
    }

    @Test("A lock that lands while it is asked again stays")
    @MainActor func lockWhileAskedAgain() async {
        let bench = Told()
        await until { bench.answered == 1 }
        bench.facts = .init(locked: true, onScreen: true)
        bench.holdNext()
        let asked = Task { await bench.presence.confirmPresent() }
        await until { !bench.held.isEmpty }
        bench.facts = .init(locked: false, onScreen: true)
        bench.deliver(.screenUnlocked)
        bench.holdNext()
        bench.answerOldest()
        _ = await asked.value
        // Asked again, and answered "unlocked" only after a new lock.
        await until { !bench.held.isEmpty }
        bench.facts = .init(locked: true, onScreen: true)
        bench.deliver(.screenLocked)
        bench.answerOldest()
        await until { bench.answered == 3 }
        for _ in 0..<100 { await Task.yield() }
        #expect(bench.presence.absences == [.locked])
    }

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

    // MARK: - Against a `logind` on the other end of a D-Bus way

    @Test("The session is the one logind shows the user, by the path logind gives it")
    func sessionShown() async {
        let logind = FakeLogind()
        #expect(await LinuxPresence.Logind(bus: logind.way, environment: [:]).sessionPath() == FakeLogind.session)
    }

    @Test("With none shown, the session of the variable is asked for, escape and all")
    func sessionOfTheVariable() async {
        let logind = FakeLogind(.init(isShown: false))
        let way = LinuxPresence.Logind(bus: logind.way, environment: ["XDG_SESSION_ID": "2518"])
        #expect(await way.sessionPath() == FakeLogind.session)
        #expect(await LinuxPresence.Logind(bus: logind.way, environment: [:]).sessionPath() == nil)
    }

    /// Started and already answered once: an answer of the start still on its way as the test locks would arrive as news of after.
    @MainActor private func heard(_ logind: FakeLogind) async -> (presence: LinuxPresence, changes: OSAllocatedUnfairLock<[Bool]>) {
        let way = LinuxPresence.Logind(bus: logind.way, environment: [:])
        let answered = OSAllocatedUnfairLock(initialState: false)
        let presence = LinuxPresence(probe: {
            let facts = await way.facts()
            answered.withLock { $0 = true }
            return facts
        }, observe: { way.observe($0) }, limit: .seconds(10), sleep: { _ in try await Task.sleep(for: .milliseconds(5)) })
        let changes = OSAllocatedUnfairLock(initialState: [Bool]())
        presence.start { present in changes.withLock { $0.append(present) } }
        await until { answered.withLock { $0 } }
        return (presence, changes)
    }

    @Test("Lock and Unlock of the person's session are heard, and another's are not")
    @MainActor func lockSignals() async {
        let logind = FakeLogind()
        let (presence, changes) = await heard(logind)
        #expect(await presence.confirmPresent())
        logind.change { $0.locked = true }
        logind.tell("Lock")
        await until { presence.absences == [.locked] }
        logind.change { $0.locked = false }
        logind.tell("Unlock")
        await until { presence.isPresent }
        logind.tell("Lock", from: FakeLogind.someoneElses)
        logind.sleeps(true)
        await until { !presence.absences.isEmpty }
        #expect(presence.absences == [.asleep])
        #expect(changes.withLock { $0 } == [false, true, false])
    }

    @Test("The screen GNOME locks and unlocks with the password is heard by LockedHint")
    @MainActor func lockedHint() async {
        let logind = FakeLogind()
        let (presence, _) = await heard(logind)
        #expect(await presence.confirmPresent())
        logind.set(locked: true)
        await until { presence.absences == [.locked] }
        // Typing the password sends no Unlock: only the property changes.
        logind.set(locked: false)
        await until { presence.isPresent }
    }

    @Test("Another user on the screen is heard, and so is the way back")
    @MainActor func otherUser() async {
        let logind = FakeLogind()
        let (presence, _) = await heard(logind)
        #expect(await presence.confirmPresent())
        logind.set(active: false)
        await until { presence.absences == [.otherUser] }
        logind.set(active: true)
        await until { presence.isPresent }
    }

    @Test("Sleep is heard, and the wake lets in once the screen is read")
    @MainActor func sleepAndWake() async {
        let logind = FakeLogind()
        let (presence, _) = await heard(logind)
        #expect(await presence.confirmPresent())
        logind.sleeps(true)
        await until { presence.absences == [.asleep] }
        logind.change { $0.answers = false }
        logind.sleeps(false)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!presence.isPresent)
        logind.change { $0.answers = true }
        await until { presence.isPresent }
    }

    @Test("An app born before its session is ready finds it and hears it")
    @MainActor func bornBeforeTheSession() async {
        let logind = FakeLogind(.init(locked: true, isShown: false))
        let (presence, _) = await heard(logind)
        #expect(await presence.confirmPresent())
        logind.shows()
        await until { presence.absences == [.locked] }
        logind.set(locked: false)
        await until { presence.isPresent }
    }

    // MARK: - The voice, which listens to both

    @MainActor private func assembly(_ bench: Bench,
                                     _ facts: OSAllocatedUnfairLock<LinuxPresence.Facts?> = .init(initialState: nil)) -> WindowsSessionAssembly {
        let assembly = WindowsSessionAssembly(overlay: FakeOverlay(), secrets: bench.secrets, transport: MockHTTPTransport(),
                                              configurationStore: bench.store)
        assembly.presence = LinuxPresence(probe: { facts.withLock { $0 } }, observe: { _ in {} })
        return assembly
    }

    private func dependencies() -> SessionCoordinator.Dependencies {
        SessionCoordinator.Dependencies(
            router: IgnoredRouter(), gate: IgnoredGate(), executor: IgnoredExecutor(), observer: IgnoredObserver(),
            voice: IgnoredVoice(), overlay: FakeOverlay(), journal: ActionJournal(), eventBus: EventBus(),
            userActivity: AsyncStream { _ in }, diagnostics: { _ in }, recentRequest: RecentRequest())
    }

    @Test("A lock the system knows refuses, one that is over does not, and the voice's own rule stays underneath")
    @MainActor func confirmsWithBoth() async throws {
        let bench = try Bench()
        defer { bench.end() }
        let facts = OSAllocatedUnfairLock<LinuxPresence.Facts?>(initialState: .init(locked: false, onScreen: true))
        let assembly = assembly(bench, facts)
        var dependencies = dependencies()
        dependencies.confirmPresent = { assembly.voiceSession.isPresent() }
        assembly.connectPresence(to: &dependencies)
        let confirm = try #require(dependencies.confirmPresent)
        #expect(await confirm())
        facts.withLock { $0?.locked = true }
        #expect(await !confirm())
        #expect(assembly.voiceSession.isAway)
        facts.withLock { $0?.locked = false }
        #expect(await confirm())
        // Asked before a lock: not done after it, whoever is there by then.
        let before = assembly.voiceSession.locks
        _ = assembly.voiceSession.leave()
        assembly.voiceSession.comeBack()
        #expect(await LinuxVoiceSession.$asked.withValue(before) { await !confirm() })
        assembly.presence.stop()
    }

    @Test("The system and the extension each take back only their own word")
    @MainActor func bothWords() async throws {
        let bench = try Bench()
        defer { bench.end() }
        let assembly = assembly(bench)
        let voice = assembly.voiceSession

        assembly.presenceChanged(false)
        #expect(voice.isAway)
        assembly.heard(.personReturned)
        #expect(voice.isAway, "the extension being on does not end an absence logind knows")
        assembly.presenceChanged(true)
        #expect(!voice.isAway)
        assembly.presenceChanged(false)
        await assembly.stop()
        #expect(!voice.isAway, "nothing hears the system any more to take its word back")

        assembly.heard(.personLeft)
        assembly.presenceChanged(false)
        assembly.presenceChanged(true)
        #expect(voice.isAway, "waking up does not unlock the screen")
        assembly.heard(.personReturned)
        #expect(!voice.isAway)
    }

    @Test("A screen that only goes dark refuses nothing and counts as no lock")
    @MainActor func darkScreen() async throws {
        let bench = try Bench()
        defer { bench.end() }
        let assembly = assembly(bench)
        let voice = assembly.voiceSession, locks = assembly.voiceSession.locks
        assembly.heard(.screenDarkened)
        #expect(voice.isDark)
        #expect(!voice.isAway)
        #expect(voice.locks == locks)
        assembly.heard(.personReturned)
        #expect(!voice.isDark)
    }

    @Test("The extension saying the screen only went dark is not told as a lock")
    func darkFromTheExtension() async {
        let shell = FakeShell()
        let host = LinuxUIHost(languages: ["pt-BR"], shell: GnomeShell(bus: shell.way))
        defer { host.stop() }
        let (actions, told) = AsyncStream<WindowsUIAction>.makeStream()
        host.onAction = { told.yield($0) }
        var next = actions.makeAsyncIterator()
        shell.tell("presence", #"{"here":false,"why":"dark"}"#)
        #expect(await next.next() == .screenDarkened)
        shell.tell("presence", #"{"here":false,"why":"locked"}"#)
        #expect(await next.next() == .personLeft)
        shell.tell("presence", #"{"here":true}"#)
        #expect(await next.next() == .personReturned)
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

    // MARK: - The settings

    @Test("The settings file and the app's own folder are closed; the folder they are in is left as it is")
    func settingsClosedOnOpening() throws {
        let shared = FileManager.default.temporaryDirectory.appendingPathComponent("versailles-test-\(UUID().uuidString)")
        let file = shared.appendingPathComponent("App.plist"), own = shared.appendingPathComponent("versailles")
        let name = "versailles-test-\(shared.lastPathComponent)"
        let settings = try #require(UserDefaults(suiteName: name))
        defer {
            settings.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: shared)
        }
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try Data("<plist version=\"1.0\"><dict/></plist>".utf8).write(to: file, options: [])
        for (url, permissions) in [(shared, 0o755), (own, 0o755), (file, 0o644)] {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        }

        SavedSettings.check(file, settings, ownFolder: own)

        #expect(permissions(of: file) == 0o600)
        #expect(permissions(of: own) == 0o700)
        #expect(permissions(of: shared) == 0o755)
    }

    @Test("What GLib opens gets the session's variables only")
    func launchContext() {
        let context = ChildEnvironment.launchContext()
        defer { g_object_unref(UnsafeMutableRawPointer(context)) }
        let list = g_app_launch_context_get_environment(context)!
        defer { g_strfreev(list) }
        var names: [String] = [], index = 0
        while let entry = list[index] {
            names.append(String(String(cString: entry).prefix { $0 != "=" }))
            index += 1
        }
        #expect(names.contains("PATH"))
        #expect(names.filter { !ChildEnvironment.passes($0) } == [])
    }

    private func permissions(of url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue) ?? -1
    }
}

/// Lets what is under way run until `condition`; a test that never gets there ends by its time limit, and says where.
@MainActor private func until(_ condition: () -> Bool, _ location: SourceLocation = #_sourceLocation) async {
    for _ in 0..<2_000 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("never happened", sourceLocation: location)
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
