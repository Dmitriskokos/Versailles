import Foundation
import Testing
@testable import VersaillesCore
@testable import VersaillesRuntime

@Suite("Several sums on the calculator, made up by the app and typed one after the other")
struct SeveralSumsTests {
    // MARK: The request

    @Test(arguments: [
        ("abre a calculadora e faz várias contas o mais rápido que puder", 8), ("Abre a Calculadora e faça um monte de contas.", 8),
        ("abra a calculadora, faz algumas contas bem rápido", 8), ("faz várias contas na calculadora o mais rápido possível", 8),
        ("abre a calculadora e faz 5 contas", 5), ("abre a calculadora e faz cinco contas diferentes", 5), ("abre a calculadora e faz umas 12 contas", 12),
        ("open the calculator and do a bunch of calculations as rapidly as you can", 8), ("open Calculator and do several random calculations", 8),
        ("do ten sums on the calculator as fast as possible", 10), ("please open the calculator and do 3 calculations", 3),
        ("abre o app calculadora e faz um monte de contas", 8), ("open the calculator app and do a bunch of calculations", 8),
    ])
    func named(_ said: String, _ count: Int) {
        let request = SeveralSums.read(said)
        #expect(request?.count == count)
        #expect(request?.appName != nil)
        #expect(CalculatorRequest.read(said, locale: "pt-BR") == nil)
    }

    @Test(arguments: [
        ("faz um monte de contas", 8), ("faz várias contas o mais rápido que puder", 8), ("faz 5 contas", 5), ("Faz umas contas.", 8),
        ("e faz um monte de contas o mais rápido que você conseguir", 8), ("e depois faz várias contas", 8), ("agora calcula algumas contas", 8),
        ("do a bunch of calculations", 8), ("and do several sums as fast as you can", 8), ("and, do a bunch of calculations as rapidly as you can.", 8),
        ("then do 3 calculations", 3),
    ])
    func unnamed(_ said: String, _ count: Int) {
        let request = SeveralSums.read(said)
        #expect(request?.count == count)
        #expect(request != nil && request?.appName == nil)
    }

    /// "Contas" are bills and accounts too, and the sums of a sheet are the ones that are there.
    static let notMadeUp = [
        "faz as contas", "faz a conta", "faz minhas contas", "faz as minhas contas", "minhas contas", "as contas da planilha",
        "faz as contas da planilha", "faz essas contas", "faz as contas do mês", "faz as contas de casa", "paga as contas", "paga várias contas",
        "faz várias contas de luz", "faz um monte de contas a pagar", "faz o pagamento das contas", "lança várias contas", "soma as contas",
        "faz várias contas de usuário", "faz 3 contas no Gmail", "cria várias contas", "faz algumas contas para os novos funcionários",
        "faz várias contas na planilha", "faz várias contas com esses valores", "faz umas contas pra mim do que eu gastei",
        "fecha as contas", "quais contas vencem hoje", "não faz várias contas", "faz várias contas e me diz os resultados",
        "faz 12 vezes 8 e depois 30 mais 5", "faz 2 contas: 12 vezes 8 e 30 mais 5", "faz 1 conta", "faz 13 contas", "faz mil contas", "faz várias coisas",
        "do the math on this", "do my calculations", "do the calculations", "do these sums", "do the sums in column B", "pay the bills",
        "pay several bills", "do a bunch of bills", "do my accounts", "make several accounts", "create a few user accounts",
        "do the books", "do several calculations in the spreadsheet", "make a few calculations for the budget", "don't do several calculations",
        "do a bunch of calculations and copy the last one", "do 12 times 8 and then 30 plus 5", "do a bunch of things",
    ]

    @Test("Never made up", arguments: notMadeUp + [
        "faz a conta na calculadora", "abre a calculadora", "abre a calculadora e faz as contas", "abre a calculadora e faz minhas contas",
        "abre a calculadora e faz 12 vezes 8", "abre as Notas e faz várias contas", "abre a calculadora e faz várias contas de luz",
        "abre a calculadora e faz 13 contas", "não abre a calculadora e faz várias contas", "open Notes and do several calculations",
        "open the calculator and do my calculations",
    ])
    func leftAlone(_ said: String) { #expect(SeveralSums.read(said) == nil) }

    // MARK: The sums made up

    @Test("300 lists: two whole numbers and a sign, whole results above zero, none twice nor already shown")
    func manyLists() throws {
        var random = Seeded(state: 26)
        var signs: Set<Character> = []
        for list in 0..<300 {
            let count = 2 + list % 11
            // What a display may hold when the sums begin.
            let shown = "\(1 + list % 200)"
            let sums = SeveralSums.draw(count, using: &random) { $0.contains(shown) }
            try #require(sums.count == count)
            var results: Set<Int> = [], ofThisList: Set<Character> = []
            for sum in sums {
                let parts = try #require(sum.keys.wholeMatch(of: /(\d{1,4})([-+*\/])(\d{1,4})=/))
                let a = try #require(Int(parts.1)), b = try #require(Int(parts.3)), sign = try #require(parts.2.first)
                let result: Int
                switch sign {
                case "+": result = a + b
                case "-": result = a - b
                case "*": result = a * b
                default:
                    try #require(b != 0 && a % b == 0, "\(sum.keys)")
                    result = a / b
                }
                try #require(result > 0, "\(sum.keys)")
                try #require(results.insert(result).inserted, "twice in one list: \(sums.map(\.keys))")
                try #require(sum.results == SeenDone.written(Decimal(result)))
                try #require("\(result)" != shown)
                ofThisList.insert(sign)
            }
            // Mixed: no sign comes back before the others came.
            try #require(ofThisList.count == min(count, 4), "\(sums.map(\.keys))")
            signs.formUnion(ofThisList)
        }
        #expect(signs == ["+", "-", "*", "/"])
    }

    @Test("The same draw gives the same sums, and nothing is asked of a screen that shows them all")
    func repeatable() {
        var one = Seeded(state: 7), two = Seeded(state: 7), three = Seeded(state: 7)
        let first = SeveralSums.draw(8, using: &one)
        #expect(SeveralSums.draw(8, using: &two) == first)
        #expect(SeveralSums.draw(8, using: &three, isShown: { _ in true }).isEmpty, "and it ends")
    }

    // MARK: The whole turn

    static let portuguese = "abre a calculadora e faz várias contas o mais rápido que puder"
    static let english = "open the calculator and do a bunch of calculations as rapidly as you can"
    static let calculator = MacInFront.apps[1]

    /// The display works each sum out. It stops at what it shows after `stuckAfter` of them.
    private static func display(stuckAfter: Int = .max) -> @Sendable (AppRef, [Action]) -> AccessibilitySnapshot {
        { app, done in
            guard app == calculator else { return MacInFront.editor(app, done) }
            let typed = done.compactMap { if case let .typeText(text, _) = $0 { text } else { nil } }.prefix(stuckAfter)
            let shown = typed.last.flatMap { SpokenArithmetic.answer("calcula " + $0.dropLast(), locale: "pt-BR") }.map { "\($0.value.value)" } ?? "0"
            return MacInFront.calculator(app, [], result: "", before: shown)
        }
    }

    /// The real one, which sees every step.
    private static func gate() -> FakeStepGate {
        let gate = SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore(), system: .mac)
        return FakeStepGate { await gate.evaluate(step: $0, context: $1) }
    }

    /// `count` sums were typed, each with a result of its own.
    private static func expectSums(_ run: MacInFront.Run, _ count: Int, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(run.typed.count == count, "\(run.typed) \(run.log)", sourceLocation: sourceLocation)
        let results = run.typed.compactMap { SpokenArithmetic.answer("calcula " + $0.dropLast(), locale: "pt-BR")?.value.value }
        #expect(Set(results).count == count && results.allSatisfy { $0 > 0 }, "\(run.typed)", sourceLocation: sourceLocation)
        #expect(run.calls == 0, "\(run.log)", sourceLocation: sourceLocation)
        #expect(run.errors.isEmpty, "\(run.errors)", sourceLocation: sourceLocation)
    }

    @Test("The calculator named: eight sums, no call and no click", arguments: [portuguese, english])
    func opensAndTypes(_ request: String) async {
        let gate = Self.gate()
        let run = await MacInFront(answers: ["done"], show: Self.display(), gate: gate).run(request)
        #expect(run.verbs == ["open", "press"] + Array(repeating: "type", count: 8))
        Self.expectSums(run, 8)
        #expect(await gate.evaluatedSteps.count == 10, "each one is judged")
        #expect(await gate.evaluatedSteps.suffix(8).allSatisfy { $0.origin == .planner })
    }

    /// The video's request, cut by the reader of speech the app uses: each window goes to its side while the rest is said.
    @Test("The windows placed while it was said, and the sums after them", arguments: [
        ("pt-BR", "abre o meu terminal na direita e depois abre o app calculadora na esquerda e faz um monte de contas o mais rápido que você conseguir"),
        ("en-US", "open my terminal on the right and then open the calculator app on the left and do a bunch of calculations as rapidly as you can"),
    ])
    func theWholeRequest(_ locale: String, _ sentence: String) async throws {
        var live = LiveSpeechCoordinator(fastPath: FastPathEngine(appResolver: MacInFront.catalog, system: .mac), applicationNames: { MacInFront.apps.map(\.name) })
        var speech = LoopTestFixtures.transcript(sentence, isFinal: false, locale: locale)
        speech.origin = .shortcut
        let windows = live.atRest(speech).compactMap { if case let .immediate(order) = $0.kind { order } else { nil } }
        try #require(windows.count == 2)
        speech.isFinal = true
        guard case let .finalTurn(rest)? = live.ingest(speech).last?.kind else { Issue.record("no rest"); return }
        var mac = MacInFront(answers: ["done"], show: Self.display(), gate: Self.gate())
        (mac.spoken, mac.citesApps) = (windows, true)
        let run = await mac.run(rest.text)
        #expect(run.verbs == ["open", "press", "open", "press", "press"] + Array(repeating: "type", count: 8), "\(rest.text) \(run.log)")
        Self.expectSums(run, 8)
    }

    @Test("Not named, with the calculator in front: nothing is opened", arguments: [("faz 5 contas", 5), ("faz um monte de contas", 8), ("do 3 calculations", 3)])
    func inFront(_ request: String, _ count: Int) async {
        var mac = MacInFront(answers: ["done"], show: Self.display(), gate: Self.gate())
        mac.front = Self.calculator
        let run = await mac.run(request)
        #expect(run.verbs == ["press"] + Array(repeating: "type", count: count))
        Self.expectSums(run, count)
    }

    @Test("Opened by the same speech and not yet in front: it is brought there first")
    func stillComing() async {
        let show = Self.display()
        var mac = MacInFront(answers: ["done"], show: { app, done in
            done.filter { if case .openApplication = $0 { true } else { false } }.count < 2 ? MacInFront.editor(MacInFront.mail, done) : show(app, done)
        })
        var opening = LoopTestFixtures.asked("abre a Calculadora")
        opening.providerID = LiveSpeechCoordinator.clauseProviderID
        mac.spoken = [opening]
        let run = await mac.run("e faz 5 contas")
        #expect(run.verbs == ["open", "open", "press"] + Array(repeating: "type", count: 5), "\(run.log)")
        Self.expectSums(run, 5)
    }

    @Test("Another app opened last by the same speech: the calculator in front is not the one meant")
    func anotherOpenedLast() async {
        var mac = MacInFront(answers: ["done"], show: { app, done in
            MacInFront.calculator(app == MacInFront.mail ? app : Self.calculator, [], result: "")
        })
        var opening = LoopTestFixtures.asked("abre as Notas")
        opening.providerID = LiveSpeechCoordinator.clauseProviderID
        mac.spoken = [opening]
        let run = await mac.run("e faz 5 contas")
        #expect(run.typed.isEmpty)
        #expect(run.calls >= 1)
    }

    @Test("With no calculator there, the request goes to the model as before", arguments: ["faz um monte de contas", "do a bunch of calculations"])
    func noCalculator(_ request: String) async {
        let run = await MacInFront(answers: ["done"]).run(request)
        #expect(run.typed.isEmpty)
        #expect(run.calls == 1)
    }

    @Test("Bills, accounts, sheets and sums said go to the model even with the calculator in front", arguments: [
        "faz as contas", "minhas contas", "faz as contas da planilha", "paga as contas", "faz várias contas de usuário", "faz várias contas de luz",
        "do the math on this", "pay the bills", "make several accounts", "do the sums in column B",
    ])
    func theirs(_ request: String) async {
        var mac = MacInFront(answers: ["done"], show: Self.display())
        mac.front = Self.calculator
        let run = await mac.run(request)
        #expect(run.typed.isEmpty, "\(run.typed)")
        #expect(!run.log.contains { $0.contains("sums typed") })
    }

    @Test("The display stands still: the next sum is not typed, and the model goes on from there", arguments: [0, 2])
    func theDisplayStandsStill(_ worked: Int) async {
        let run = await MacInFront(answers: ["done"], show: Self.display(stuckAfter: worked)).run(Self.portuguese)
        #expect(run.typed.count == worked + 1)
        #expect(run.calls == 1, "\(run.log)")
        #expect(run.log.contains { $0.contains("last result on the display=no") })
    }

    @Test("The person goes to another application: nothing is typed there, and no model is asked", arguments: [0, 1])
    func theyLeft(_ typed: Int) async {
        let show = Self.display(), looks = Box(0)
        let run = await MacInFront(answers: ["done"], show: { app, done in
            let sums = done.filter { if case .typeText = $0 { true } else { false } }
            guard sums.count == typed, done.count > 1 else { return show(app, done) }
            looks.value += 1
            // The result of the one typed came up before they left.
            return typed > 0 && looks.value == 1 ? show(app, done) : MacInFront.editor(MacInFront.mail, done)
        }, readsBack: false).run(Self.portuguese)
        #expect(run.typed.count == typed)
        #expect(run.calls == 0)
    }

    @Test("Stopped in the middle of the typing: nothing more is typed, and nobody is asked")
    func stoppedWhileTyping() async {
        var mac = MacInFront(answers: ["done"], show: Self.display())
        let typed = Box(0)
        mac.during = { action, session in
            guard case .typeText = action else { return }
            typed.value += 1
            guard typed.value == 2 else { return }
            Task { await session.interrupt(source: .voice) }
            while !Task.isCancelled { await Task.yield() }
        }
        let run = await mac.run(Self.portuguese)
        #expect(run.typed.count == 2)
        #expect(run.calls == 0)
    }

    @Test("Nothing is paid for while it is still being said", arguments: [true, false])
    func noDraft(_ inFront: Bool) async throws {
        let writer = ScriptedAnswers(["done"])
        let engine = TurnRouterEngine(fastPath: FastPathEngine(appResolver: MacInFront.catalog, system: .mac), generator: writer)
        var partial = LoopTestFixtures.asked("faz um monte de contas")
        (partial.isFinal, partial.endsSegment) = (false, true)
        let screen = inFront ? MacInFront.calculator(Self.calculator, [], result: "") : MacInFront.editor(MacInFront.mail, [])
        let context = RoutingContext(snapshot: screen, sessionOpen: true)
        _ = await engine.speculate(transcript: partial, context: context)
        #expect(await waitUntil(timeout: .seconds(1)) { writer.calls > 0 } == !inFront)
        #expect(InvokedRouter(engine: engine, agent: .withoutProcessID, isOfOnePress: false, log: { _ in })
            .needsNoModel(LoopTestFixtures.asked("faz um monte de contas"), on: screen, context: context) == inFront)
    }
}

/// SplitMix64: the same draw for the same seed.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
