import CLinux
import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// Whether the person is at this computer: unlocked, awake, and theirs the session on the screen.
///
/// The names are the ones of `SessionPresence` (Mac and Windows). The owners of presence on Linux stay the GNOME
/// extension and `LinuxVoiceSession`: the extension says lock and off over its own way (`ShellMessage`), and the
/// voice session keeps what was asked before a lock from being done after it. `logind` only *adds* reasons to be
/// absent — asleep, another user's session — always with a way back; when it does not answer, what the extension
/// says stands, and nothing is taken for absent for lack of an answer. Observes only between `start()` and `stop()`.
///
/// What `logind` adds comes from the system bus (`org.freedesktop.login1`): the `LockedHint` and `Active`
/// properties of the person's session through `org.freedesktop.DBus.Properties`, its `Lock`/`Unlock` signals and
/// `PrepareForSleep`. The screen saver (`org.gnome.ScreenSaver`, on the session bus) is only a fallback where
/// `logind` has no session of ours to ask.
@MainActor
final class LinuxPresence {
    enum Absence: String, Hashable, Sendable, CaseIterable {
        case locked, asleep, displayOff, otherUser
    }

    /// System reports translated into the same signals the Mac and Windows use. `displayOff`/`displayOn` are kept
    /// for parity of names but nothing on Linux sends them: a dark screen alone does not interrupt.
    enum Signal: Hashable, Sendable {
        case screenLocked, screenUnlocked
        case willSleep, didWake
        case displayOff, displayOn
        case sessionResigned, sessionActivated
    }

    /// What the system says right now. Nil where a source could not answer: unknown is absent, never present.
    struct Facts: Hashable, Sendable {
        var locked: Bool?
        var onScreen: Bool?
        var asleep: Bool?

        init(locked: Bool?, onScreen: Bool?, asleep: Bool? = false) {
            self.locked = locked
            self.onScreen = onScreen
            self.asleep = asleep
        }
    }

    /// Reads the system's facts now, with no waiting of its own: the caller sets the limit. Nil: no answer came.
    typealias Probe = @Sendable () async -> Facts?

    private let probe: Probe
    private let observe: @MainActor (@escaping @MainActor @Sendable (Signal) -> Void) -> (@MainActor () -> Void)
    private let sleep: @Sendable (Duration) async throws -> Void
    /// After waking up, the lock may be announced a moment later than the wake: the state is read again after this.
    private let settle: Duration
    /// How long `confirmPresent()` waits for the system to answer before calling it absent.
    private let limit: Duration

    private var stopObserving: (@MainActor () -> Void)?
    private var changed: ((Bool) -> Void)?
    private var returning: [Absence: Task<Void, Never>] = [:]
    private(set) var absences: Set<Absence> = []

    nonisolated init(probe: @escaping Probe,
         observe: @escaping @MainActor (@escaping @MainActor @Sendable (Signal) -> Void) -> (@MainActor () -> Void),
         settle: Duration = .seconds(1), limit: Duration = .milliseconds(250),
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.probe = probe
        self.observe = observe
        self.settle = settle
        self.limit = limit
        self.sleep = sleep
    }

    var isObserving: Bool { stopObserving != nil }
    var isPresent: Bool { isObserving && absences.isEmpty }

    /// Starts observing, from what the system says now. `changed` runs when `isPresent` changes.
    func start(changed: @escaping (Bool) -> Void) {
        guard stopObserving == nil else { return }
        self.changed = changed
        stopObserving = observe { [weak self] signal in self?.received(signal) }
        Task { [weak self] in await self?.refresh() }
    }

    func stop() {
        stopObserving?()
        stopObserving = nil
        changed = nil
        for task in returning.values { task.cancel() }
    }

    /// Asks the system again, right before acting on what was heard: a lock whose signal has not come yet still
    /// counts; an answer that does not come adds nothing (the extension's word stands).
    func confirmPresent() async -> Bool {
        guard isObserving else { return false }
        await refresh()
        return isPresent
    }

    /// What the system says now, added to what was already known. No answer (or a late one) adds nothing: the
    /// extension's word stands, and nobody is absent for lack of an answer.
    private func refresh() async {
        guard let facts = await factsWithin(limit) else { return }
        update { $0.formUnion(Self.absences(in: facts)) }
    }

    /// The probe's answer, or nil when it takes longer than the limit: cancelled then, and nobody waits any more.
    /// The probe is @Sendable, so it may run off the actor; only its answer comes back.
    private func factsWithin(_ limit: Duration) async -> Facts? {
        let probe = self.probe
        let (answers, answer) = AsyncStream<Facts?>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let working = Task { answer.yield(await probe()) }
        let waiting = Task {
            try? await Task.sleep(for: limit)
            answer.finish()
        }
        defer { working.cancel(); waiting.cancel() }
        for await value in answers { return value }
        return nil
    }

    private static func absences(in facts: Facts) -> Set<Absence> {
        var found: Set<Absence> = []
        if facts.locked == true { found.insert(.locked) }
        if facts.onScreen == false { found.insert(.otherUser) }
        if facts.asleep == true { found.insert(.asleep) }
        return found
    }

    func received(_ signal: Signal) {
        switch signal {
        case .screenLocked: left(.locked)
        case .screenUnlocked:
            // The person typed the password: nothing to wait for.
            update { $0.remove(.locked) }
        case .willSleep: left(.asleep)
        case .didWake: back(.asleep)
        case .displayOff, .displayOn:
            // On Linux a dark screen on its own does not interrupt: the signal changes nothing.
            break
        case .sessionResigned: left(.otherUser)
        case .sessionActivated: back(.otherUser)
        }
    }

    private func left(_ absence: Absence) {
        returning.removeValue(forKey: absence)?.cancel()
        update { $0.insert(absence) }
    }

    /// Awake, or back in front: only after a moment, and only if the screen did not come back locked.
    private func back(_ absence: Absence) {
        guard absences.contains(absence) else { return }
        returning[absence]?.cancel()
        returning[absence] = Task { [weak self, sleep, settle, probe] in
            do { try await sleep(settle) } catch { return }
            guard let self, !Task.isCancelled else { return }
            returning[absence] = nil
            // A wake that comes back locked stays locked; with no answer the extension's word stands.
            let facts = await probe()
            update { absences in
                if facts?.locked == true { absences.insert(.locked) }
                absences.remove(absence)
            }
        }
    }

    private func update(_ change: (inout Set<Absence>) -> Void) {
        let before = absences
        change(&absences)
        guard absences != before else { return }
        WindowsTrace.log("session present=\(absences.isEmpty) "
            + "away=[\(absences.map(\.rawValue).sorted().joined(separator: ","))]")
        if before.isEmpty != absences.isEmpty, isObserving { changed?(absences.isEmpty) }
    }
}

// MARK: - Where the facts come from (`logind`, then the screen saver)

extension LinuxPresence {
    /// The way in of this computer, built once: the system bus, and the session of the person that owns it.
    /// Nonisolated: it is only ever touched from the main actor (`start`, `confirmPresent`), like the Mac's.
    nonisolated(unsafe) static let live: LinuxPresence = {
        let bus = SessionBus.system
        // The initializer only stores closures, which run later on the main actor: building it here, on whatever
        // thread first asks, touches nothing of the actor's, so no isolation is assumed.
        return LinuxPresence(probe: {
            if let facts = await LogindFacts(bus: bus).read() { return facts }
            return await ScreensaverSignals(bus: .session, deliver: { _ in }).read()
        }, observe: { deliver in LogindSignals(bus: bus, deliver: deliver).start() })
    }()

    /// What `logind` says of the session of whoever owns this process: locked or not, this session on the screen
    /// or another's. Nil when it cannot be asked or does not answer in time.
    struct LogindFacts: Sendable {
        let bus: SessionBus
        let session: @Sendable () async -> String?

        init(bus: SessionBus, session: (@Sendable () async -> String?)? = nil) {
            self.bus = bus
            self.session = session ?? { await LogindSession.path(of: bus) }
        }

        func read() async -> Facts? {
            guard let path = await session() else { return nil }
            func property(_ name: String) async -> Bool? {
                (try? await bus.call("org.freedesktop.login1", path, "org.freedesktop.DBus.Properties",
                                     "Get", [.text("org.freedesktop.login1.Session"), .text(name)], timeout: .milliseconds(200)))?[0]?.flag
            }
            guard let locked = await property("LockedHint"), let active = await property("Active") else { return nil }
            return Facts(locked: locked, onScreen: active)
        }
    }

    /// The graphical session object of the person, however it can be found: the session this process was started
    /// in (`XDG_SESSION_ID`) first, then the one `logind` knows this process by, then the seat's display session of
    /// this user. Nil: there is no `logind` session here to ask (the extension's word stands).
    enum LogindSession {
        static func path(of bus: SessionBus, environment: [String: String] = ProcessInfo.processInfo.environment) async -> String? {
            if let id = environment["XDG_SESSION_ID"], !id.isEmpty {
                return "/org/freedesktop/login1/session/" + id
            }
            if let path = (try? await bus.call("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager",
                                                "GetSessionByPID", [.unsigned(UInt32(getpid()))], timeout: .milliseconds(500)))?[0]?.text {
                return path
            }
            guard let user = (try? await bus.call("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager",
                                                   "GetUser", [.unsigned(UInt32(getuid()))], timeout: .milliseconds(500)))?[0]?.text,
                  let display = (try? await bus.call("org.freedesktop.login1", user, "org.freedesktop.DBus.Properties",
                                                     "Get", [.text("org.freedesktop.login1.User"), .text("Display")], timeout: .milliseconds(500)))?[0]?.text
            else { return nil }
            return display.isEmpty ? nil : display
        }
    }

    /// `logind`'s own word: the session locked or unlocked, the computer about to sleep or awake, another session
    /// on the screen. A screen going dark on its own says nothing here, by design.
    final class LogindSignals: @unchecked Sendable {
        private let bus: SessionBus
        private let deliver: @MainActor @Sendable (Signal) -> Void
        private var subscriptions: [SessionBus.Subscription] = []
        private var sessionPath: String?

        init(bus: SessionBus, deliver: @escaping @MainActor @Sendable (Signal) -> Void) {
            self.bus = bus
            self.deliver = deliver
        }

        func start() -> @MainActor () -> Void {
            Task { [weak self] in await self?.begin() }
            return { [weak self] in self?.end() }
        }

        private func begin() async {
            sessionPath = await LogindSession.path(of: bus)
            let here = sessionPath
            subscriptions.append(bus.listen(from: "org.freedesktop.login1", interface: "org.freedesktop.login1.Session", member: "Lock") { [weak self] signal in
                guard let self, here != nil, signal.path == here else { return }
                Task { @MainActor in self.deliver(.screenLocked) }
            })
            subscriptions.append(bus.listen(from: "org.freedesktop.login1", interface: "org.freedesktop.login1.Session", member: "Unlock") { [weak self] signal in
                guard let self, here != nil, signal.path == here else { return }
                Task { @MainActor in self.deliver(.screenUnlocked) }
            })
            subscriptions.append(bus.listen(from: "org.freedesktop.login1", interface: "org.freedesktop.login1.Manager", member: "PrepareForSleep") { [weak self] signal in
                guard let self else { return }
                let going = signal.values[0]?.flag ?? false
                Task { @MainActor in self.deliver(going ? .willSleep : .didWake) }
            })
            // Without a `logind` session of our own there is nothing to hear on the system bus: the screen saver's
            // word stands in, on the session bus where it lives.
            if sessionPath == nil { ScreensaverSignals(bus: .session, deliver: deliver).start() }
        }

        private func end() {
            subscriptions = []
        }
    }

    /// The screen saver's word, for a computer with no `logind`. `ActiveChanged` is the only signal it has.
    final class ScreensaverSignals: @unchecked Sendable {
        private let bus: SessionBus
        private let deliver: @MainActor @Sendable (Signal) -> Void

        init(bus: SessionBus, deliver: @escaping @MainActor @Sendable (Signal) -> Void) {
            self.bus = bus
            self.deliver = deliver
        }

        /// The saver's own reading: is the screen locked (asked, not waited for).
        func read() async -> Facts? {
            guard let answer = try? await bus.call("org.gnome.ScreenSaver", "/org/gnome/ScreenSaver",
                                                   "org.gnome.ScreenSaver", "GetActive", [], timeout: .milliseconds(200)),
                  let active = answer[0]?.flag else { return nil }
            return Facts(locked: active, onScreen: true)
        }

        func start() {
            _ = bus.listen(from: "org.gnome.ScreenSaver", interface: "org.gnome.ScreenSaver", member: "ActiveChanged") { [weak self] signal in
                guard let self, let active = signal.values[0]?.flag else { return }
                Task { @MainActor in self.deliver(active ? .screenLocked : .screenUnlocked) }
            }
        }
    }
}

extension WindowsSessionAssembly {
    /// `confirmPresent` is the voice session's rule *and* what `logind` adds: a request begun before a lock is
    /// not done after it (`LinuxVoiceSession.isPresent(since:)`), and an absence `logind` knows (sleep, another
    /// user's session) refuses too. It runs after `connectVoice`, so it must add, not replace: the voice rule
    /// stays underneath. Presence changing stops the microphone and the question, the same as the extension's word.
    func connectPresence(to dependencies: inout SessionCoordinator.Dependencies) {
        let voice = dependencies.confirmPresent
        let session = voiceSession
        dependencies.confirmPresent = { [weak self] in
            // The rule already installed (the voice session's, with its `asked` mark) is kept whole underneath.
            if let voice, !(await voice()) { return false }
            guard session.isPresent() else { return false }
            return await self?.confirmPresent() ?? false
        }
    }

    /// Whether what `logind` adds lets the app act: true unless it knows an absence. No answer adds nothing.
    @MainActor
    func confirmPresent() async -> Bool {
        if !presence.isObserving {
            presence.start { [weak self] present in self?.presenceChanged(present) }
        }
        return await presence.confirmPresent()
    }

    /// The way back matters as much as the way out: after a suspend without a lock, the voice hears again.
    func presenceChanged(_ present: Bool) {
        if present {
            Task { [weak self] in await self?.personReturned() }
        } else {
            personBecameAbsent()
        }
    }

    /// Nobody is at the computer any more: forget the conversation, close the microphone, and stop any active action.
    func personBecameAbsent() {
        recentRequest.conversation.personLeft()
        Task { [weak self] in await self?.personLeft() }
    }
}
