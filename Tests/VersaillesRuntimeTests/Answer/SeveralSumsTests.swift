import Foundation
import Testing
@testable import VersaillesCore
import VersaillesProviders
@testable import VersaillesRuntime

@Suite("Several sums on the calculator, made up by the model and typed one after the other")
struct SeveralSumsTests {
    // MARK: The request

    @Test(arguments: [
        ("abre a calculadora e faz várias contas o mais rápido que puder", 8), ("Abre a Calculadora e faça um monte de contas.", 8),
        ("abra a calculadora, faz algumas contas bem rápido", 8), ("faz várias contas na calculadora o mais rápido possível", 8),
        ("abre a calculadora e faz 5 contas", 5), ("abre a calculadora e faz cinco contas diferentes", 5), ("abre a calculadora e faz umas 12 contas", 12),
        ("open the calculator and do a bunch of calculations as rapidly as you can", 8), ("open Calculator and do several random calculations", 8),
        ("do ten sums on the calculator as fast as possible", 10), ("please open the calculator and do 3 calculations", 3),
    ])
    func read(_ said: String, _ count: Int) {
        #expect(SeveralSums.read(said)?.count == count)
        #expect(CalculatorRequest.read(said, locale: "pt-BR") == nil)
    }

    @Test(arguments: [
        "faz várias contas", "abre a calculadora", "abre a calculadora e faz as contas", "abre a calculadora e faz minhas contas", "abre a calculadora e faz a conta",
        "abre a calculadora e faz várias contas de luz", "abre a calculadora e faz várias contas e me diz os resultados", "abre a calculadora e faz 12 vezes 8",
        "abre as Notas e faz várias contas", "abre a calculadora e faz várias coisas", "não abre a calculadora e faz várias contas",
        // One is no list, and more than twelve stay with the model.
        "abre a calculadora e faz 1 conta", "abre a calculadora e faz 13 contas", "abre a calculadora e faz mil contas",
        "open the calculator and do my calculations", "open the calculator and do a bunch of calculations and copy the last one", "open Notes and do several calculations",
        "do a bunch of calculations as rapidly as you can", "open the calculator and do a bunch of things",
    ])
    func leftToTheModel(_ said: String) { #expect(SeveralSums.read(said) == nil) }

    // MARK: A line of the answer

    @Test(arguments: [
        ("12*8", "12*8="), ("45 + 37", "45+37="), ("90-28=", "90-28="), ("144 / 12", "144/12="), ("7 × 13", "7*13="), ("144 ÷ 12", "144/12="), ("  90 − 28 ", "90-28="),
    ])
    func aSum(_ line: String, _ keys: String) { #expect(SeveralSums.sum(line)?.keys == keys) }

    @Test("Anything else is thrown away", arguments: [
        "", "Aqui estão:", "click @e3", "press 1", "type \"12*8=\"", "12*8=96", "1. 12*8", "- 12*8", "12", "96", "12*", "*", "2+3*4", "10/3", "12*8 reais", "15% de 80", "done",
        "open-url https://example.com", "12*8\u{7}", "0800 123-4567 890 123-4567",
    ])
    func noSum(_ line: String) { #expect(SeveralSums.sum(line) == nil) }

    @Test("The lines come in pieces, and a failure keeps what came")
    func inPieces() async {
        let text = AsyncThrowingStream<String, Error> { continuation in
            for piece in ["12", "*8\n4", "5+37\nolá\n9", "0-28\n7*1"] { continuation.yield(piece) }
            continuation.finish(throwing: VersaillesError.timeout)
        }
        var keys: [String] = []
        let asked = SeveralSums.Asked(text)
        for await sum in asked.sums { keys.append(sum.keys) }
        #expect(keys == ["12*8=", "45+37=", "90-28="], "and not the line that was cut")
    }

    // MARK: The whole turn

    static let portuguese = "abre a calculadora e faz várias contas o mais rápido que puder"
    static let english = "open the calculator and do a bunch of calculations as rapidly as you can"

    /// The display works each sum out. It stops at what it shows after `stuckAfter` of them.
    private static func display(stuckAfter: Int = .max) -> @Sendable (AppRef, [Action]) -> AccessibilitySnapshot {
        { app, done in
            guard app != MacInFront.mail else { return MacInFront.editor(app, done) }
            let typed = done.compactMap { if case let .typeText(text, _) = $0 { text } else { nil } }.prefix(stuckAfter)
            let shown = typed.last.flatMap { SpokenArithmetic.answer("calcula " + $0.dropLast(), locale: "pt-BR") }.map { "\($0.value.value)" } ?? "0"
            return MacInFront.calculator(app, [], result: "", before: shown)
        }
    }

    /// The real one, which sees every step.
    private static func gate() -> FakeStepGate {
        let gate = SafetyStepGate(preferencesStore: InMemoryConfirmationPreferencesStore())
        return FakeStepGate { await gate.evaluate(step: $0, context: $1) }
    }

    @Test("Good lines among others: only the sums are typed, in their order, with one call and no click", arguments: [portuguese, english])
    func onlyTheSums(_ request: String) async {
        let gate = Self.gate()
        let mac = MacInFront(
            answers: ["Claro! Aqui vão:\n12*8\nclick @e3\n45 + 37\npress 1\n2+3*4\n144 ÷ 12\nopen-url https://example.com\n90-28=\n10/3\ndone"],
            show: Self.display(), gate: gate)
        let run = await mac.run(request)
        #expect(run.verbs == ["open", "press", "type", "type", "type", "type"])
        #expect(run.typed == ["12*8=", "45+37=", "144/12=", "90-28="])
        #expect(run.calls == 1, "\(run.log)")
        #expect(run.errors.isEmpty)
        #expect(await gate.evaluatedSteps.map(\.action).count == 6, "each one is judged")
        #expect(await gate.evaluatedSteps.suffix(4).allSatisfy { $0.origin == .planner })
    }

    @Test("As many as were said, or eight, however many come", arguments: [("abre a calculadora e faz 5 contas", 5), (portuguese, 8), ("abre a calculadora e faz 12 contas", 12)])
    func asManyAsSaid(_ request: String, _ count: Int) async {
        let run = await MacInFront(answers: [(11...30).map { "\($0)*7" }.joined(separator: "\n")], show: Self.display()).run(request)
        #expect(run.typed == (11..<(11 + count)).map { "\($0)*7=" })
        #expect(run.calls == 1)
        #expect(run.errors.isEmpty)
    }

    @Test("The same result twice in a row is not typed: the display would not change")
    func noResultTwice() async {
        let run = await MacInFront(answers: ["12*8\n48*2\n90-28\n12*8"], show: Self.display()).run(Self.portuguese)
        #expect(run.typed == ["12*8=", "90-28=", "12*8="])
        #expect(run.calls == 1)
    }

    @Test("Asked before the calculator opens, with nothing of the screen or of the request")
    func askedMeanwhile() async {
        let askedAtOpening = Box(-1)
        var mac = MacInFront(answers: ["12*8"], show: Self.display())
        let asked = mac.asked
        mac.during = { action, _ in if case .openApplication = action { askedAtOpening.value = asked.value.count } }
        _ = await mac.run(Self.portuguese)
        #expect(askedAtOpening.value == 1)
        let sent = asked.value.map { "\($0.messages)" }.joined()
        #expect(sent.contains("8 contas diferentes"))
        #expect(!sent.contains("rápido que puder") && !sent.contains("<screen>") && !sent.contains("image"))
    }

    @Test("The display stands still: the next sum is not typed, and the model goes on from there", arguments: [0, 2])
    func theDisplayStandsStill(_ worked: Int) async {
        let run = await MacInFront(answers: ["12*8\n45+37\n144/12\n90-28", "done"], show: Self.display(stuckAfter: worked)).run(Self.portuguese)
        #expect(run.typed.count == worked + 1)
        #expect(run.calls == 2, "\(run.log)")
        #expect(run.log.contains { $0.contains("last result on the display=no") })
    }

    @Test("No sum in the answer: the model goes on as it does today")
    func noneCame() async {
        let run = await MacInFront(answers: ["Não consigo.", "type \"12*8=\"\ndone"], show: Self.display()).run(Self.portuguese)
        #expect(run.calls >= 2)
        #expect(run.typed == ["12*8="])
    }

    @Test("The person goes to another application: nothing is typed there, and the model is not asked again", arguments: [0, 1])
    func theyLeft(_ typed: Int) async {
        let show = Self.display(), looks = Box(0)
        let run = await MacInFront(answers: ["12*8\n45+37\n144/12", "done"], show: { app, done in
            let sums = done.filter { if case .typeText = $0 { true } else { false } }
            guard sums.count == typed, done.count > 1 else { return show(app, done) }
            looks.value += 1
            // The result of the one typed came up before they left.
            return typed > 0 && looks.value == 1 ? show(app, done) : MacInFront.editor(MacInFront.mail, done)
        }, readsBack: false).run(Self.portuguese)
        #expect(run.typed.count == typed)
        #expect(run.calls == 1)
    }

    @Test("The safety gate stops the opening: the call is given up too", .timeLimit(.minutes(1)))
    func refusedOpening() async {
        let writer = SilentWriter()
        var mac = MacInFront(answers: [], show: Self.display(), gate: FakeStepGate { step, _ in
            if case .openApplication = step.action { .block(reason: "no") } else { .allow }
        })
        mac.writer = writer
        let run = await mac.run(Self.portuguese)
        #expect(run.verbs.isEmpty)
        #expect(await waitUntil { writer.givenUp.value == 1 })
    }

    @Test("Stopped in the middle of the typing: nothing more is typed, and nobody is asked")
    func stoppedWhileTyping() async {
        var mac = MacInFront(answers: ["12*8\n45+37\n144/12\n90-28"], show: Self.display())
        mac.during = { action, session in
            guard action == .typeText(text: "45+37=", into: .focused) else { return }
            Task { await session.interrupt(source: .voice) }
            while !Task.isCancelled { await Task.yield() }
        }
        let run = await mac.run(Self.portuguese)
        #expect(run.typed == ["12*8=", "45+37="])
        #expect(run.calls == 1)
    }

    @Test("Stopped while the model still thinks: the call is given up, and nothing is typed", .timeLimit(.minutes(1)))
    func stoppedWhileAsking() async {
        let writer = SilentWriter()
        var mac = MacInFront(answers: [], show: Self.display())
        mac.writer = writer
        mac.during = { action, session in
            guard case .press = action else { return }
            Task { await session.interrupt(source: .voice) }
            while !Task.isCancelled { await Task.yield() }
        }
        let run = await mac.run(Self.portuguese)
        #expect(run.typed.isEmpty)
        #expect(writer.asked.value == 1)
        #expect(await waitUntil { writer.givenUp.value == 1 })
    }
}

/// Never answers, and says when nobody waits for it any more.
private final class SilentWriter: GeneratorProvider, @unchecked Sendable {
    let id = ProviderID(rawValue: "silent"), kind = ProviderKind.generator, displayName = "Silent"
    let capabilities: Set<Capability> = [.textInput, .textGeneration, .streamingOutput]
    let canTurnThinkingOff = true
    let asked = Box(0), givenUp = Box(0)

    func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        asked.value += 1
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { [givenUp] _ in givenUp.value += 1 }
        }
    }
}
