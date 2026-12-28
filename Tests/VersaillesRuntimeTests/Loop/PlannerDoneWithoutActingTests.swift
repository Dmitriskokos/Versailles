import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

/// the field log (build 22:05, 20/12/2026): the same request said again got `done` from the planner on its
/// first round, with nothing done, and the pill closed without a word. Two causes, two rules:
///
/// - Versailles never closes silently without having done the request (`done` with nothing done is said).
/// - The planner is told what THIS turn already did, never what earlier turns did: its prompt says that the
///   steps of the history are done and must not be repeated, so a repeated request looked done already.
@Suite("Planner done without acting", .serialized)
struct PlannerDoneWithoutActingTests {
    /// Said with the shortcut held: the person called the assistant for these words.
    @Test(arguments: ["open Dr. Play Studio then press enter", "abre o Dr. Play Studio e aperta enter"])
    func unfinishedOrderAfterAnInstalledName(_ text: String) async {
        let apps = [ItemMac.browser, ItemMac.finder, ItemMac.App("Dr. Play Studio", "dev.test.studio", pid: 652)]
        let room = ItemRoom(ItemMac(front: "Ardia", apps), installed: apps, plans: Array(repeating: "done", count: 4),
                            decision: FakeDecisionProvider(answers: [:]), asInApp: true)
        await room.say(text, locale: text.hasPrefix("open") ? "en-US" : "pt-BR")
        let notices = await room.said()
        #expect(room.mac.done == ["abre Dr. Play Studio"])
        #expect(room.plansAsked == 2)
        #expect(notices.contains { $0.lowercased().contains("enter") }, "\(notices)")
        await room.coordinator.stop()
    }

    private func held(_ text: String) -> Transcript {
        var transcript = LoopTestFixtures.transcript(text)
        transcript.origin = .shortcut
        return transcript
    }

    @Test("A planner that answers only done, with nothing done in the turn, is told to the person")
    func doneWithNothingDoneIsNeverSilent() async {
        let router = FakeTurnRouter { _, _ in .planner(stream: makePlannedStream([.control(.done)])) }
        let harness = LoopTestHarness(router: router)

        // Heard wrong, in a language nobody spoke.
        let heard = "Ouais mais c'est bon."
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript(heard))
        _ = await waitUntil { await harness.coordinator.state == .idle }

        #expect(await harness.executor.executedSteps.isEmpty)
        let shown = await harness.overlay.states.filter { $0.0 == .error }.compactMap(\.1)
        #expect(shown == [SpokenMessages.requestNotUnderstood(heard: heard)])
        #expect(await harness.voice.spokenTexts.contains(SpokenMessages.requestNotUnderstood(heard: heard)))
        await harness.coordinator.stop()
    }

    @Test("An order to open, answered only done, gets one more look and is done", arguments: [
        "Abriu o arquivo lista de compras", "Abre o arquivo lista de compras", "Abrir o arquivo lista de compras",
        "Open the file shopping list", "Abriu o relatório de ontem", "Abreu Safari",
        "Abriu o Visual Studio Code.",
    ])
    func openOrderIsLookedAtAgain(heard: String) async {
        // The held key heard "abre" as "abriu" and the model answered only done: the file stayed closed.
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"))
        let router = FakeTurnRouter(
            routeHandler: { _, _ in .planner(stream: makePlannedStream([.control(.done)])) },
            continueHandler: { _, context in context.iteration == 1 ? makePlannedStream([.action(open), .control(.done)]) : nil })
        let harness = LoopTestHarness(router: router)

        await harness.coordinator.runTurn(transcript: held(heard))
        _ = await waitUntil { await harness.coordinator.state == .idle }

        #expect(await harness.executor.executedSteps.map(\.id) == [open.id])
        #expect(await harness.overlay.states.filter { $0.0 == .error }.isEmpty)
        let notes = await router.continuationContexts.compactMap(\.plannerNote)
        #expect(notes.first?.contains("Nothing has been done") == true, "\(notes)")
        await harness.coordinator.stop()
    }

    @Test("Done again with nothing done: no third answer is asked for, and the person hears it")
    func openOrderDoneTwice() async {
        let router = FakeTurnRouter(
            routeHandler: { _, _ in .planner(stream: makePlannedStream([.control(.done)])) },
            continueHandler: { _, _ in makePlannedStream([.control(.done)]) })
        let harness = LoopTestHarness(router: router)

        let heard = "Abriu o arquivo lista de compras"
        await harness.coordinator.runTurn(transcript: held(heard))
        _ = await waitUntil { await harness.coordinator.state == .idle }

        #expect(await router.continuationContexts.count == 1)
        #expect(await harness.executor.executedSteps.isEmpty)
        let shown = await harness.overlay.states.filter { $0.0 == .error }.compactMap(\.1)
        #expect(shown == [SpokenMessages.requestNotUnderstood(heard: heard)])
        await harness.coordinator.stop()
    }

    @Test(arguments: [false, true], ["Abre o arquivo de teste", "Open the test file"])
    func aWaitAloneNeverCompletesAnOpenOrder(firstWaits: Bool, request: String) async {
        let wait = LoopTestFixtures.step(.wait(milliseconds: 5))
        let router = FakeTurnRouter(
            routeHandler: { _, _ in .planner(stream: makePlannedStream(firstWaits ? [.action(wait), .control(.done)] : [.control(.done)])) },
            continueHandler: { _, _ in makePlannedStream([.action(LoopTestFixtures.step(.wait(milliseconds: 6))), .control(.done)]) })
        let harness = LoopTestHarness(router: router)
        await harness.coordinator.runTurn(transcript: held(request))
        #expect(await router.continuationContexts.count == 1)
        let messages = await harness.overlay.states.filter { $0.0 == .error }.compactMap(\.1)
        #expect(messages == [SpokenMessages.requestNotUnderstood(heard: request)])
        await harness.coordinator.stop()
    }

    @Test func anActionBeforeTheModelStillCounts() async {
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { transcript, _ in
            if !transcript.continuesLastAction { return .local(steps: [open]) }
            return .planner(stream: makePlannedStream([.action(LoopTestFixtures.step(.wait(milliseconds: 5))), .control(.done)]))
        }
        let harness = LoopTestHarness(router: router)
        await harness.coordinator.runTurn(transcript: held("abre o Notas"))
        var rest = held("abre o Notas e espera")
        rest.continuesLastAction = true
        await harness.coordinator.runTurn(transcript: rest)
        #expect(await harness.executor.executedSteps.count == 2)
        #expect(await router.continuationContexts.isEmpty)
        #expect(await harness.overlay.states.allSatisfy { $0.0 != .error })
        await harness.coordinator.stop()
    }

    @Test("A done on any other words ends at once, as before", arguments: [
        "Ouais mais c'est bon.", "Abriu o arquivo?", "Abre o arquivo?", "Abril foi longo", "Abreu é o sobrenome dela", "Abri o Finder ontem",
        "Abri o Finder hoje", "Abri a porta", "Abriu a porta sozinho",
        "Abriu", "Abre o", "Open source is great",
    ])
    func otherWordsAreNotAskedAgain(heard: String) async {
        let router = FakeTurnRouter(
            routeHandler: { _, _ in .planner(stream: makePlannedStream([.control(.done)])) },
            continueHandler: { _, _ in makePlannedStream([.control(.done)]) })
        let harness = LoopTestHarness(router: router)

        await harness.coordinator.runTurn(transcript: held(heard))
        _ = await waitUntil { await harness.coordinator.state == .idle }

        #expect(await router.continuationContexts.isEmpty)
        await harness.coordinator.stop()
    }

    @Test("What was heard is said in both languages, cut when long")
    func bothLanguages() {
        let pt = SpokenMessages.requestNotUnderstood(heard: "Uma dez segundos.", preferredLanguages: ["pt-BR"])
        let en = SpokenMessages.requestNotUnderstood(heard: "Uma dez segundos.", preferredLanguages: ["en-US"])
        #expect(pt.contains("Não entendi") && pt.contains("Uma dez segundos."))
        #expect(en.contains("didn't understand") && en.contains("Uma dez segundos."))
        #expect(SpokenMessages.requestNotUnderstood(heard: String(repeating: "a", count: 400)).count < 130)
    }

    @Test("done after steps ran says nothing more: the request was served")
    func doneAfterStepsIsQuiet() async {
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { _, _ in .planner(stream: makePlannedStream([.action(open), .control(.done)])) }
        let harness = LoopTestHarness(router: router)

        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("abre o Notas"))
        _ = await waitUntil { await harness.coordinator.state == .idle }

        #expect(await harness.executor.executedSteps.map(\.id) == [open.id])
        #expect(await harness.overlay.states.filter { $0.0 == .error }.isEmpty)
        await harness.coordinator.stop()
    }

    @Test("The planner is told what this turn did, never what an earlier turn did")
    func historyIsScopedToTheTurn() async {
        let earlier = LoopTestFixtures.step(.openURL(URL(string: "https://www.example.com/results?q=jazz")!), origin: .fastPath)
        let first = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let second = LoopTestFixtures.step(.press(try! KeyCombo(key: "n", modifiers: [.command])), origin: .fastPath)
        let router = FakeTurnRouter(
            routeHandler: { transcript, _ in
                transcript.text == "primeiro pedido"
                    ? .local(steps: [earlier])
                    : .planner(stream: makePlannedStream([.action(first)]))
            },
            continueHandler: { _, context in
                context.iteration == 1 ? makePlannedStream([.action(second), .control(.done)]) : nil
            }
        )
        let harness = LoopTestHarness(router: router)

        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("primeiro pedido"))
        _ = await waitUntil { await harness.coordinator.state == .idle }
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("segundo pedido"))
        _ = await waitUntil { await harness.coordinator.state == .idle }

        #expect(await harness.executor.executedSteps.map(\.id) == [earlier.id, first.id, second.id])
        let routed = await router.routedContexts
        #expect(routed.count == 2)
        // The second request starts with nothing done: the first one's step is not in its history.
        #expect(routed.last?.history.isEmpty == true, "\(String(describing: routed.last?.history.map(\.stepID)))")
        let continued = await router.continuationContexts
        #expect(continued.last?.history.map(\.stepID) == [first.id])
        // The journal itself keeps everything: only what the planner is shown is scoped.
        #expect(await harness.journal.count() == 3)
        await harness.coordinator.stop()
    }
}
