import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
@testable import VersaillesRuntime
import VersaillesTestSupport

/// A sum typed where there is no text field: the plan carries it as one step, and every key of it arrives.
@Suite("Typed sums", .timeLimit(.minutes(5)))
struct TypedSumParsingTests {
    private static let app = AppRef(bundleID: "com.example.App", name: "Example", pid: 42)
    private static let calculator = [
        PlannerTestFixtures.element("e1", role: .scrollArea, actions: [], focused: true),
        PlannerTestFixtures.element("e2", role: .button, label: "4"),
        PlannerTestFixtures.element("e3", role: .textField, label: "Busca", actions: ["AXConfirm"]),
    ]

    private func actions(_ text: String, elements: [ScreenElement] = calculator) async throws -> [ActionStep] {
        let stream = PlannerTestFixtures.throwingGenerationStream([.textDelta(text)])
        let steps = try await PlannerTestFixtures.collect(
            StreamingPlanParser().parse(stream, snapshot: PlannerTestFixtures.snapshot(elements: elements))
        )
        #expect(PlannerTestFixtures.lineErrors(from: steps).isEmpty)
        return PlannerTestFixtures.actions(from: steps)
    }

    /// The keyboard events the executor sends for the plan, with `focused` holding the keyboard.
    private func keys(_ steps: [ActionStep], focused id: String = "e1", elements: [ScreenElement] = calculator) async throws -> [String] {
        let live = elements.map { element in
            var element = element
            element.app = Self.app
            element.isFocused = element.id.rawValue == id
            return element
        }
        var snapshot = PlannerTestFixtures.snapshot(elements: live)
        snapshot.focusedElement = ElementID(rawValue: id)
        let input = FakeInputDriver()
        let executor = ActionExecutor(
            input: input,
            applications: FakeApplicationController(runningApplications: [Self.app]),
            accessibility: FakeAccessibilityReader(snapshots: [snapshot], frontmost: Self.app),
            clock: RecordingClock(),
            style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) }
        )
        let field = try #require(live.first { $0.id.rawValue == id })
        for step in steps {
            guard case .typeText = step.action else { continue }
            #expect(await executor.execute(step, approvedTarget: field) == .success)
        }
        return input.recordedPrimitives().compactMap { if case let .typeText(text) = $0 { text } else { nil } }
    }

    @Test func aSumIntoAControlThatIsNotATextFieldArrivesKeyByKey() async throws {
        let steps = try await actions("type \"47*12=\"\n")
        #expect(steps.count == 1)
        #expect(try await keys(steps) == ["4", "7", "*", "1", "2", "="])
    }

    @Test func aLongSumIsOneStepAndArrivesWhole() async throws {
        let sum = "1234567+7654321*98765-43210/12345="
        let steps = try await actions("type \"\(sum)\"\n")
        #expect(steps.count == 1, "it must fit the turn's limit of steps")
        #expect(try await keys(steps) == sum.map { String($0) })
    }

    @Test func signsTheCalculatorDoesNotTakeAreRewrittenAndSpacesDropped() async throws {
        let steps = try await actions("type \"6 × 8 ÷ 2 − 1\" focused\n")
        #expect(try await keys(steps) == ["6", "*", "8", "/", "2", "-", "1"])
    }

    @Test func aNamedDisplayGetsTheWholeSum() async throws {
        let steps = try await actions("type \"9+1=\" @e1\n")
        #expect(steps.map(\.action) == [.typeText(text: "9+1=", into: .element(ElementID(rawValue: "e1")))])
        #expect(try await keys(steps) == ["9", "+", "1", "="])
    }

    @Test func aSumInATextFieldStaysWhole() async throws {
        #expect(try await keys(try await actions("type \"47 × 12 =\" @e3\n"), focused: "e3") == ["47 × 12 ="])
        let note = [PlannerTestFixtures.element("e1", role: .textArea, focused: true)]
        #expect(try await keys(try await actions("type \"47*12=\"\n", elements: note), elements: note) == ["47*12="])
    }

    @Test func aSumTypedAfterOpeningAnAppFollowsTheFocusOfThatApp() async throws {
        let note = [PlannerTestFixtures.element("e1", role: .textArea, focused: true)]
        let steps = try await actions("open \"Calculator\"\ntype \"8*7\"\n", elements: note)
        #expect(steps.count == 2)
        #expect(try await keys(steps) == ["8", "*", "7"])
    }

    // MARK: One key per line

    /// The keys that reach the calculator for a sum pressed one key at a time, by the keyboard or as text.
    private func pressed(_ lines: [String], in app: AppRef = AppRef(bundleID: "com.apple.calculator", name: "Calculadora", pid: 9)) async throws
        -> (actions: [Action], unread: Int) {
        var screen = PlannerTestFixtures.snapshot(elements: Self.calculator)
        screen.app = app
        let steps = try await PlannerTestFixtures.collect(StreamingPlanParser().parse(
            PlannerTestFixtures.throwingGenerationStream([.textDelta(lines.map { "press \($0)\n" }.joined())]), snapshot: screen))
        return (PlannerTestFixtures.actions(from: steps).map(\.action), PlannerTestFixtures.lineErrors(from: steps).count)
    }

    @Test("Each sign of a sum, by all the names it is given", arguments: [
        ("+", ["+", "plus", "add", "PLUS", "\"+\""]), ("-", ["-", "−", "–", "minus", "subtract", "minus sign"]),
        ("*", ["*", "×", "times", "multiply", "asterisk", "star", "\"*\""]), ("/", ["/", "÷", "slash", "divide", "divided by", "division"]),
    ])
    func aSignOnTheCalculator(_ sign: String, _ names: [String]) async throws {
        for name in names {
            let (actions, unread) = try await pressed(["1", "2", name, "8", "equal"])
            #expect(unread == 0, "press \(name)")
            #expect(actions == [Action(line: "press 1"), Action(line: "press 2"), .typeText(text: sign, into: nil), Action(line: "press 8"), Action(line: "press equal")], "press \(name)")
        }
    }

    @Test func theEqualSignIsAKeyByAnyName() async throws {
        for name in ["=", "equal", "equals", "equal sign"] { #expect(try await pressed([name]).actions == [Action(line: "press equal")], "press \(name)") }
    }

    /// On Windows a calculator is told by its program.
    @Test func theSignsCountOnAWindowsCalculatorToo() async throws {
        let app = AppRef(bundleID: #"C:\Program Files\WindowsApps\Microsoft.WindowsCalculator\CalculatorApp.exe"#, name: "Calculadora", pid: 9)
        #expect(try await pressed(["*"], in: app).actions == [.typeText(text: "*", into: nil)])
    }

    @Test("Anywhere else a sign over a digit is still no key, and the others are the ones they were", arguments: [
        ("*", nil), ("times", nil), ("÷", nil), ("/", "press slash"), ("-", "press minus"), ("+", "press shift+equal"),
    ])
    func aSignSomewhereElse(_ name: String, _ line: String?) async throws {
        let (actions, unread) = try await pressed([name], in: Self.app)
        #expect(actions == [line.flatMap { Action(line: $0) }].compactMap { $0 })
        #expect(unread == (line == nil ? 1 : 0))
    }

    @Test("A shortcut of the calculator, or two keys in a line, is none of the signs", arguments: ["cmd+-", "cmd+*", "* 8", "shift+*", "#"])
    func notASignAlone(_ name: String) async throws {
        #expect(try await pressed([name]).actions.contains { if case .typeText = $0 { true } else { false } } == false)
    }

    @Test(arguments: ["4111 1111 1111 1111", "11 98888-0000", "senha123", "2026", "R$ 5=", "+"])
    func otherTextKeepsEveryCharacter(_ text: String) async throws {
        let steps = try await actions("type \"\(text)\"\n")
        #expect(steps.map(\.action) == [.typeText(text: text, into: nil)])
        #expect(try await keys(steps).joined() == text)
    }
}
