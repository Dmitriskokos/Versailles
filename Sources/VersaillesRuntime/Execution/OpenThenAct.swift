import Foundation
import VersaillesCore

/// "Abre o vídeo do gato astronauta e pausa", "… e coloca em tela cheia", "… e avança 1 minuto": one of the videos the page in front lists is
/// opened, and what comes after it is done on the player of the page that opens, once it is there. A key sent before that goes to a page with
/// nothing to pause, and its video then plays after all.
struct OpenThenAct {
    /// The video, by what was said of it.
    let play: PlayByName
    /// The first part of the request, as written.
    let first: Transcript
    /// What is asked of the player, as written, and as the grammar reads it.
    let rest: Transcript
    let intent: ScreenIntent

    /// The mark of the step that opens the video: the loop does the rest behind it.
    static let rationale = "open then act"
    /// The longest the page is given to have a player at all, and its player to start by itself once it is there.
    static let pageWait: Duration = .seconds(5)
    static let startWait: Duration = .seconds(3)

    /// Nil unless the words are just these two parts. What a search would have to find is no video of this page.
    init?(_ transcript: Transcript, front: AppRef?, windowTitle: String? = nil) {
        func part(_ text: String) -> Transcript {
            var part = transcript
            part.text = text
            return part
        }
        var opening: (words: Transcript, play: PlayByName)?
        guard let orders = NextOrder.after(transcript.text, firstPart: { text in
            // "Toca … e pausa" asks for two things that undo each other: whoever reads it all decides.
            guard AskedToWatch.plain(text) != nil, let play = PlayByName.read(part(text), front: front, windowTitle: windowTitle) else { return false }
            opening = (part(text), play)
            return true
        }), let opening else { return nil }
        guard let intent = PlayerGoal.intent(of: orders, in: transcript) else { return nil }
        switch intent {
        case .media(.pause): guard !FastPathEngine().namesWhatIsHeard(part(orders)) else { return nil }
        case .fullScreen(enter: true), .seekTo: break
        case let .skip(seconds): guard seconds > 0 else { return nil }
        default: return nil
        }
        (play, first, rest, self.intent) = (opening.play, opening.words, part(orders), intent)
    }

    var pauses: Bool { intent == .media(.pause) }

    /// The video that was pressed, and the page it was pressed on. It may take seconds to open, and the person may go to another tab meanwhile,
    /// where something else plays: only a page with the name of the video, or one that opened in the very tab it was pressed in, is its own.
    struct Opened: Sendable {
        let name: String?
        let before: AccessibilitySnapshot
        /// Whether its player was seen, and whether something was done to it already.
        var wasSeen = false, isActedOn = false

        /// `same`: the page it was pressed on, where it is still to open or opens over the list. `untold`: one that opens and has no name yet, or
        /// one that nothing tells apart.
        enum Front { case its, same, untold, another }

        func front(on now: AccessibilitySnapshot) -> Front {
            guard now.app.pid == before.app.pid else { return .another }
            guard PlaybackRequest.isAnotherScreen(now, than: before) else { return now.windowTitle?.isEmpty == false ? .same : .untold }
            if let name, AskedHere.title(of: now, isOf: name) { return .its }
            let tabs = Self.tabs(now), were = Self.tabs(before)
            if let front = tabs.firstIndex(where: TabStrip.isSelected), let was = were.firstIndex(where: TabStrip.isSelected) {
                if tabs.count == were.count { return front == was ? .its : .another }
                let title = Self.title(tabs[front])
                return were.contains { Self.title($0) == title } ? .another : .untold
            }
            // The address may change before the title does.
            return AskedHere.hasAPlayer(now) && OnePressRequest.isAnotherWindow(now, than: before) ? .another : .untold
        }

        /// Whether `now` has the player of the video: not the one of another page, nor one that the list plays by itself.
        func hasItsPlayer(_ now: AccessibilitySnapshot) -> Bool {
            guard AskedHere.hasAPlayer(now) else { return false }
            return switch front(on: now) {
            case .its: true
            case .same: !AskedHere.hasAPlayer(before)
            case .untold, .another: false
            }
        }

        /// Whether the person is on another page. One that nothing tells apart may still be opening, until the player was seen: then it is another.
        func isLeft(on now: AccessibilitySnapshot) -> Bool {
            switch front(on: now) {
            case .another: true
            case .untold: wasSeen && now.windowTitle?.isEmpty == false
            case .its, .same: false
            }
        }

        private static func tabs(_ screen: AccessibilitySnapshot) -> [ScreenElement] {
            TabStrip.main(of: TabStrip.strips(in: screen), inPageCounts: false)?.tabs ?? []
        }

        private static func title(_ tab: ScreenElement) -> [String] { TabSearch.comparable(tab.title ?? tab.label ?? "") }

        /// What the person is told when its page is no longer in front.
        var leftMessage: String {
            isActedOn
                ? appText("Mexi no vídeo, mas você saiu da página dele antes de eu conferir.", "I used the video's controls, but you left its page before I could check.")
                : appText("Abri o vídeo, mas você saiu da página dele. Não mexi em mais nada.", "I opened the video, but you left its page. I touched nothing else.")
        }
    }

    /// Whether the player on `snapshot` has the control that does it. Its own: the window has a full screen too, which is not the video's.
    func hasItsControl(_ snapshot: AccessibilitySnapshot) -> Bool {
        if case .actions = ScreenIntentResolver().resolve(intent, on: snapshot) { return true }
        return false
    }

    static func alreadyStoppedMessage(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        SpokenMessages.isPortuguese(preferredLanguages) ? "Abri. O vídeo já está parado." : "Opened. The video is already stopped."
    }
}

extension TurnRouterEngine {
    /// The press on the one video in sight that the first part of the request names; what comes after it is the loop's. Nil when the page
    /// lists none, or more than one that may be it.
    func openThenActStep(_ transcript: Transcript, on snapshot: AccessibilitySnapshot, pointer: Point? = nil, generation: UInt64?) -> ActionStep? {
        func press(_ video: ShownByName.Item, _ rationale: String) -> ActionStep {
            let action = Action.click(target: .element(video.element.id), button: .left, count: 1)
            return ActionStep(id: UUID(), action: action, rationale: rationale, origin: .planner,
                              provenance: Self.provenance(for: action, snapshot: snapshot, snapshotGeneration: generation))
        }
        // "Abre o vídeo Gato astronauta e pausa", with a video called just that in the list: it is all its name, and nothing is split off.
        if PlayByName.read(transcript, front: snapshot.app, windowTitle: snapshot.windowTitle) == nil,
           let whole = PlayByName.read(transcript, front: snapshot.app, windowTitle: snapshot.windowTitle, asOneName: true),
           whole.query.contains(",") || !Set(TextNormalizer.words(TextNormalizer.normalize(whole.query))).isDisjoint(with: ["e", "and", "depois", "then"]),
           whole.mayBeListed(on: snapshot), case let .one(video) = ShownByName(snapshot).find(whole),
           PlayByName.terms(video.title) == PlayByName.terms(whole.query) {
            return press(video, PlayByName.shownRationale)
        }
        guard let chain = OpenThenAct(transcript, front: snapshot.app, windowTitle: snapshot.windowTitle), chain.play.mayBeListed(on: snapshot) else { return nil }
        let opening = fastPath.evaluate(transcript: chain.first, sessionOpen: true, snapshot: snapshot, lastActionLine: nil)
        // The video in a post plays where it is: no page opens.
        guard !opening.stop, opening.intent == nil, chain.play.covers(opening.actions),
              VideosOnScreen.request(in: chain.first).flatMap({ VideosOnScreen(snapshot).find($0, pointer: pointer) }) == nil,
              case let .one(video) = ShownByName(snapshot).find(chain.play) else { return nil }
        return press(video, OpenThenAct.rationale)
    }
}
