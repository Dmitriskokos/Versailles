import Foundation
import VersaillesCore
import VersaillesPlatform

/// What a turn did on this computer by itself, with what it takes to go back from it: kept before each step, since a request that runs at a
/// short pause may turn out to be half of another (`RequestAtAPause.Rest.instead`).
///
/// It outlives the session: on the Mac each call has its own, and what is said after the pause may be for nobody here.
struct WaysBack: Sendable {
    struct Step: Sendable {
        var action: Action
        /// Of the sound before it, for a key that changes it.
        var sound: SoundLevel?
        var screen: AccessibilitySnapshot?
        var scroll: ScrollChoice?
        /// A press of what plays: the same press plays it again.
        var movesThePlayer = false
        var target: ScreenElement?
        var context: StepGateContext
    }

    /// An application or a place brought to the front. `launchedSince`: nil when the application was open already.
    struct Opening: Sendable {
        var app: AppRef
        var launchedSince: Date?
        var frontBefore: AppRef?
    }

    var steps: [Step] = []
    var opening: Opening?
    /// What the words of the next request may go on from, as it was.
    var recent: RecentRequest.Moment?
    var said: String?

    /// The application of a page of the settings or of a folder, which open by their address.
    static func application(of url: URL) -> String? {
        url.scheme == "x-apple.systempreferences" ? "com.apple.systempreferences" : url.isFileURL ? CommandGrammar.fileManagerBundleID : nil
    }

    static func changesTheSound(_ action: Action) -> Bool {
        guard case let .press(combo) = action else { return false }
        return [KeyName.volumeUp, .volumeDown, .volumeMute].contains { $0.rawValue == combo.key }
    }

    /// Everything back as it was before the turn, the last step first. False when something has no way back or did not go: nothing is
    /// tried when it is known from the start.
    func takeBack(with dependencies: SessionCoordinator.Dependencies) async -> Bool {
        guard steps.allSatisfy(hasAWayBack) else { return false }
        var isBack = true
        if steps.contains(where: { !isOfTheOpening($0.action) && !Self.changesTheSound($0.action) }) {
            guard let now = try? await dependencies.observer.readNow().snapshot else { return false }
            for step in steps.reversed() where !isOfTheOpening(step.action) && !Self.changesTheSound(step.action) {
                guard isBack else { return false }
                isBack = await undo(step, on: now, with: dependencies)
            }
        }
        if let sound = soundBefore {
            isBack = await dependencies.sound?.restore(sound) == true && isBack
        }
        if let opening { isBack = await close(opening, with: dependencies.applications) && isBack }
        guard isBack else { return false }
        if let recent { dependencies.recentRequest.goBack(to: recent) }
        if let said { dependencies.recentRequest.conversation.forgetLast(said: said) }
        return true
    }

    private var soundBefore: SoundLevel? { steps.first { Self.changesTheSound($0.action) }?.sound }

    private func isOfTheOpening(_ action: Action) -> Bool {
        guard opening != nil else { return false }
        return switch action {
        case .openApplication, .openURL: true
        // The keys of a folder, in the Finder this same turn brought.
        case .press: steps.first.map { if case .openApplication = $0.action { true } else { false } } == true
        default: false
        }
    }

    private func hasAWayBack(_ step: Step) -> Bool {
        if isOfTheOpening(step.action) { return true }
        // Kept once, before the first of them.
        if Self.changesTheSound(step.action) { return soundBefore != nil }
        if TabCommands.isSwitchLine(try? step.action.line) || step.movesThePlayer { return true }
        if case .scroll = step.action { return step.scroll != nil && step.screen != nil }
        if case .wait = step.action { return true }
        return false
    }

    private func undo(_ step: Step, on now: AccessibilitySnapshot, with dependencies: SessionCoordinator.Dependencies) async -> Bool {
        if case .wait = step.action { return true }
        // Somewhere else, the same keys would do something else.
        guard let app = step.context.focusedApp ?? step.screen?.app, app.pid == now.app.pid else { return false }
        var target: ScreenElement?, point: Point?, action: Action
        if case let .scroll(_, dx, _) = step.action {
            guard dx == 0, let before = step.screen, let area = step.scroll, let moved = Self.distance(from: before, to: now) else { return false }
            guard moved != 0 else { return true }
            // After a glance it was told by its window, which says nothing of the area.
            let kept = area.area.rawRole == "AXWindow" ? nil : area.anchor
            guard let there = ScrollAreaChooser.choose(in: now, surroundings: PointerSurroundings(), lastClick: nil, keeping: kept) else { return false }
            (target, point, action) = (there.area, there.point, .scroll(target: .focused, dx: 0, dy: -moved))
        } else if step.movesThePlayer, step.action != ScreenIntentResolver.mediaKey, let pressed = step.target {
            // It has another name now ("Reproduzir"), and is where it was.
            guard let frame = pressed.frame, let button = now.elements.first(where: { $0.role == pressed.role && $0.frame == frame }) else { return false }
            (target, action) = (button, .performElementAction(button.id, name: "AXPress"))
        } else if TabCommands.isSwitchLine(try? step.action.line), let back = Self.otherTab(step.action) {
            action = back
        } else {
            action = step.action
        }
        let undoing = ActionStep(id: UUID(), action: action, origin: .fastPath)
        var context = step.context
        (context.snapshot, context.now, context.resolvedElement, context.stepProvenance) = (now, Date(), target, nil)
        guard case .allow = await dependencies.gate.evaluate(step: undoing, context: context) else { return false }
        if let confirm = dependencies.confirmPresent, !(await confirm()) { return false }
        let result = await dependencies.executor.executeStep(
            undoing, approvedTarget: target, approvedDropTarget: nil, approvedApplication: app, openURLWith: nil, scrollPoint: point)
        await dependencies.journal.record(result)
        return result.outcome == .success
    }

    private static func otherTab(_ action: Action) -> Action? {
        let line = try? action.line
        return [1, -1].first { TabCommands.actions(offset: $0).first.flatMap { try? $0.line } == line }.flatMap { TabCommands.actions(offset: -$0).first }
    }

    /// How far the page went, in the sense of a wheel, by what is on both screens: the end of a page stops it short of what was asked. Nil
    /// when nothing tells. What stays in its place, as a menu does, tells nothing alone.
    static func distance(from before: AccessibilitySnapshot, to now: AccessibilitySnapshot) -> Double? {
        struct Name: Hashable { var role: String, label: String?, title: String?, value: String?, width: Double, height: Double, x: Double }
        func places(_ snapshot: AccessibilitySnapshot) -> [Name: Double] {
            var places: [Name: Double] = [:], repeated: Set<Name> = []
            for element in snapshot.elements where element.rawRole != "AXWindow" {
                guard let frame = element.frame, element.label != nil || element.title != nil || element.value != nil || element.rawRole == "AXWebArea" else { continue }
                let name = Name(role: element.rawRole, label: element.label, title: element.title, value: element.value,
                                width: frame.size.width, height: frame.size.height, x: frame.minX)
                if places.updateValue(frame.minY, forKey: name) != nil { repeated.insert(name) }
            }
            for name in repeated { places[name] = nil }
            return places
        }
        let first = places(before), last = places(now)
        var counts: [Double: Int] = [:]
        for (name, y) in first { if let there = last[name] { counts[there - y, default: 0] += 1 } }
        guard !counts.isEmpty else { return nil }
        if let moved = counts.filter({ $0.key != 0 }).max(by: { ($0.value, abs($0.key)) < ($1.value, abs($1.key)) }) { return moved.key }
        return 0
    }

    private func close(_ opening: Opening, with applications: (any ApplicationController)?) async -> Bool {
        guard let applications else { return false }
        // First, or closing the one in front would bring any other.
        if let before = opening.frontBefore, before.pid != opening.app.pid {
            do { try await applications.activate(before) } catch { return false }
        }
        guard let start = opening.launchedSince else { return true }
        let open = try? await applications.runningApplications().first { $0.bundleID == opening.app.bundleID }
        guard let app = opening.app.pid > 0 ? opening.app : open else { return true }
        do { try await applications.quit(app, launchedSince: start) } catch { return false }
        return true
    }
}
