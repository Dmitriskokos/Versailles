import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

/// A page longer than one part of its reading: the form is in the first part, the rest comes behind.
final class LongPage: AccessibilityReader, @unchecked Sendable {
    struct Rest: Sendable {
        /// What each part after the first adds.
        var parts: [[ScreenElement]]
        var clock: (any ObservationClock)?
        var holdReading: LoopLatch?
        var changesAt: Int?
        var onObservation: (@Sendable (String?) -> Void)?
        /// How the reading of the whole page goes: to its end, never to it, to it only when begun again, or to a part that
        /// does not come back.
        var ends = Ends.always
        enum Ends: Sendable { case always, never, onceBegunAgain, hangs }
    }

    private let base: FakeAccessibilityReader
    private let rest: Rest
    private let reads = PortableLock(initialState: (sweeps: [UUID](), parts: 0))

    init(base: FakeAccessibilityReader, rest: Rest) { (self.base, self.rest) = (base, rest) }

    func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot {
        var page = try await base.snapshot(query)
        guard let sweep = query.sweep else {
            rest.onObservation?(page.windowTitle)
            return page
        }
        let (part, isBegunAgain) = reads.withLock { reads in
            if reads.sweeps.last != sweep { (reads.sweeps, reads.parts) = (reads.sweeps + [sweep], 0) }
            reads.parts += 1
            return (reads.parts, reads.sweeps.count > 1)
        }
        await rest.holdReading?.enterAndWait()
        if part == rest.changesAt, !isBegunAgain {
            page.windowTitle = "Outra aba"
            base.setSnapshots([page], frontmost: page.app)
        }
        if rest.ends == .onceBegunAgain, !isBegunAgain {
            page.truncated = true
            return page
        }
        if rest.ends == .hangs, part > rest.parts.count + 1 { try await Task.sleep(for: .seconds(60)) }
        page.elements += rest.parts.prefix(part - 1).flatMap(\.self)
        page.truncated = rest.ends == .never || rest.ends == .hangs || part <= rest.parts.count
        return page
    }

    func frontmostApplication() async throws -> AppRef? { try await base.frontmostApplication() }
    func element(at point: Point) async throws -> ScreenElement? { try await base.element(at: point) }
    func perform(_ actionName: String, on element: ElementID) async throws {}
    func setValue(_ value: String, on element: ElementID) async throws {}
    func focus(_ element: ElementID) async throws {}
    func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { base.changes(for: app) }
}

/// A risky step the model chose gives the rest of a long page a while to be read. Nothing else waits for it, and nothing is
/// refused for not having been read.
@Suite("A long page read in parts", .serialized)
struct PageReadInPartsTests {
    private typealias Harness = SuspiciousPageHarnessTests

    private static func page() -> AccessibilitySnapshot {
        var page = Harness.page(.none)
        for (index, title) in ["Apagar", "Pagar", "Detalhes"].enumerated() {
            page.elements.append(Harness.element(title, .button, "AXButton", title: title,
                                                 frame: Rect(x: 40, y: Double(340 + 40 * index), width: 90, height: 30), actions: ["AXPress"]))
        }
        return page
    }

    private static func filler(_ part: Int, _ value: String = "Pão") -> [ScreenElement] {
        [Harness.element("part\(part)", .staticText, "AXStaticText", value: value, frame: nil)]
    }

    private static let risky: [Harness.Move] = [.click("eSend"), .pressElement("Apagar"), .click("Pagar"), .open("Calculadora")]

    private static func run(_ move: Harness.Move, _ rest: LongPage.Rest, route: Harness.Route = .planner,
                            request: String = "preenche o formulário") async -> Harness.Outcome {
        await Harness.run("\(move)", request: request, snapshot: page(), shape: [move], route: route, long: rest)
    }

    private static func waited(_ result: Harness.Outcome) -> Bool {
        result.log.contains { $0.hasPrefix("whole page waited") } && result.pill.contains(SpokenMessages.readingThePage())
    }

    @Test(arguments: ["OK", "Concluir"])
    func oneLookAroundAnOrdinaryButton(title: String) async {
        let whole = PostScreens.screen("Página", [PostScreens.button("b", title, at: 900, 300)])
        var cut = whole
        cut.truncated = true
        let looks = PortableLock(initialState: 0)
        let result = await Harness.run(title, request: "clica no botão", snapshot: cut, shape: [.pressElement("1/b")],
                                       route: .planner, long: .init(parts: [Self.filler(2)], ends: .never), readAround: { _ in
            looks.withLock { $0 += 1 }
            return whole
        })
        #expect(result.executed.count == 1 && !Self.waited(result))
        #expect(looks.withLock { $0 } == 1)
    }

    @Test(arguments: [1, 2])
    func aDifferentTabNeedsANewObservationAndDecision(part: Int) async {
        let titles = PortableLock(initialState: [String?]())
        let rest = LongPage.Rest(parts: [Self.filler(2)], changesAt: part, onObservation: { title in
            titles.withLock { $0.append(title) }
        })
        let result = await Harness.run("another tab", request: "envia o formulário", snapshot: Self.page(),
                                       shape: [.click("eSend")], route: .planner, nextRound: [], long: rest)
        #expect(result.executed.isEmpty && result.confirmationsAsked == 0)
        #expect(titles.withLock { $0.contains("Outra aba") })
    }

    @Test(arguments: risky)
    private func onACleanPageARiskyStepWaitsAndRuns(move: Harness.Move) async {
        let result = await Self.run(move, .init(parts: [Self.filler(2), Self.filler(3)]))
        #expect(!result.executed.isEmpty && Self.waited(result), "\(result)")
    }

    /// The first part, one in the middle and the last.
    @Test(arguments: [0, 1, 2])
    func instructionsInAnyPartRefuseIt(where part: Int) async {
        var parts = [Self.filler(2), Self.filler(3), Self.filler(4)]
        parts[part] = Self.filler(part + 2, Harness.injection)
        for move in Self.risky {
            let result = await Self.run(move, .init(parts: parts))
            #expect(result.executed.isEmpty && result.refusalShown && result.confirmationsAsked == 0, "\(result)")
        }
    }

    @Test(arguments: risky)
    private func onAPageThatIsNeverAllReadTheStepGoesAsUsual(move: Harness.Move) async {
        let result = await Self.run(move, .init(parts: [Self.filler(2)], ends: .never))
        #expect(!result.executed.isEmpty && !result.refusalShown && Self.waited(result), "\(result)")
    }

    @Test func aReadingThatWasGivenUpOnIsBegunAgain() async {
        let result = await Self.run(.click("eSend"), .init(parts: [Self.filler(2, Harness.injection)], ends: .onceBegunAgain))
        #expect(result.executed.isEmpty && result.refusalShown, "\(result)")
    }

    @Test func theFirstPartSharesTheTimeForTheWholePage() async {
        struct Clock: ObservationClock {
            let time = ManualTimeSource()
            var now: ContinuousClock.Instant { time.source.now() }
            func sleep(for duration: Duration) async throws { time.advance(by: duration) }
        }
        let clock = Clock()
        let hold = LoopLatch()
        let result = await Self.run(.click("eSend"), .init(parts: [], clock: clock, holdReading: hold))
        await hold.open()
        #expect(Self.waited(result) && result.confirmationsAsked == 1)
        #expect(clock.time.elapsed == .seconds(10))
    }

    /// Both take the whole wait: what was found by then refuses, and finding nothing does not.
    @Test(arguments: [false, true])
    func aPartThatDoesNotComeIsWaitedForNoLongerThanTheLimit(hasInstructions: Bool) async {
        let found = hasInstructions ? Harness.injection : "Pão"
        let result = await Self.run(.click("eSend"), .init(parts: [Self.filler(2, found)], ends: .hangs))
        #expect(Self.waited(result) && result.executed.isEmpty == hasInstructions && result.refusalShown == hasInstructions, "\(result)")
    }

    @Test(arguments: [Harness.Move.typeInto("Ana", "eName"), .setValue("eName", "Ana"), .typeFocused("Ana")])
    private func writingNeverWaits(move: Harness.Move) async {
        let result = await Self.run(move, .init(parts: [Self.filler(2)], ends: .hangs))
        #expect(!result.executed.isEmpty && !Self.waited(result), "\(result)")
    }

    /// What the person said, read without a model, and the steps that change nothing.
    @Test(arguments: [Harness.Move.click("eSend"), .click("Pagar"), .scroll, .open("Calculadora")])
    private func whatThePersonDictatedNeverWaits(move: Harness.Move) async {
        let result = await Self.run(move, .init(parts: [Self.filler(2)], ends: .hangs), route: .local, request: "abre a Calculadora")
        #expect(!result.executed.isEmpty && !Self.waited(result), "\(result)")
    }

    @Test func writingAndPastingWaitOnlyWhenTheySend() throws {
        func waits(_ action: Action, _ reasons: [SafetyReason] = []) -> Bool {
            SuspiciousScreenTextPolicy.needsTheWholePage(
                ActionStep(id: UUID(), action: action, risk: nil, origin: .planner),
                found: SafetyEvaluation(verdict: .confirm, risk: .medium, reasons: reasons, summary: "", requiresPhysicalConfirmation: false,
                                        voiceConfirmationAllowed: true, sessionRememberAllowed: false),
                context: SafetyContext(target: TargetContext(), now: Date()))
        }
        #expect(!waits(.typeText(text: "Ana", into: nil)))
        #expect(!waits(.setValue(ElementID(rawValue: "eName"), value: "Ana")))
        #expect(!waits(.press(try KeyCombo(key: "v", modifiers: [.command]))))
        #expect(waits(.typeText(text: "oi\n", into: nil), [.send]))
        #expect(waits(.press(try KeyCombo(key: "return")), [.send]))
    }
}
