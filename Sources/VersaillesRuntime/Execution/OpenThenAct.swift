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
    init?(_ transcript: Transcript, front: AppRef?, windowTitle: String? = nil, titles: [[String]] = []) {
        func part(_ text: String) -> Transcript {
            var part = transcript
            part.text = text
            return part
        }
        var opening: (words: Transcript, play: PlayByName)?
        guard let orders = NextOrder.after(transcript.text, titles: titles, firstPart: { text in
            // "Toca … e pausa" asks for two things that undo each other: whoever reads it all decides.
            guard AskedToWatch.plain(text) != nil else { return false }
            let first = part(text)
            if !titles.isEmpty, let whole = PlayByName.read(first, front: front, windowTitle: windowTitle, asOneName: true),
               titles.contains(TextNormalizer.words(TextNormalizer.normalize(whole.query))) {
                opening = (first, whole)
                return true
            }
            guard let play = PlayByName.read(first, front: front, windowTitle: windowTitle) else { return false }
            opening = (first, play)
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

    struct FollowUp {
        let rest: Transcript
        let intent: ScreenIntent
        /// What the request calls the video to open, when it names it (`LaterPart.videoNamed`).
        var named: String?
        var pauses: Bool { intent == .media(.pause) }

        /// Whether the video the request names is in front already, with its player: there is nothing left to get to.
        func isInFront(_ screen: AccessibilitySnapshot) -> Bool {
            let name = Set(PlayByName.terms(named ?? ""))
            return !name.isEmpty && name.isSubset(of: PlayByName.terms(screen.windowTitle ?? "")) && AskedHere.hasAPlayer(screen)
        }

        func hasItsControl(_ snapshot: AccessibilitySnapshot) -> Bool {
            if case .actions = ScreenIntentResolver().resolve(intent, on: snapshot) { return true }
            return false
        }
    }

    /// The video that was pressed, and the page it was pressed on. It may take seconds to open, and the person may go to another tab meanwhile,
    /// where something else plays: only a page with the name of the video, or one that opened in the very tab it was pressed in, is its own.
    struct Opened: Sendable {
        let name: String?
        let before: AccessibilitySnapshot
        /// Whether its player was seen, and whether something was done to it already.
        var wasSeen = false, isActedOn = false
        /// Opened by an address, which names no video and may open anywhere: in this tab, in a new one, or in a browser that was not in front.
        var isAddress = false
        /// Its player was seen as the request leaves it.
        var isAsAsked = false

        /// Use the choice on the list, before the new page or a different tab can replace it.
        static func choice(_ action: Action, on screen: AccessibilitySnapshot) -> Self? {
            let pressed: ScreenElement?
            switch action {
            case let .click(.element(id), _, _), let .performElementAction(id, _):
                pressed = screen.elements.first { $0.id == id }
            case let .click(.point(point), _, _):
                pressed = screen.elements.first { $0.role == .link && $0.frame?.contains(point) == true }
            case .openURL where !PlaybackRequest.onlyLooked(action):
                return Self(name: nil, before: screen, isAddress: true)
            default: return nil
            }
            guard let pressed else { return nil }
            if let card = OrdinalTargeting.playable(in: screen).first(where: {
                $0.element.id == pressed.id || $0.picture?.id == pressed.id || $0.title?.id == pressed.id
            }) {
                return Self(name: card.shown ?? PlayByName.shownTitle(card.title ?? card.element), before: screen)
            }
            guard [.link, .row, .cell].contains(pressed.role) else { return nil }
            return Self(name: PlayByName.shownTitle(pressed), before: screen)
        }

        /// `same`: the page it was pressed on, where it is still to open or opens over the list. `untold`: one that opens and has no name yet, or
        /// one that nothing tells apart.
        enum Front { case its, same, untold, another }

        func front(on now: AccessibilitySnapshot) -> Front {
            // Nothing binds an address to the page or the application it was asked over: any other page is taken for its own.
            if isAddress { return PlaybackRequest.isAnotherScreen(now, than: before) ? .its : .same }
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
        let whole = PlayByName.read(transcript, front: snapshot.app, windowTitle: snapshot.windowTitle, asOneName: true)
        let shown = ShownByName(snapshot)
        guard !shown.items.isEmpty else { return nil }
        let titles = shown.items.map { TextNormalizer.words(TextNormalizer.normalize($0.title)) }
        if let whole, whole.mayBeListed(on: snapshot), titles.contains(TextNormalizer.words(TextNormalizer.normalize(whole.query))),
           case let .one(video) = shown.find(whole), TextNormalizer.normalize(video.title) == TextNormalizer.normalize(whole.query) {
            return press(video, PlayByName.shownRationale)
        }
        guard let chain = OpenThenAct(transcript, front: snapshot.app, windowTitle: snapshot.windowTitle, titles: titles),
              chain.play.mayBeListed(on: snapshot) else { return nil }
        let opening = fastPath.evaluate(transcript: chain.first, sessionOpen: true, snapshot: snapshot, lastActionLine: nil)
        // The video in a post plays where it is: no page opens.
        guard !opening.stop, opening.intent == nil, chain.play.covers(opening.actions),
              VideosOnScreen.request(in: chain.first).flatMap({ VideosOnScreen(snapshot).find($0, pointer: pointer) }) == nil,
              case let .one(video) = shown.find(chain.play) else { return nil }
        var step = press(video, OpenThenAct.rationale)
        step.remainingOrder = chain.rest.text
        step.remainingPlayerIntent = chain.intent
        return step
    }
}
