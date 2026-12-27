import Foundation
import VersaillesCore
import VersaillesPlatform

/// A pause made with the play/pause key that nothing resumed since: all that lets a bare "continua" press the key where no player
/// tells of itself. One for the whole app (`RecentRequest`), and never written anywhere.
final class PendingPause: @unchecked Sendable {
    private let lock = NSLock()
    /// Whether a known player was open when the key paused. Nil: nothing is left paused.
    private var withAPlayer: Bool?

    func keep(withAPlayer: Bool) { lock.withLock { self.withAPlayer = withAPlayer } }

    func spend() { lock.withLock { withAPlayer = nil } }

    /// A player that plays says nothing is left paused, and one that was open then and is gone took its pause with it: the key
    /// would open another.
    func isPending(_ player: OpenPlayer?) -> Bool {
        lock.withLock {
            if player == .playing || player == nil && withAPlayer == true { withAPlayer = nil }
            return withAPlayer != nil
        }
    }
}
