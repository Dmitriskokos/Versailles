import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

// The person chooses whether their mouse and keyboard stop a request. With that off they may click elsewhere while it
// works, so what keeps a text, a click and a drag from landing in the wrong place has to hold on its own.

private let app = AppRef(bundleID: "dev.test.notes", name: "Notas", pid: 71)
private let elsewhere = AppRef(bundleID: "dev.test.mail", name: "Correio", pid: 72)

private func element(_ id: String, _ role: ElementRole, _ frame: Rect, depth: Int = 0, app owner: AppRef = app) -> ScreenElement {
    ScreenElement(id: ElementID(rawValue: id), role: role, rawRole: role == .textField ? "AXTextField" : "AXGroup", label: id,
                  frame: frame, isEnabled: true, depth: depth, app: owner)
}

private func screenOf(_ elements: [ScreenElement], focused: ElementID? = nil, app owner: AppRef = app) -> AccessibilitySnapshot {
    AccessibilitySnapshot(app: owner, windowTitle: "Janela", elements: elements, capturedAt: Date(timeIntervalSince1970: 1_000),
                          focusedElement: focused)
}

/// What the person chose, which may change in the middle of a request.
final class PersonsChoice: @unchecked Sendable {
    private let lock = NSLock()
    private var on: Bool

    init(_ on: Bool) { self.on = on }

    var isOn: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue } }
    }
}

/// The keyboard and mouse, with the person's hand on them: `afterFirst` runs once the first primitive has gone out.
private final class HandInput: InputDriver, @unchecked Sendable {
    let base = FakeInputDriver()
    var afterFirst: (@Sendable () async -> Void)?
    var userActivity: AsyncStream<UserInputEvent> { base.userActivity }

    func execute(_ primitive: InputPrimitive) async throws {
        try await base.execute(primitive)
        if base.recordedPrimitives().count == 1 { await afterFirst?() }
    }
}

private struct HandDesk {
    let input = HandInput()
    let apps = FakeApplicationController(runningApplications: [app, elsewhere])
    let reader: FakeAccessibilityReader
    let choice = PersonsChoice(false)
    let executor: ActionExecutor

    init(_ first: AccessibilitySnapshot) {
        reader = FakeAccessibilityReader(snapshots: [first], frontmost: app)
        executor = ActionExecutor(input: input, applications: apps, accessibility: reader, clock: RecordingClock(),
                                  style: { ActionStyle(typingMode: .fastTyping, visibility: .background) },
                                  stopsOnUserInput: { [choice] in choice.isOn })
    }

    var sent: [InputPrimitive] { input.base.recordedPrimitives() }

    func run(_ action: Action, on target: ScreenElement?, dropOn drop: ScreenElement? = nil) async -> ActionExecutionResult {
        await executor.executeStep(ActionStep(id: UUID(), action: action, origin: .planner), approvedTarget: target,
                                   approvedDropTarget: drop, approvedApplication: app)
    }

    /// Returns once the executor's own listener has been through `count` events, so that what it did not do is known.
    func heard(_ count: Int) async {
        while await executor.interruptionSnapshot().handledInputEventCount < count { await Task.yield() }
    }
}

@Suite("Stop when the person uses the mouse or the keyboard", .timeLimit(.minutes(5)))
struct StopOnUserInputTests {
    @Test func itIsOnUntilThePersonTurnsItOff() throws {
        let name = "stop-on-input-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(StopOnUserInput.isOn(in: defaults), "from the factory, and for whoever updates")
        StopOnUserInput.set(false, in: defaults)
        #expect(!StopOnUserInput.isOn(in: defaults))
        StopOnUserInput.set(true, in: defaults)
        #expect(StopOnUserInput.isOn(in: defaults))
    }

    @Test func offTheMouseAndTheKeysStopNothingAndTurnedOnInTheMiddleTheyDo() async {
        let desk = HandDesk(screenOf([]))
        // An hour: only a stop can end it.
        let task = Task { await desk.run(.wait(milliseconds: 3_600_000), on: nil) }
        while await desk.executor.interruptionSnapshot().activeStepCount == 0 { await Task.yield() }

        desk.input.base.simulateUserActivity(.mouseMoved)
        desk.input.base.simulateUserActivity(.mouseClicked)
        desk.input.base.simulateUserActivity(.keyPressed)
        await desk.heard(3)
        #expect(await desk.executor.interruptionSnapshot().activeStepCount == 1)

        desk.choice.isOn = true
        desk.input.base.simulateUserActivity(.mouseMoved)
        let result = await task.value
        #expect(result.interruptSource == .userMouse)
    }

    @Test func offEscapeStillStops() async {
        let desk = HandDesk(screenOf([]))
        let task = Task { await desk.run(.wait(milliseconds: 3_600_000), on: nil) }
        while await desk.executor.interruptionSnapshot().activeStepCount == 0 { await Task.yield() }

        let base = Date(timeIntervalSince1970: 10_000)
        desk.input.base.simulateUserActivity(.escapePressed(base))
        desk.input.base.simulateUserActivity(.escapePressed(base.addingTimeInterval(0.4)))

        let result = await task.value
        #expect(result.interruptSource == .escapeKey)
    }

    // MARK: Off, and the person clicks elsewhere

    private static let field = element("corpo", .textField, Rect(x: 0, y: 0, width: 400, height: 40))
    private static let other = element("assunto", .textField, Rect(x: 0, y: 500, width: 400, height: 40))
    /// Long enough for more than one block of keys.
    private static let text = "uma frase comprida o bastante para sair em mais de um bloco"

    private func typeWhileThePersonClicks(_ then: AccessibilitySnapshot..., inFront: AppRef) async -> (ActionExecutionResult, HandDesk) {
        let desk = HandDesk(screenOf([Self.field, Self.other], focused: Self.field.id))
        desk.input.afterFirst = { [desk, then] in
            desk.input.base.simulateUserActivity(.mouseClicked)
            await desk.heard(1)
            desk.reader.setSnapshots(then, frontmost: inFront)
        }
        return (await desk.run(.typeText(text: Self.text, into: nil), on: Self.field), desk)
    }

    @Test func typingStopsWhenThePersonClicksAnotherField() async {
        let (result, desk) = await typeWhileThePersonClicks(screenOf([Self.field, Self.other], focused: Self.other.id), inFront: app)

        guard case .failed = result.outcome else { Issue.record("\(result.outcome)"); return }
        #expect(result.interruptSource == nil)
        #expect(desk.sent.count == 1, "nothing else goes to the field they clicked")
    }

    @Test func typingStopsWhenThePersonClicksAnotherApplication() async {
        let window = element("mensagem", .textField, Rect(x: 0, y: 0, width: 400, height: 40), app: elsewhere)
        let (result, desk) = await typeWhileThePersonClicks(
            screenOf([Self.field, Self.other], focused: Self.field.id), screenOf([window], focused: window.id, app: elsewhere),
            inFront: elsewhere)

        guard case .failed = result.outcome else { Issue.record("\(result.outcome)"); return }
        #expect(desk.sent.count == 1, "nothing else goes to the application they clicked")
    }

    private static let button = element("botão", .other, Rect(x: 0, y: 0, width: 100, height: 100))
    private static let bin = element("cesto", .other, Rect(x: 600, y: 600, width: 100, height: 100))
    private static func over(_ target: ScreenElement) -> ScreenElement {
        element("janela da pessoa", .other, target.frame!, depth: 5, app: elsewhere)
    }

    @Test func aClickByPositionIsRefusedWhenThePersonPutsAWindowOverIt() async {
        let desk = HandDesk(screenOf([Self.button, Self.over(Self.button)]))

        let result = await desk.run(.click(target: .point(Point(x: 50, y: 50)), button: .left, count: 1), on: Self.button)

        guard case .failed = result.outcome else { Issue.record("\(result.outcome)"); return }
        #expect(desk.sent.isEmpty)
    }

    @Test func aClickByPositionGoesBackToItsApplicationOrNowhere() async {
        let desk = HandDesk(screenOf([Self.button]))
        desk.reader.setSnapshots([screenOf([Self.button]), screenOf([], app: elsewhere)], frontmost: elsewhere)

        let result = await desk.run(.click(target: .point(Point(x: 50, y: 50)), button: .left, count: 1), on: Self.button)

        guard case .failed = result.outcome else { Issue.record("\(result.outcome)"); return }
        #expect(desk.apps.recordedActivatedApplications() == [app])
        #expect(desk.sent.isEmpty)
    }

    @Test(arguments: [true, false])
    func aDragDoesNotPressWhenThePersonPutsAWindowOverEitherEnd(overTheDrop: Bool) async {
        let desk = HandDesk(screenOf([Self.button, Self.bin, Self.over(overTheDrop ? Self.bin : Self.button)]))

        let result = await desk.run(.drag(from: Point(x: 50, y: 50), to: Point(x: 650, y: 650)), on: Self.button, dropOn: Self.bin)

        guard case .failed = result.outcome else { Issue.record("\(result.outcome)"); return }
        #expect(desk.sent.isEmpty)
    }
}
