import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

// A click on a point where nothing was read has nothing to pin, and a drag under way has its button down: both are held
// to the window that was there when they were approved, whatever the person chose about their mouse.

private let app = AppRef(bundleID: "dev.test.board", name: "Quadro", pid: 81)
private let elsewhere = AppRef(bundleID: "dev.test.chat", name: "Conversa", pid: 82)

private let board = WindowReached(id: 1, pid: 81, frame: Rect(x: 0, y: 0, width: 400, height: 400))
private let tray = WindowReached(id: 2, pid: 81, frame: Rect(x: 600, y: 0, width: 400, height: 400))
private let chat = WindowReached(id: 3, pid: 82, frame: Rect(x: 0, y: 0, width: 900, height: 900))

private let escape = try! KeyCombo(key: "escape")
private let from = Point(x: 50, y: 50)
private let to = Point(x: 650, y: 50)

/// What is at each end, which the person changes while the app acts.
private final class PointedScreen: @unchecked Sendable {
    private let lock = NSLock()
    private var windows: [Point: WindowReached]

    init(_ windows: [Point: WindowReached]) { self.windows = windows }

    subscript(point: Point) -> WindowReached? {
        get { lock.withLock { windows[point] } }
        set { lock.withLock { windows[point] = newValue } }
    }
}

/// The mouse, with something that happens on the screen right after the button goes down.
private final class PressingMouse: InputDriver, @unchecked Sendable {
    let base = FakeInputDriver()
    var whilePressed: (@Sendable () -> Void)?
    var userActivity: AsyncStream<UserInputEvent> { base.userActivity }

    func execute(_ primitive: InputPrimitive) async throws {
        try await base.execute(primitive)
        if case .mouseDown = primitive { whilePressed?() }
    }
}

private struct HeldDesk {
    let mouse = PressingMouse()
    let apps = FakeApplicationController(runningApplications: [app, elsewhere])
    let reader = FakeAccessibilityReader(snapshots: [], frontmost: app)
    let screen: PointedScreen
    let bus = EventBus()
    let executor: ActionExecutor

    init(_ windows: [Point: WindowReached], stops: Bool = false) {
        let screen = PointedScreen(windows)
        self.screen = screen
        reader.setSnapshots([AccessibilitySnapshot(app: app, windowTitle: "Quadro", elements: [], capturedAt: Date())], frontmost: app)
        reader.setWindows { screen[$0] ?? .nothing }
        executor = ActionExecutor(input: mouse, applications: apps, accessibility: reader, eventBus: bus, clock: RecordingClock(),
                                  style: { ActionStyle(typingMode: .fastTyping, visibility: .background) },
                                  stopsOnUserInput: { stops })
    }

    var sent: [InputPrimitive] { mouse.base.recordedPrimitives() }

    /// The step as the loop takes it: noted while the gate checks it, then run with nothing read under its points.
    func run(_ action: Action, meanwhile: () -> Void = {}) async -> ActionExecutionResult {
        let step = ActionStep(id: UUID(), action: action, origin: .planner)
        await executor.noteWindows(under: step)
        meanwhile()
        return await perform(step)
    }

    func perform(_ step: ActionStep) async -> ActionExecutionResult {
        await executor.executeStep(step, approvedTarget: nil, approvedDropTarget: nil, approvedApplication: app)
    }

    func goToTheChat() {
        reader.setSnapshots([AccessibilitySnapshot(app: elsewhere, windowTitle: "Conversa", elements: [], capturedAt: Date())],
                            frontmost: elsewhere)
    }
}

private let blindClick = Action.click(target: .point(from), button: .left, count: 1)
private let blindDrag = Action.drag(from: from, to: to)

private func failed(_ result: ActionExecutionResult) -> Bool {
    if case .failed = result.outcome { true } else { false }
}

@Suite("A step with nothing read at its points is held to its window", .timeLimit(.minutes(5)))
struct HeldToItsPlaceTests {
    @Test(arguments: [true, false])
    func aClickOnAnUnreadPointGoesWhereItWasApproved(stops: Bool) async {
        let desk = HeldDesk([from: board], stops: stops)

        let result = await desk.run(blindClick)

        #expect(result.outcome == .success)
        #expect(desk.sent == [.click(button: .left, at: from, count: 1)])
    }

    @Test(arguments: [true, false])
    func itIsNotClickedOnceAnotherWindowOfTheSameApplicationIsThere(stops: Bool) async {
        let desk = HeldDesk([from: board], stops: stops)

        let result = await desk.run(blindClick) { desk.screen[from] = tray }

        #expect(failed(result))
        #expect(desk.sent.isEmpty)
    }

    @Test func thePersonWentElsewhereSoItsApplicationIsBroughtBackFirst() async {
        let desk = HeldDesk([from: board])
        desk.apps.whenActivating { [desk] _ in
            desk.screen[from] = board
            desk.reader.setSnapshots([AccessibilitySnapshot(app: app, windowTitle: "Quadro", elements: [], capturedAt: Date())],
                                     frontmost: app)
        }

        let result = await desk.run(blindClick) {
            desk.screen[from] = chat
            desk.goToTheChat()
        }

        #expect(result.outcome == .success)
        #expect(desk.apps.recordedActivatedApplications() == [app])
        #expect(desk.sent == [.click(button: .left, at: from, count: 1)])
    }

    @Test func itIsNotClickedWhenItsApplicationDoesNotComeBack() async {
        let desk = HeldDesk([from: board])

        let result = await desk.run(blindClick) {
            desk.screen[from] = chat
            desk.goToTheChat()
        }

        #expect(failed(result))
        #expect(desk.sent.isEmpty)
    }

    @Test func aStepCheckedMeanwhileDoesNotTakeTheNoteOfTheOneStillToAct() async {
        let desk = HeldDesk([from: board, to: tray])
        let first = ActionStep(id: UUID(), action: blindClick, origin: .planner)
        let other = ActionStep(id: UUID(), action: .click(target: .point(to), button: .left, count: 1), origin: .planner)
        await desk.executor.noteWindows(under: first)
        await desk.executor.noteWindows(under: other)
        desk.screen[from] = tray

        #expect(failed(await desk.perform(first)))
        #expect(desk.sent.isEmpty)

        #expect(await desk.perform(other).outcome == .success)
        #expect(desk.sent == [.click(button: .left, at: to, count: 1)])
    }

    @Test(arguments: [blindClick, blindDrag])
    func withNothingNotedAReaderThatCanTellIsNotActedOn(action: Action) async {
        let desk = HeldDesk([from: board, to: tray])

        let result = await desk.perform(ActionStep(id: UUID(), action: action, origin: .planner))

        #expect(failed(result))
        #expect(desk.sent.isEmpty)
    }

    @Test(arguments: [blindClick, blindDrag])
    func aReaderThatCannotTellIsActedOnAsBefore(action: Action) async {
        let desk = HeldDesk([:])
        desk.reader.setWindows { _ in nil }

        let result = await desk.run(action)

        #expect(result.outcome == .success)
        #expect(!desk.sent.isEmpty)
    }

    /// The Dock and the menu bar are not windows of the application in front, and are clicked all the same.
    @Test func aPointOutsideEveryWindowOfTheApplicationIsStillClicked() async {
        let dock = WindowReached(id: 9, pid: 5, frame: Rect(x: 0, y: 0, width: 900, height: 60))
        let desk = HeldDesk([from: dock])

        #expect(await desk.run(blindClick).outcome == .success)
    }

    @Test(arguments: [from, to])
    func aDragDoesNotPressWithAnotherWindowAtAnUnreadEnd(end: Point) async {
        let desk = HeldDesk([from: board, to: tray])

        let result = await desk.run(blindDrag) { desk.screen[end] = chat }

        #expect(failed(result))
        #expect(desk.sent.isEmpty)
    }

    @Test(arguments: [true, false])
    func aDragIsDroppedWhileItsDestinationStays(stops: Bool) async {
        let desk = HeldDesk([from: board, to: tray], stops: stops)

        let result = await desk.run(blindDrag)

        #expect(result.outcome == .success)
        #expect(desk.sent.last == .mouseUp(button: .left, at: to))
    }

    @Test(arguments: [true, false])
    func aWindowThatComesOverTheDestinationCancelsTheDrag(stops: Bool) async {
        let desk = HeldDesk([from: board, to: tray], stops: stops)
        desk.mouse.whilePressed = { [screen = desk.screen] in screen[to] = chat }
        let events = await desk.bus.subscribe()

        let result = await desk.run(blindDrag)

        #expect(failed(result))
        guard case let .failed(reason) = result.outcome else { return }
        #expect(reason.contains("drag was cancelled"))
        #expect(Array(desk.sent.suffix(3)) == [.press(escape), .moveMouse(to: from), .mouseUp(button: .left, at: from)])
        #expect(!desk.sent.contains(.mouseUp(button: .left, at: to)), "never dropped in the wrong place")
        // The event was published before the step came back, so it is already in the stream.
        var said = events.makeAsyncIterator()
        var heard = false
        while !heard, let event = await said.next() { heard = event == .assistantSpeech(SpokenMessages.dragDestinationChanged()) }
    }

    @Test func aWindowDraggedByItsBarComesUnderThePointerAndIsDropped() async {
        let desk = HeldDesk([from: board])
        var moved = board
        moved.frame.origin.x = 600
        desk.mouse.whilePressed = { [screen = desk.screen, moved] in screen[to] = moved }

        let result = await desk.run(blindDrag)

        #expect(result.outcome == .success)
        #expect(desk.sent.last == .mouseUp(button: .left, at: to))
    }

    @Test func theSourceWindowRaisedOverTheDestinationWithoutMovingCancelsIt() async {
        let desk = HeldDesk([from: board, to: tray])
        desk.mouse.whilePressed = { [screen = desk.screen] in screen[to] = board }

        let result = await desk.run(blindDrag)

        #expect(failed(result))
        #expect(!desk.sent.contains(.mouseUp(button: .left, at: to)))
    }
}
