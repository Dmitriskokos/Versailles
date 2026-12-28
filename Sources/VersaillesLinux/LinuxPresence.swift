import CLinux
import Foundation
import Synchronization
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// What `logind` says of the person at this computer: the screen not locked, the computer awake, and theirs the session on the screen.
///
/// The names are the ones of `SessionPresence` (Mac and Windows). The GNOME extension has its own word, over its own way
/// (`ShellMessage`), and somebody is here only when neither says otherwise (`LinuxVoiceSession`). Nothing runs while it waits: it hears
/// the signals of the system, and asks again, ever less often, only while a way back is unanswered or an older answer is in doubt.
@MainActor
final class LinuxPresence {
    enum Absence: String, Hashable, Sendable, CaseIterable {
        case locked, asleep, otherUser
    }

    /// What the system tells, in the words the Mac and Windows use.
    enum Signal: Hashable, Sendable {
        case screenLocked, screenUnlocked
        case willSleep, didWake
        case sessionResigned, sessionActivated
        /// Something changed, and how it is now did not come with the news: ask.
        case changed
    }

    /// What the system says right now.
    struct Facts: Hashable, Sendable {
        var locked: Bool
        var onScreen: Bool
    }

    /// Reads the system's facts now, with no waiting of its own: the caller sets the limit. Nil: no answer came.
    typealias Probe = @Sendable () async -> Facts?
    /// Registers who hears the signals, on the main actor; returns what ends it.
    typealias Observe = @MainActor (@escaping @MainActor @Sendable (Signal) -> Void) -> (@MainActor () -> Void)

    private let probe: Probe
    private let observe: Observe
    private let sleep: @Sendable (Duration) async throws -> Void
    /// After waking up, the lock may be announced a moment later than the wake: the state is read only after this.
    private let settle: Duration
    /// How long the system has to answer.
    private let limit: Duration

    private var stopObserving: (@MainActor () -> Void)?
    private var changed: ((Bool) -> Void)?
    private(set) var absences: Set<Absence> = []
    /// Awake, or back in front, and not yet told how the screen is: still away until somebody says.
    private var unanswered: Set<Absence> = []
    /// Counts what was told: an answer asked before the last news may be older than it.
    private var news = 0
    private var asking: Task<Void, Never>?

    nonisolated init(probe: @escaping Probe, observe: @escaping Observe,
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
        Task { [weak self] in await self?.read() }
    }

    func stop() {
        stopObserving?()
        stopObserving = nil
        changed = nil
        asking?.cancel()
        (absences, unanswered) = ([], [])
    }

    /// Asks the system again, right before acting on what was heard: a lock whose signal has not come yet still counts, and an
    /// absence that is over is let go. No answer changes nothing.
    func confirmPresent() async -> Bool {
        guard isObserving else { return false }
        await read()
        return isPresent
    }

    /// The GNOME extension is on again, which it only is with the screen unlocked. With `logind` silent, that is the word there is.
    func extensionSaysHere() {
        guard isObserving, !absences.isEmpty else { return }
        let before = news
        Task { [weak self] in
            guard let self, await !read(), before == news else { return }
            unanswered = []
            update { $0 = [] }
        }
    }

    /// What the system says now, in the place of what was known. False: no answer, or news came meanwhile.
    @discardableResult
    private func read() async -> Bool {
        let before = news
        guard let facts = await factsWithin(limit), isObserving else { return false }
        var found: Set<Absence> = []
        if facts.locked { found.insert(.locked) }
        if !facts.onScreen { found.insert(.otherUser) }
        // News that came meanwhile is newer than this answer, which then only adds. Asleep is not for it to say: only waking is.
        let isCurrent = before == news
        // An older answer that puts somebody away may be of before what was told since: the refusal stays, and it is asked again.
        let isInDoubt = !isCurrent && !found.isSubset(of: absences)
        let over: Set<Absence> = isCurrent ? unanswered.union([.locked, .otherUser]) : []
        if isCurrent { unanswered = [] }
        update {
            $0.subtract(over)
            $0.formUnion(found)
        }
        if isInDoubt {
            unanswered.formUnion(found)
            askUntilAnswered(after: .zero)
        }
        return isCurrent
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

    func received(_ signal: Signal) {
        news += 1
        switch signal {
        case .screenLocked: leave(.locked)
        case .screenUnlocked:
            // The password was typed: nothing is left to wait for.
            let over = unanswered.union([.locked])
            unanswered = []
            update { $0.subtract(over) }
        case .willSleep: leave(.asleep)
        case .didWake: comeBack(.asleep)
        case .sessionResigned: leave(.otherUser)
        case .sessionActivated: comeBack(.otherUser)
        case .changed: Task { [weak self] in await self?.read() }
        }
    }

    private func leave(_ absence: Absence) {
        unanswered.remove(absence)
        update { $0.insert(absence) }
    }

    /// Awake, or back in front: still away until the system says how the screen is. It is asked after a moment, and then ever less
    /// often until it answers; a signal that comes first is as good.
    private func comeBack(_ absence: Absence) {
        guard absences.contains(absence) else { return }
        unanswered.insert(absence)
        askUntilAnswered(after: settle)
    }

    /// Asks after `first`, and then ever less often while something is left unanswered.
    private func askUntilAnswered(after first: Duration) {
        asking?.cancel()
        asking = Task { [weak self, sleep] in
            var wait = first
            while !Task.isCancelled {
                if wait > .zero { do { try await sleep(wait) } catch { return } }
                guard let self, !unanswered.isEmpty else { return }
                await read()
                // What it read may have started the asking anew.
                if Task.isCancelled || unanswered.isEmpty { return }
                wait = min(max(wait * 2, .seconds(1)), .seconds(60))
            }
        }
    }

    private func update(_ change: (inout Set<Absence>) -> Void) {
        let before = absences
        change(&absences)
        guard absences != before else { return }
        WindowsTrace.log("session present=\(absences.isEmpty) "
            + "away=[\(absences.map(\.rawValue).sorted().joined(separator: ","))]")
        if before.isEmpty != absences.isEmpty { changed?(absences.isEmpty) }
    }
}

// MARK: - `logind`

extension LinuxPresence {
    /// The one of this computer.
    nonisolated static let live = LinuxPresence(logind: Logind(bus: .system))

    nonisolated convenience init(logind: Logind, settle: Duration = .seconds(1), limit: Duration = .milliseconds(250),
                                 sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.init(probe: { await logind.facts() }, observe: { logind.observe($0) }, settle: settle, limit: limit, sleep: sleep)
    }

    /// The way to `logind` on the system bus: which session is the person's, how it is, and what it tells by itself. Where there is
    /// no `logind` nothing is ever answered, and the extension's word is the only one.
    final class Logind: Sendable {
        private static let name = "org.freedesktop.login1", root = "/org/freedesktop/login1"
        private static let manager = name + ".Manager", session = name + ".Session", user = name + ".User"
        private static let properties = "org.freedesktop.DBus.Properties"

        private let bus: SessionBus
        private let environment: [String: String]
        /// The session found last, which tells its signals from the ones of other people, and what hears them.
        private let known = Mutex<String?>(nil)
        private let subscriptions = Mutex<[SessionBus.Subscription]>([])

        init(bus: SessionBus, environment: [String: String] = ProcessInfo.processInfo.environment) {
            (self.bus, self.environment) = (bus, environment)
        }

        private func ask(_ path: String, _ interface: String, _ method: String, _ arguments: [BusArgument]) async -> BusValue? {
            try? await bus.call(Self.name, path, interface, method, arguments, timeout: .milliseconds(200))
        }

        /// The object of the person's graphical session, with the name `logind` gives it, which its signals carry. First the one it
        /// shows for this user (`Display`, an id and a path): the app is started by the systemd of the user, which is in no session and
        /// has no `XDG_SESSION_ID`. Then the session the variable names, and the one of this process. Looked for each time: the app
        /// may start before the session is ready.
        func sessionPath() async -> String? {
            let found = await lookUp()
            if let found { known.withLock { $0 = found } }
            return found
        }

        private func lookUp() async -> String? {
            if let owner = await ask(Self.root, Self.manager, "GetUser", [.unsigned(getuid())])?[0]?.text,
               let shown = await ask(owner, Self.properties, "Get", [.text(Self.user), .text("Display")])?[0]?[1]?.text,
               // "/" is logind's "none yet".
               shown != "/" {
                return shown
            }
            // Asked for, not made up: an id that begins with a digit is escaped in the path.
            if let id = environment["XDG_SESSION_ID"], !id.isEmpty,
               let path = await ask(Self.root, Self.manager, "GetSession", [.text(id)])?[0]?.text {
                return path
            }
            return await ask(Self.root, Self.manager, "GetSessionByPID", [.unsigned(UInt32(getpid()))])?[0]?.text
        }

        func facts() async -> Facts? {
            guard let path = await sessionPath(),
                  let all = await ask(path, Self.properties, "GetAll", [.text(Self.session)])?[0],
                  let locked = all["LockedHint"]?.flag, let active = all["Active"]?.flag else { return nil }
            return Facts(locked: locked, onScreen: active)
        }

        /// Hears until what it returns is called. `deliver` gets the signals in the order they came.
        @MainActor
        func observe(_ deliver: @escaping @MainActor @Sendable (Signal) -> Void) -> (@MainActor () -> Void) {
            @Sendable func tell(_ signal: Signal) {
                DispatchQueue.main.async { MainActor.assumeIsolated { deliver(signal) } }
            }
            // Of a session not found yet, any news is a reason to ask.
            @Sendable func isOurs(_ signal: SessionBus.Signal) -> Bool? { known.withLock { $0.map { $0 == signal.path } } }
            let heard = [
                bus.listen(from: Self.name, interface: Self.manager, member: "PrepareForSleep") { signal in
                    guard let isGoing = signal.values[0]?.flag else { return }
                    tell(isGoing ? .willSleep : .didWake)
                },
                bus.listen(from: Self.name, interface: Self.session) { signal in
                    guard signal.member == "Lock" || signal.member == "Unlock" else { return }
                    switch isOurs(signal) {
                    case true?: tell(signal.member == "Lock" ? .screenLocked : .screenUnlocked)
                    case false?: break
                    case nil: tell(.changed)
                    }
                },
                bus.listen(from: Self.name, interface: Self.properties, member: "PropertiesChanged") { signal in
                    guard let interface = signal.values[0]?.text, let values = signal.values[1] else { return }
                    // Which session the user is shown may change under it.
                    if interface == Self.user { return tell(.changed) }
                    guard interface == Self.session else { return }
                    guard let ours = isOurs(signal) else { return tell(.changed) }
                    guard ours else { return }
                    let locked = values["LockedHint"]?.flag, active = values["Active"]?.flag
                    if let locked { tell(locked ? .screenLocked : .screenUnlocked) }
                    if let active { tell(active ? .sessionActivated : .sessionResigned) }
                    // Told only that it changed, not to what.
                    let unsaid = signal.values[2]?.list.compactMap(\.text) ?? []
                    if unsaid.contains("LockedHint") || unsaid.contains("Active") { tell(.changed) }
                },
            ]
            subscriptions.withLock { $0 = heard }
            return { [self] in subscriptions.withLock { $0 = [] } }
        }
    }
}

extension WindowsSessionAssembly {
    /// `confirmPresent` is the voice session's rule, asked after the system was: a request begun before a lock is not done after it
    /// (`LinuxVoiceSession.isPresent(since:)`), a lock whose signal has not come yet still counts, and an absence that is over does
    /// not refuse. It runs after `connectVoice`, so it keeps what is there.
    func connectPresence(to dependencies: inout SessionCoordinator.Dependencies) {
        let voice = dependencies.confirmPresent
        let session = voiceSession
        dependencies.confirmPresent = { [weak self] in
            await self?.askTheSystem()
            if let voice, !(await voice()) { return false }
            return session.isPresent()
        }
    }

    /// Begins to hear the system, once.
    @MainActor
    func watchPresence() {
        presence.start { [weak self] present in self?.presenceChanged(present) }
    }

    @MainActor
    private func askTheSystem() async {
        watchPresence()
        _ = await presence.confirmPresent()
    }
}
