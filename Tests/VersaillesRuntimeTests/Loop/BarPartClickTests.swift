import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport
@testable import VersaillesRuntime

/// A Safari player's time bar as its page shows it, frames as read there: a slider, its thumb inside it, and the boxes of the track drawn under
/// it as its neighbours. The smallest element at a place of the bar is one of those boxes, and the hit test of the system answers there with the
/// bar, so a click held to the box was refused as covered and the video was never taken anywhere.
private enum Bar {
    static let app = LoopTestFixtures.sampleApp
    static let place = Point(x: 316.75, y: 767)

    static func element(_ id: String, _ role: ElementRole, _ rawRole: String, _ frame: Rect, in parent: String? = "controls", label: String? = nil) -> ScreenElement {
        ScreenElement(id: ElementID(rawValue: id), role: role, rawRole: rawRole, label: label, frame: frame, isEnabled: true,
                      parent: parent.map(ElementID.init(rawValue:)), app: app)
    }

    static let controls = element("controls", .group, "AXGroup", Rect(x: 120, y: 744, width: 750, height: 46), in: nil)
    static let slider = element("bar", .slider, "AXSlider", Rect(x: 279, y: 759, width: 453, height: 16))
    static let track = element("track", .group, "AXGroup", Rect(x: 296, y: 763, width: 436, height: 8))
    static let knob = element("knob", .group, "AXGroup", Rect(x: 277, y: 758, width: 22, height: 18))
    static let thumb = element("thumb", .other, "AXValueIndicator", Rect(x: 312, y: 765, width: 10, height: 4), in: "bar")
}

private actor HitAtObserver: DetailedObserver {
    private let update: ObservationUpdate
    private let found: ObservedHit

    init(_ part: ScreenElement, on elements: [ScreenElement]) {
        update = ObservationUpdate(snapshot: LoopTestFixtures.snapshot(elements: elements), generation: 1)
        found = ObservedHit(id: part.id, owner: Bar.app, isOwnVersaillesUI: false, isSecure: false, role: part.role, rawRole: part.rawRole, generation: 1)
    }

    func currentObservation() async throws -> ObservationUpdate { update }
    func reobserve(after action: Action) async throws -> ObservationUpdate { update }
    func currentGeneration() async -> UInt64 { 1 }
    func validateElementReferences(in action: Action, generation: UInt64) async throws {}
    func hitTest(_ point: Point) async -> ObservedHit? { found }
    func currentDetailedObservation() async throws -> ScreenObservation {
        let now = ContinuousClock().now
        return ScreenObservation(update: update, generation: 1, metadata: ObservationMetadata(), measurement: ObservationMeasurement(
            kind: .current, generation: 1, operationStartedAt: now, operationFinishedAt: now, snapshotStartedAt: now, snapshotFinishedAt: now,
            snapshotDuration: .zero, emittedElementCount: 0, snapshotTruncated: false, imageIncluded: false))
    }
    func reobserveDetailed(after action: Action) async throws -> ScreenObservation { try await currentDetailedObservation() }
    nonisolated func measurementEvents() async -> AsyncStream<ObservationMeasurement> { AsyncStream { _ in } }
}

/// The element the executor is held to, for a click at a place where `part` is the smallest thing drawn.
private func target(of part: ScreenElement, among others: [ScreenElement] = [], at place: Point = Bar.place) async -> String? {
    let step = LoopTestFixtures.step(.click(target: .point(place), button: .left, count: 1))
    let executor = FakeStepExecutor()
    let coordinator = SessionCoordinator(
        dependencies: .init(
            router: FakeTurnRouter { _, _ in .local(steps: [step]) }, gate: FakeStepGate(), executor: executor,
            observer: HitAtObserver(part, on: [Bar.controls, part, Bar.slider] + others), voice: FakeVoiceIO(), overlay: LoopFakeOverlay(),
            journal: ActionJournal(), eventBus: EventBus()),
        configuration: .init(turnTimeLimit: .seconds(30), interruptedDisplayDuration: .milliseconds(60)))
    await coordinator.runTurn(transcript: LoopTestFixtures.transcript("faz"))
    let held = await executor.approvedTargets.first ?? nil
    await coordinator.stop()
    return held?.id.rawValue
}

@Suite("A click on a part of a bar", .serialized)
struct BarPartClickTests {
    @Test(arguments: [Bar.track, Bar.thumb])
    func isAClickOnTheBar(part: ScreenElement) async {
        #expect(await target(of: part) == "bar")
    }

    @Test func soIsOneOnTheKnobAtItsEnd() async {
        #expect(await target(of: Bar.knob, at: Point(x: 280, y: 767)) == "bar")
    }

    @Test func aPartInsideAPartIsStillOfTheBar() async {
        let filled = Bar.element("filled", .image, "AXImage", Bar.thumb.frame!, in: "thumb")
        #expect(await target(of: filled, among: [Bar.thumb]) == "bar")
    }

    @Test func whatIsNoPartOfTheBarStaysWhatWasFound() async {
        // A named box, a button, a box of another holder and one too big to be drawn as part of the bar.
        let named = Bar.element("named", .group, "AXGroup", Bar.track.frame!, label: "Anúncio")
        #expect(await target(of: named) == "named")
        let mark = Bar.element("mark", .button, "AXButton", Bar.track.frame!, in: "bar")
        #expect(await target(of: mark) == "mark")
        let layer = Bar.element("layer", .group, "AXGroup", Bar.track.frame!, in: "page")
        #expect(await target(of: layer) == "layer")
        let sheet = Bar.element("sheet", .group, "AXGroup", Rect(x: 279, y: 700, width: 453, height: 90))
        #expect(await target(of: sheet) == "sheet")
    }
}
