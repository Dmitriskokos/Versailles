import Foundation
import Testing
@testable import VersaillesMac
import VersaillesCore

/// What happens when an application that was already running has no window in sight: the Dock click's reopen event first, the "New Window"
/// item only when no window comes, the one kept minimized back from the Dock, and one sentence when it has no window after all.
@Suite("The window of an application already running")
struct AppWindowReturningTests {
    private final class Record: @unchecked Sendable {
        private let lock = NSLock()
        private var calls: [String] = []
        var states: [AppWindowsState]
        var waits: [Bool]
        init(states: [AppWindowsState], waits: [Bool]) { (self.states, self.waits) = (states, waits) }
        func note(_ call: String) { lock.withLock { calls.append(call) } }
        var seen: [String] { lock.withLock { calls } }
        func nextState() -> AppWindowsState { lock.withLock { states.removeFirst() } }
        func nextWait() -> Bool { lock.withLock { waits.removeFirst() } }
    }

    private static func returning(_ record: Record) -> AppWindowReturning {
        AppWindowReturning(
            state: { _ in record.nextState() },
            reopen: { _ in record.note("reopen"); return true },
            unminimize: { _ in record.note("unminimize"); return true },
            waitForWindow: { _ in record.nextWait() },
            newWindow: { _ in record.note("newWindow"); return true }
        )
    }

    private static let app = AppRef(bundleID: "dev.example.terminal", name: "Terminal", pid: 42)

    @Test("A window in sight is left exactly as it is")
    func shownIsLeftAlone() async throws {
        let record = Record(states: [.shown], waits: [])
        try await Self.returning(record).ensureWindow(of: Self.app, named: "Terminal")
        #expect(record.seen.isEmpty)
    }

    @Test("A minimized window comes back without a reopen event neither a new window")
    func minimizedComesBack() async throws {
        let record = Record(states: [.minimized], waits: [true])
        try await Self.returning(record).ensureWindow(of: Self.app, named: "Terminal")
        #expect(record.seen == ["unminimize"])
    }

    @Test("A window that comes from the reopen event is not doubled by a new window")
    func reopenBringsIt() async throws {
        let record = Record(states: [.none], waits: [true])
        try await Self.returning(record).ensureWindow(of: Self.app, named: "Terminal")
        #expect(record.seen == ["reopen"])
    }

    @Test("Only when no window comes from the reopen event is the New Window item pressed")
    func newWindowAsReserve() async throws {
        let record = Record(states: [.none], waits: [false, true])
        try await Self.returning(record).ensureWindow(of: Self.app, named: "Terminal")
        #expect(record.seen == ["reopen", "newWindow"])
    }

    @Test("An application with no window at all is told in one sentence, on every system")
    func noWindowAtAll() async {
        let record = Record(states: [.none], waits: [false, false])
        await #expect(throws: VersaillesError.providerUnavailable(ApplicationOpenFailure.noWindowReason("Terminal"))) {
            try await Self.returning(record).ensureWindow(of: Self.app, named: "Terminal")
        }
        #expect(record.seen == ["reopen", "newWindow"])
        #expect(ApplicationOpenFailure.userMessage(appName: "Terminal", reason: ApplicationOpenFailure.noWindowReason("Terminal"), preferredLanguages: ["pt-BR"])
            == "O Terminal está aberto, mas não abriu uma janela.")
        #expect(ApplicationOpenFailure.userMessage(appName: "Terminal", reason: ApplicationOpenFailure.noWindowReason("Terminal"), preferredLanguages: ["en-US"])
            == "Terminal is open, but it didn't open a window.")
    }
}
