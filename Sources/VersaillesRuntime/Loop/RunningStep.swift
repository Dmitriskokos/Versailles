import VersaillesCore

/// Tracks the single step currently inside the executor so a new turn waits for it to
/// unwind before starting another step, without delaying stop or allocating on the idle path.
struct RunningStep {
    private var activeID: UInt64?
    private var nextID: UInt64 = 0
    private var waiters: [UInt64: CheckedContinuation<Bool, Never>] = [:]

    var isRunning: Bool { activeID != nil }

    /// Steps that only ask the system to open something or wait hold neither mouse nor keyboard;
    /// cancelling them must not hold back the next request (e.g. a slow app launch or folder prompt).
    static func holdsInput(_ action: Action) -> Bool {
        switch action {
        case .openApplication, .openURL, .wait: false
        default: true
        }
    }

    mutating func begin() -> UInt64 {
        nextID &+= 1
        activeID = nextID
        return nextID
    }

    mutating func end(_ id: UInt64) {
        guard activeID == id else { return }
        activeID = nil
        guard !waiters.isEmpty else { return }
        let pending = waiters
        waiters.removeAll()
        for continuation in pending.values {
            continuation.resume(returning: true)
        }
    }

    mutating func nextWaitID() -> UInt64 {
        nextID &+= 1
        return nextID
    }

    mutating func addWaiter(id: UInt64, continuation: CheckedContinuation<Bool, Never>) {
        if activeID == nil {
            continuation.resume(returning: true)
        } else {
            waiters[id] = continuation
        }
    }

    mutating func finishWaiter(id: UInt64, cleared: Bool) {
        waiters.removeValue(forKey: id)?.resume(returning: cleared)
    }
}
