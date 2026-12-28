import Foundation
import VersaillesCore
import VersaillesPlatform

/// A pause the app made with the play/pause key and that nothing resumed since: it lets a bare "continua" press that key where no
/// player tells of itself. One for the whole app (`RecentRequest`), and never written anywhere.
final class PendingPause: @unchecked Sendable {
    private let lock = NSLock()
    /// The players and browsers that were open when the key paused: one of them was playing, and nobody says which.
    private var programs: Set<Int32> = []

    /// None known to be open: there is nothing to hold the pause to, and it is not kept.
    func keep(_ programs: Set<Int32>) { lock.withLock { self.programs = programs } }

    func spend() { keep([]) }

    /// The programs the pause is held to, while every one is still open and no player says it plays again.
    func held(open: Set<Int32>, player: OpenPlayer?) -> Set<Int32>? {
        lock.withLock {
            if player == .playing || !programs.isSubset(of: open) { programs = [] }
            return programs.isEmpty ? nil : programs
        }
    }
}

/// A button called Play may keep that name while its video plays, and pressing it then stops it: what says it is stopped.
enum VideoPlayback: Hashable, Sendable {
    /// No play button of a video in sight: for whoever reads the screen.
    case noButton
    case unproven, playing, stopped(ElementID)

    /// At once where the button says whether it is down, and where the machine is silent and the player offers neither to pause
    /// nor to take the sound back. Else its time proves it, against the reading of the start of the request: what went by since
    /// then is not waited for again. A bar that may be old proves nothing by standing still.
    static func read(
        on snapshot: AccessibilitySnapshot, audioPlaying: Bool?, system: HostSystem, clock: TextModelWaitClock,
        read: () async -> AccessibilitySnapshot?, isolation: isolated (any Actor)? = #isolation
    ) async -> Self {
        guard let frame = PlayerControls.player(in: snapshot)?.frame,
              case let .actions(actions) = ScreenIntentResolver(on: system).resolve(.media(.play), on: snapshot, audioPlaying: audioPlaying),
              case let .performElementAction(id, _)? = actions.first, let button = snapshot.elements.first(where: { $0.id == id }),
              PlayerControls.isOnThePlayer(button, frame) else { return .noButton }
        if let state = declared(by: button, as: id) { return state }
        if audioPlaying == false, !offersMoreThanPlay(on: snapshot, frame) { return .stopped(id) }

        // Another player's clock cannot vouch for this button.
        func time(on page: AccessibilitySnapshot) -> (second: Int, total: Int, reliable: Bool)? {
            var player = page
            player.elements = page.elements.filter { PlayerControls.isOnThePlayer($0, frame) }
            guard let time = ScreenIntentResolver.mediaTime(in: player), time.isToTheSecond else { return nil }
            return (time.current, time.total, !ScreenIntentResolver.progressBarMayBeOld(on: player))
        }

        guard let first = time(on: snapshot) else { return .unproven }
        let needed = PlayerGoal.longEnough
        let deadline = clock.now().advanced(by: needed)
        var reliable = first.reliable
        while true {
            guard let page = await read(), FrontWindow.isTheSame(page, as: snapshot) != false, page.pageFingerprint == snapshot.pageFingerprint,
                  FrontWindow.hasTheSameTitle(page, as: snapshot), PlayerControls.player(in: page)?.frame == frame,
                  let current = page.elements.first(where: { $0.role == button.role && $0.frame == button.frame }) else { return .unproven }
            if let state = declared(by: current, as: id) { return state }
            if !ScreenIntentResolver.buttons(in: [current], named: ScreenControlVocabulary.pause).isEmpty { return .playing }
            guard let now = time(on: page), now.total == first.total, now.second >= first.second else { return .unproven }
            if now.second > first.second { return .playing }
            reliable = reliable && now.reliable
            let since = Duration.seconds(page.capturedAt.timeIntervalSince(snapshot.capturedAt))
            // A date holds no exact fraction of a second.
            if since > needed - .milliseconds(10) { return reliable ? .stopped(id) : .unproven }
            let time = clock.now()
            guard time < deadline, (try? await clock.sleep(min(deadline, time.advanced(by: min(needed - since, .milliseconds(200)))))) != nil
            else { return .unproven }
        }
    }

    private static func declared(by button: ScreenElement, as id: ElementID) -> Self? {
        guard button.role == .checkbox else { return nil }
        return switch button.value {
        case "1": .playing
        case "0": .stopped(id)
        default: nil
        }
    }

    /// A button to pause, or a sign that the player is muted: its button to take the sound back, or its volume at nothing. Silence
    /// then says nothing of whether it plays.
    private static func offersMoreThanPlay(on snapshot: AccessibilitySnapshot, _ frame: Rect) -> Bool {
        let its = snapshot.elements.filter { $0.subrole != ScreenElement.floatingPlayerSubrole && PlayerControls.isOnThePlayer($0, frame) }
        return !ScreenIntentResolver.buttons(in: its, named: ScreenControlVocabulary.pause.union(ScreenControlVocabulary.unmute)).isEmpty
            || its.contains { element in
                element.role == .slider && ScreenControlVocabulary.mentions(ScreenControlVocabulary.volumeWords, in: ScreenIntentResolver.names(of: element))
                    && element.value.flatMap(Double.init) == 0
            }
    }

    /// The pinned control has already passed the reader's identity check. Its pressed value can change
    /// without changing that identity, even when the accessible name is the same.
    static func stillPaused(_ button: ScreenElement) -> Bool {
        guard button.isEnabled, !ScreenIntentResolver.buttons(in: [button], named: ScreenControlVocabulary.play).isEmpty,
              ScreenIntentResolver.buttons(in: [button], named: ScreenControlVocabulary.pause).isEmpty else { return false }
        return button.role == .button || declared(by: button, as: button.id) == .stopped(button.id)
    }
}
