import Foundation
import VersaillesCore

/// A button called Play may keep that name while playing. Neither silence nor a frozen browser bar proves a pause.
enum VideoPlayback: Hashable, Sendable {
    case unknown, playing, stopped(ElementID)

    static func read(
        on snapshot: AccessibilitySnapshot, clock: TextModelWaitClock,
        read: () async -> AccessibilitySnapshot?, isolation: isolated (any Actor)? = #isolation
    ) async -> Self {
        guard let frame = PlayerControls.player(in: snapshot)?.frame,
              let button = ScreenIntentResolver.playButton(on: snapshot),
              PlayerControls.isOnThePlayer(button, frame) else { return .unknown }
        if let state = declared(by: button) { return state }

        // Another player's clock cannot vouch for this button.
        func time(on page: AccessibilitySnapshot) -> (second: Int, total: Int, reliable: Bool)? {
            var player = page
            player.elements = page.elements.filter { PlayerControls.isOnThePlayer($0, frame) }
            guard let time = ScreenIntentResolver.mediaTime(in: player), time.isToTheSecond else { return nil }
            return (time.current, time.total, !ScreenIntentResolver.progressBarMayBeOld(on: player))
        }

        guard let first = time(on: snapshot) else { return .unknown }
        let deadline = clock.now().advanced(by: PlayerGoal.longEnough)
        var reliable = first.reliable
        repeat {
            let next = min(deadline, clock.now().advanced(by: .milliseconds(200)))
            guard (try? await clock.sleep(next)) != nil, let page = await read(),
                  FrontWindow.isTheSame(page, as: snapshot) != false, page.pageFingerprint == snapshot.pageFingerprint,
                  FrontWindow.hasTheSameTitle(page, as: snapshot), PlayerControls.player(in: page)?.frame == frame,
                  let current = ScreenIntentResolver.playButton(on: page), current.frame == button.frame else { return .unknown }
            if let state = declared(by: current) { return state == .playing ? .playing : .stopped(button.id) }
            guard let now = time(on: page), now.total == first.total else { return .unknown }
            if now.second > first.second { return .playing }
            guard now.second == first.second else { return .unknown }
            reliable = reliable && now.reliable
        } while clock.now() < deadline
        return reliable ? .stopped(button.id) : .unknown
    }

    private static func declared(by button: ScreenElement) -> Self? {
        guard button.role == .checkbox else { return nil }
        switch button.value {
        case "1": return .playing
        case "0": return .stopped(button.id)
        default: return nil
        }
    }
}
