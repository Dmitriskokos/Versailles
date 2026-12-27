import Foundation
import VersaillesCore
import VersaillesPlatform

/// What is said with the shortcut held, from the press until somebody listens to it. Nearly always that is a moment later. While the
/// request before still ends it may be much later, and meanwhile the line of the ``MicrophoneTail`` is cut by whoever else listens.
///
/// Only in memory, at most ``seconds`` of it, and only for the request of that press: a question asked meanwhile is not answered by
/// what was said before it.
final class HeldSpeech: @unchecked Sendable {
    /// Longer than this it is given up, all of it: with its beginning cut off it would be another request.
    static let seconds = 120

    private struct State {
        var pieces: [MicrophoneTail.Heard] = []
        /// Just before the press. What still arrives from before that was said to somebody else.
        var from: UInt64 = 0
        /// Up to where it was heard.
        var until: UInt64 = 0
        /// Nothing heard after this was said with the shortcut held.
        var ends: UInt64?
        /// The next who listens to the requests does it for this.
        var isNext = false
    }

    private let lock = NSLock()
    /// Nil: nobody holds the shortcut, or somebody listens already.
    private var state: State?
    private var isLost = false

    /// `before`: what was heard since the press, or just before it. Read with nothing else being heard.
    func begin(_ before: () -> (from: UInt64, heard: [MicrophoneTail.Heard])) {
        lock.withLock {
            let (from, pieces) = before()
            (state, isLost) = (State(pieces: pieces, from: from, until: pieces.last?.end ?? 0), false)
        }
    }

    func end(at moment: UInt64) { lock.withLock { state?.ends = moment } }
    func drop() { lock.withLock { (state, isLost) = (nil, false) } }
    func isNext(_ isNext: Bool) { lock.withLock { state?.isNext = isNext } }

    /// The next who listens to the requests hears only what was said before.
    var isOver: Bool { lock.withLock { state.map { $0.isNext && $0.ends != nil } ?? false } }
    /// It was too long to keep.
    var wasLost: Bool { lock.withLock { isLost } }
    var until: UInt64? { lock.withLock { state?.until } }
    /// The same, for somebody else who listens to the requests first: up to here it is not for them.
    var isKeptUntil: UInt64? { lock.withLock { state.flatMap { $0.isNext ? nil : $0.until } } }
    var wasLetGo: Bool { lock.withLock { state?.ends != nil } }
    /// The person is still talking, and nobody listens yet.
    var needsTheMicrophone: Bool { lock.withLock { state.map { state in state.ends.map { state.until < $0 } ?? true } ?? false } }

    func hear(_ heard: [MicrophoneTail.Heard]) {
        lock.withLock {
            guard var now = state else { return }
            for piece in heard.compactMap({ $0.since(now.from) }) where piece.end > now.until {
                if let last = now.pieces.last, last.chunk.format != piece.chunk.format { now.pieces = [] }
                now.pieces.append(piece)
                now.until = piece.end
            }
            state = now
            guard let first = now.pieces.first, now.until > first.start + UInt64(Self.seconds) * 1_000_000_000 else { return }
            (state, isLost) = (nil, true)
        }
    }

    /// For who listens now, if it is their turn. `isWhole`: the shortcut is up, and nothing more is to be heard.
    func take() -> (chunks: [AudioChunk], until: UInt64, isWhole: Bool)? {
        lock.withLock {
            guard let taken = state, taken.isNext else { return nil }
            state = nil
            let pieces = taken.ends.map { ends in taken.pieces.compactMap { $0.until(ends) } } ?? taken.pieces
            return (pieces.map(\.chunk), taken.until, taken.ends != nil && !pieces.isEmpty)
        }
    }
}
