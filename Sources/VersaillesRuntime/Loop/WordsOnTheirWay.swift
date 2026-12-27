import Foundation
import VersaillesCore

/// The words somebody said that are written, and that the session has not read yet. One for the whole app: each microphone has its own
/// recognizer, and what is typed has none, so a "não" of one may still be on its way when the "sim" of another is about to count.
///
/// Whoever writes the words says so before handing them over, with nothing waited for in between; whoever reads them for the session says
/// it once a refusal in them is noted. A yes counts only with nothing left here (`SessionCoordinator.weigh`). Words that get lost stay
/// here, for the same reason: nobody knows what they said.
public final class WordsOnTheirWay: @unchecked Sendable {
    /// Of some words. It says nothing of what they are: two answers alike are alike whatever came with them.
    public struct Ticket: Hashable, Sendable {
        fileprivate var number: UInt64
        public static func == (_: Ticket, _: Ticket) -> Bool { true }
        public func hash(into _: inout Hasher) {}
    }

    private struct Words: Hashable {
        var id: UUID, text: String, isFinal: Bool
        init(_ said: Transcript) { (id, text, isFinal) = (said.id, said.text, said.isFinal) }
    }

    private let lock = NSLock()
    private var last: UInt64 = 0
    private var waiting: Set<UInt64> = []
    private var transcripts: [Words: UInt64] = [:]
    private var stops: [UInt64] = []
    private var readers: [(since: UInt64, continuation: CheckedContinuation<Void, Never>)] = []

    public init() {}

    // MARK: Whoever writes the words

    public func came() -> Ticket { lock.withLock { Ticket(number: next()) } }

    /// The same words told twice are on their way once.
    public func came(_ said: Transcript) {
        lock.withLock { if transcripts[Words(said)] == nil { transcripts[Words(said)] = next() } }
    }

    func aStopCame() { lock.withLock { stops.append(next()) } }

    // MARK: Whoever reads them

    /// When `said` was written, against `now`; nil once it was read.
    func number(of said: Transcript) -> UInt64? { lock.withLock { transcripts[Words(said)] } }

    public func isRead(_ ticket: Ticket?) {
        if let ticket { change { waiting.remove(ticket.number) } }
    }

    public func isRead(_ said: Transcript) {
        change { if let number = transcripts.removeValue(forKey: Words(said)) { waiting.remove(number) } }
    }

    func theStopIsRead() {
        change { if !stops.isEmpty { waiting.remove(stops.removeFirst()) } }
    }

    // MARK: Whoever is about to count a yes

    /// What comes from now on has a higher number.
    var now: UInt64 { lock.withLock { last } }

    func hasWords(since moment: UInt64) -> Bool { lock.withLock { holds(since: moment) } }

    /// Returns with none left of those that came since `moment`.
    func areRead(since moment: UInt64) async {
        await withCheckedContinuation { continuation in
            let isDone = lock.withLock {
                guard holds(since: moment) else { return true }
                readers.append((moment, continuation))
                return false
            }
            if isDone { continuation.resume() }
        }
    }

    /// Nobody waits any more, now or later, for those that came since `moment`. `isLate` is told before anybody goes on, if there was one.
    func giveUp(since moment: UInt64, _ isLate: Late) {
        change {
            guard holds(since: moment) else { return }
            isLate.set()
            waiting = waiting.filter { $0 <= moment }
        }
    }

    final class Late: @unchecked Sendable {
        private let lock = NSLock()
        private var late = false
        var isSet: Bool { lock.withLock { late } }
        fileprivate func set() { lock.withLock { late = true } }
    }

    /// Somebody waits for them (read by tests).
    var isWaitedFor: Bool { lock.withLock { !readers.isEmpty } }

    // With the lock held.

    private func next() -> UInt64 {
        last += 1
        waiting.insert(last)
        return last
    }

    private func holds(since moment: UInt64) -> Bool { waiting.contains { $0 > moment } }

    private func change(_ body: () -> Void) {
        let done = lock.withLock {
            body()
            let done = readers.filter { !holds(since: $0.since) }
            readers.removeAll { !holds(since: $0.since) }
            return done
        }
        for reader in done { reader.continuation.resume() }
    }
}
