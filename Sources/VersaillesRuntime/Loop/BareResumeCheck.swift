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

/// What a bare "continua" would press on a video may be called "Play" for good: pressing it on one that plays stops it.
enum VideoThatMayGoOn {
    /// False at once unless something says it may play already: sound that is heard, or the button saying it is down. Then the
    /// button says which it is, where it can, and else its time: one that stands still for `PlayerGoal.longEnough` is stopped. True
    /// too where nothing tells, for what is not known to be stopped is left as it is.
    static func isPlaying(
        on snapshot: AccessibilitySnapshot, audioPlaying: Bool?, system: HostSystem, clock: TextModelWaitClock,
        read: () async -> AccessibilitySnapshot?, isolation: isolated (any Actor)? = #isolation
    ) async -> Bool {
        guard PlayerControls.player(in: snapshot) != nil,
              case let .actions(actions) = ScreenIntentResolver(on: system).resolve(.media(.play), on: snapshot, audioPlaying: audioPlaying),
              case let .performElementAction(id, _)? = actions.first, let button = snapshot.elements.first(where: { $0.id == id }) else { return false }
        if button.role == .checkbox, button.value == "1" { return true }
        if button.role == .checkbox, button.value == "0" { return false }
        guard audioPlaying == true else { return false }
        guard let first = ScreenIntentResolver.mediaTime(in: snapshot), first.isToTheSecond else { return true }
        let began = clock.now()
        var last: Int?
        while began.duration(to: clock.now()) < PlayerGoal.longEnough {
            guard (try? await clock.sleep(clock.now().advanced(by: interval))) != nil else { return true }
            last = await read().flatMap { ScreenIntentResolver.mediaTime(in: $0)?.current }
            if let last, last != first.current { return true }
        }
        return last == nil
    }

    private static let interval: Duration = .milliseconds(200)
}
