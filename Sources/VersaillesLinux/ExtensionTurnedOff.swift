import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// The person turned the extension off. The pill and the answers went with it, so only the system can still say that the request under
/// way was not done (`SystemNotice`).
final class ExtensionTurnedOff: Sendable {
    private struct State {
        var isOff = false
        /// The request that began last and did not end yet.
        var underWay: Transcript?
        var told: Set<UUID> = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let telling = Telling()

    /// One notice at a time: whoever comes while one is being sent waits here, suspended, until it is out.
    private actor Telling {
        func once(_ request: UUID, _ state: OSAllocatedUnfairLock<State>, _ say: @Sendable () -> Void) {
            guard state.withLock({ $0.isOff && !$0.told.contains(request) }) else { return }
            say()
            state.withLock { _ = $0.told.insert(request) }
        }
    }
    private let subscriptions = OSAllocatedUnfairLock(initialState: (shell: SessionBus.Subscription?.none, requests: Task<Void, Never>?.none))

    var isOff: Bool { state.withLock { $0.isOff } }

    /// `ended`: each request that is over, heard from the events of the session, which is how one said by voice is known to end.
    func watch(_ shell: GnomeShell, _ events: AsyncStream<AgentEvent>, ended: @escaping @Sendable (Transcript) async -> Void) {
        // Told before the shell refuses anything, on the same way: it is known by the time a request fails for it.
        let subscription = shell.events { [state] message in
            guard case let .presence(absence) = message.event else { return }
            state.withLock { $0.isOff = absence == .off }
        }
        let requests = Task { [state] in
            for await event in events {
                switch event {
                case let .transcript(transcript) where transcript.isFinal:
                    state.withLock { $0.underWay = transcript }
                case .stateChanged(.idle), .stateChanged(.error), .stateChanged(.interrupted):
                    let over = state.withLock { state in
                        defer { state.underWay = nil }
                        return state.underWay
                    }
                    if let over { await ended(over) }
                default: break
                }
            }
        }
        subscriptions.withLock { $0 = (subscription, requests) }
    }

    /// Some request was not done for it, and the system has been asked to say so.
    var hasTold: Bool { state.withLock { !$0.told.isEmpty } }

    /// Says of `request` once. Returns only after it was said, by this caller or by the one that came first.
    func tell(_ request: UUID, _ say: @Sendable () -> Void) async { await telling.once(request, state, say) }

    static func notice(wasToWrite: Bool, languages: [String] = Locale.preferredLanguages) -> (title: String, body: String) {
        (appText("A extensão do Versailles foi desligada", "The Versailles extension was turned off", preferredLanguages: languages),
         wasToWrite ? appText("O texto não foi escrito. Ligue a extensão e peça de novo.",
                              "The text was not written. Turn the extension on and ask again.", preferredLanguages: languages)
             : appText("O pedido não terminou. Ligue a extensão e peça de novo.",
                       "The request was not finished. Turn the extension on and ask again.", preferredLanguages: languages))
    }
}

extension WindowsSessionAssembly {
    /// The extension was turned off before a request was done, and the system has said so.
    public var wasLeftUndone: Bool { extensionTurnedOff.hasTold }

    func watchTheExtension() async {
        extensionTurnedOff.watch(GnomeShell(bus: test.shell ?? ShellChannel.bus), await eventBus.subscribe()) { [weak self] request in
            await self?.tellWhatWasLeftUndone(of: request)
        }
    }

    /// Says by the system that `request` was not done, when the extension was turned off before it was.
    func tellWhatWasLeftUndone(of request: Transcript) async {
        guard extensionTurnedOff.isOff else { return }
        let steps = await journal.entries().filter { $0.recordedAt >= request.updatedAt }
        guard steps.isEmpty || steps.contains(where: { $0.outcome != .success }) else { return }
        let typed = steps.filter { $0.redactedLine?.hasPrefix("type (") == true }
        let asked = stateLock.withLock { fastPath }?.evaluate(transcript: request, sessionOpen: true, snapshot: nil, lastActionLine: nil)
        let asksToType = asked?.actions.contains { if case .typeText = $0 { true } else { false } } == true
        let wasToWrite = (asksToType || !typed.isEmpty) && !typed.contains { $0.outcome == .success }
        let notice = ExtensionTurnedOff.notice(wasToWrite: wasToWrite), say = test.tellSystem ?? { SystemNotice.show($0) }
        await extensionTurnedOff.tell(request.id) { say(notice) }
    }
}
