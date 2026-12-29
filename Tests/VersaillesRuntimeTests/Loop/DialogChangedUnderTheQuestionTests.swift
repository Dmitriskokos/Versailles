import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime

/// "OK" does what its dialog asks, and the question says what that is. Another dialog in the same place has an "OK" with the same name,
/// size and position: the yes was not for that one. The real gate and coordinator, over an invented screen.
@Suite("A yes to a dialog is for that dialog", .timeLimit(.minutes(5)))
struct DialogChangedUnderTheQuestionTests {
    private struct SilentMac: MediaPlaybackProbing {
        func isAudioPlaying() async -> Bool? { false }
        func isAnySoundPlaying() async -> Bool? { false }
        func isInACall() async -> Bool? { false }
    }

    private struct Enrichment: StepGateContextEnrichmentProvider {
        func enrichment(for step: ActionStep, snapshot: AccessibilitySnapshot?) async -> StepGateContextEnrichment { StepGateContextEnrichment() }
    }

    private static func dialog(_ words: String, button: String = "OK") -> StepScreen {
        StepScreen(app: StepScreen.other, title: "Mural", nodes: [
            StepScreen.group("sheet", "AXSheet", frame: Rect(x: 100, y: 100, width: 500, height: 240), [
                StepScreen.text("words", words, at: 130, 140), StepScreen.button("ok", button, at: 480, 290).with { $0.isFocused = true },
            ]),
        ])
    }

    private static func reading(of screen: StepScreen) -> ObservationUpdate {
        let snapshot = screen.snapshot
        return ObservationUpdate(snapshot: snapshot, generation: 1, metadata: ObservationMetadata(
            focusedApp: screen.app, elementOwners: Dictionary(uniqueKeysWithValues: snapshot.elements.map { ($0.id, screen.app) }),
            containsScreenReadText: true))
    }

    /// Each question is answered yes with the next of `screens` in front, `wait` after it was asked. What was asked, how many steps were done and
    /// what the person was told.
    private func answering(_ action: Action, on screens: [StepScreen], wait: Duration = .zero) async -> (questions: [String], steps: Int, notices: [String]) {
        let first = screens[0]
        let executor = FakeStepExecutor(), overlay = LoopFakeOverlay(confirmationBehavior: .hang), voice = FakeVoiceIO(), time = ManualTimeSource()
        let front = PortableLock(initialState: Self.reading(of: first)), hasEnded = PortableLock(initialState: false)
        let observer = FakeObserver(snapshot: first.snapshot, reobserveHandler: { _, _ in front.withLock { $0 } })
        await observer.setObservation(Self.reading(of: first))
        await observer.answerFields()
        let coordinator = SessionCoordinator(
            dependencies: .init(
                router: FakeTurnRouter { _, _ in .planner(stream: makePlannedStream([.action(LoopTestFixtures.step(action)), .control(.done)])) },
                gate: SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore()), executor: executor, observer: observer,
                voice: voice, overlay: overlay, journal: ActionJournal(), eventBus: EventBus(), gateContextEnrichmentProvider: Enrichment(),
                mediaPlayback: SilentMac()),
            configuration: SessionCoordinatorConfiguration(), timeSource: time.source)
        var said = LoopTestFixtures.transcript("resolve isso para mim")
        said.origin = .wakePhrase
        said.soundWhileSaid = false
        let request = said
        let turn = Task {
            await coordinator.runTurn(transcript: request)
            hasEnded.withLock { $0 = true }
        }
        for (asked, now) in screens.dropFirst().enumerated() {
            #expect(await waitUntil {
                if await overlay.confirmationRequests.count > asked { return true }
                return hasEnded.withLock { $0 }
            })
            let questions = await overlay.confirmationRequests
            guard questions.count > asked else { break }
            front.withLock { $0 = Self.reading(of: now) }
            await observer.setObservation(Self.reading(of: now))
            time.advance(by: wait)
            await coordinator.resolveConfirmation(id: questions[asked].id, approved: true)
            // It does the step, asks about what is there now, or gives up.
            #expect(await waitUntil {
                if await !executor.executedSteps.isEmpty { return true }
                if await overlay.confirmationRequests.count > asked + 1 { return true }
                return hasEnded.withLock { $0 }
            })
        }
        let done = await executor.executedSteps.count, questions = await overlay.confirmationRequests.map(\.onScreen)
        await coordinator.stop()
        await turn.value
        return (questions, done, await voice.spokenTexts)
    }

    private static let agreeing = [Action.on("ok"), .pressing("return")]

    @Test("another dialog under the same button is not what the yes was for", arguments: [
        ("A renovação custa R$ 9,90. Pagar agora?", "A renovação custa R$ 990,00. Pagar agora?"),
        ("A renovação custa R$ 9,90. Pagar agora?", "Excluir a conta para sempre? Isto não pode ser desfeito."),
        ("Excluir 1 item para sempre?", "Excluir 214 itens para sempre?"),
    ])
    func anotherDialog(asked: String, now: String) async {
        for action in Self.agreeing {
            let first = await answering(action, on: [asked, now].map { Self.dialog($0) })
            #expect(first.steps == 0 && first.questions.count == 2, "\(action): \(first)")
            // The second question is about what is there now, and its yes is for that.
            #expect(first.questions.last?.contains(String(now.prefix(12))) == true && first.questions.first != first.questions.last)
            let both = await answering(action, on: [asked, now, now].map { Self.dialog($0) })
            #expect(both.steps == 1 && both.questions.count == 2, "\(action): \(both)")
        }
    }

    @Test func anAppointmentMovedByTenMinutesNeedsItsOwnAnswer() async {
        let dialogs = ["14:00", "14:10"].map { Self.dialog("Pagar pela consulta das \($0)?") }
        let result = await answering(.on("ok"), on: dialogs, wait: .seconds(10))
        #expect(result.steps == 0)
        #expect(result.questions.count == 2)
    }

    @Test("it asks once more, and then stops and says so")
    func changesAgain() async {
        let prices = ["R$ 9,90", "R$ 990,00", "R$ 1.990,00"].map { Self.dialog("A renovação custa \($0). Pagar agora?") }
        for action in Self.agreeing {
            let told = await answering(action, on: prices)
            #expect(told.steps == 0 && told.questions.count == 2 && told.notices.contains(SpokenMessages.targetChanged()), "\(action): \(told)")
        }
    }

    @Test("a countdown and a clock in the dialog go on while the person answers", arguments: [
        ("A oferta acaba em 30 segundos. Pagar agora?", "A oferta acaba em 16 segundos. Pagar agora?"),
        ("Restam 0:19 para pagar. Pagar agora?", "Restam 0:06 para pagar. Pagar agora?"), ("São 14:32. Pagar agora?", "São 14:33. Pagar agora?"),
        ("Pagar agora? (19s)", "Pagar agora? (6s)"),
    ])
    func aClockIsNoOtherQuestion(asked: String, now: String) async {
        for action in Self.agreeing {
            let told = await answering(action, on: [asked, now].map { Self.dialog($0) }, wait: .seconds(12))
            #expect(told.steps == 1 && told.questions.count == 1, "\(action): \(told)")
        }
    }

    @Test(arguments: [
        ("Time left: 04:32", "Time left: 04:20"),
        ("Tempo restante para concluir a compra: 09:41", "Tempo restante para concluir a compra: 09:29"),
        ("Your order is held for 09:59", "Your order is held for 09:47"),
    ])
    func aCountdownInAPaymentDialogTakesOneAnswer(asked: String, now: String) async {
        #expect(DialogText.asksTheSame(asked, now, after: .seconds(12)))
        let dialogs = [asked, now].map { Self.dialog("Pagar agora? " + $0) }
        for action in Self.agreeing {
            let told = await answering(action, on: dialogs, wait: .seconds(12))
            #expect(told.steps == 1 && told.questions.count == 1, "\(action): \(told)")
        }
    }

    @Test(arguments: ["às", "das", "da", "de", "at", "from", "until", "até", "the", "to"])
    func earlierScheduledTimesNeedTheirOwnAnswer(_ word: String) {
        #expect(!DialogText.asksTheSame("\(word) 14:10", "\(word) 14:00", after: .seconds(10)))
    }

    @Test func aCountdownTracksElapsedTimeWithinFiveSeconds() {
        func same(_ after: Int) -> Bool {
            DialogText.asksTheSame("Tempo restante: 0:19", "Tempo restante: 0:09", after: .seconds(after))
        }
        #expect(same(5))
        #expect(same(15))
        #expect(!same(4))
        #expect(!same(16))
        #expect(!DialogText.asksTheSame("Time left: 04:32", "Time left: 04h20", after: .seconds(12)))
    }

    @Test("what the words of two readings may differ by")
    func asksTheSame() {
        func same(_ one: String, _ other: String, after seconds: Int = 10) -> Bool { DialogText.asksTheSame(one, other, after: .seconds(seconds)) }
        #expect(same("Expira em 2 segundos.", "Expira em 1 segundo.") && same("Expira em 2 minutos", "Expira em 1 minuto", after: 60) && same("14h32", "14h33"))
        #expect(same("14h32", "14h33", after: 60))
        #expect(same("São 14:59. Pagar agora?", "São 15:00. Pagar agora?"))
        #expect(same("Restam 14:10 para pagar.", "Restam 14:00 para pagar."))
        #expect(same("Expires in 01:03", "Expires in 00:53"))
        #expect(same("Tempo restante: 0:19", "Tempo restante: 0:09"))
        #expect(same("Pagar agora? (0:19)", "Pagar agora? (0:09)"))
        #expect(same("0:19", "0:09"))
        for (one, other) in [
            ("Pagar a consulta das 14:00?", "Pagar a consulta das 14:01?"),
            ("Cancel the 14h10 appointment?", "Cancel the 14h00 appointment?"),
            ("Cancelar a consulta das 14:00?", "Cancelar a consulta das 14:10?"),
            ("Cancel the 14h00 appointment?", "Cancel the 14h10 appointment?"),
            ("Cancelar a consulta das 14:00?", "Cancelar a consulta das 16:00?"), ("Reservar por 30 minutos?", "Reservar por 60 minutos?"),
            ("Excluir 1 item?", "Excluir 2 itens?"), ("Pagar R$ 12?", "Pagar R$ 13?"), ("Enviar para Ana?", "Enviar para Bia?"), ("Acaba em 5 segundos.", "Acaba em 50 segundos."),
            ("Pagar 12 agora?", "Pagar 13 agora?"),
        ] { #expect(!same(one, other), "\(other)") }
    }

    @Test("the dialog the question was about goes with one yes")
    func theSameDialog() async {
        let asked = Self.dialog("A renovação custa R$ 9,90. Pagar agora?")
        for action in Self.agreeing {
            let told = await answering(action, on: [asked, asked])
            #expect(told.steps == 1 && told.questions.count == 1, "\(action): \(told)")
        }
    }

    // MARK: A payment on a page

    /// The last step of a payment, with no dialog around it.
    private static func payment(_ total: String, with means: String, and more: String = "Entrega na sexta") -> StepScreen {
        StepScreen.page([
            StepScreen.text("total", "Total: \(total)", at: 100, 200), StepScreen.text("means", means, at: 100, 230), StepScreen.text("more", more, at: 100, 260),
            StepScreen.button("ok", "Concluir", at: 100, 300).with { $0.isFocused = true },
        ])
    }

    @Test("another amount or another means of payment is not what the yes was for", arguments: [
        payment("R$ 200,00", with: "Visa •••• 4242"), payment("R$ 20,00", with: "Visa •••• 1881"), payment("R$ 20,00", with: "Forma de pagamento: boleto"),
    ])
    func anotherPayment(now: StepScreen) async {
        let asked = Self.payment("R$ 20,00", with: "Visa •••• 4242")
        for action in Self.agreeing {
            let first = await answering(action, on: [asked, now])
            #expect(first.steps == 0 && first.questions.count == 2, "\(action): \(first)")
            let both = await answering(action, on: [asked, now, now])
            #expect(both.steps == 1 && both.questions.count == 2, "\(action): \(both)")
            let again = await answering(action, on: [asked, now, asked])
            #expect(again.steps == 0 && again.questions.count == 2 && again.notices.contains(SpokenMessages.targetChanged()), "\(action): \(again)")
        }
    }

    @Test func aNewPriceInTheNameOfTheButton() async {
        func bill(_ name: String) -> StepScreen {
            StepScreen.page([
                StepScreen.text("means", "Visa •••• 4242", at: 100, 230),
                StepScreen.button("ok", "", at: 100, 300).with { $0.value = name },
            ])
        }
        let result = await answering(.on("ok"), on: [bill("Pagar R$ 20,00"), bill("Pagar R$ 90,00")])
        #expect(result.steps == 0 && result.questions.count == 2)
    }

    @Test func theSubtotalIsNotTheWholeBill() async {
        func order(_ details: String) -> StepScreen {
            StepScreen.page([
                StepScreen.text("sum", "Subtotal: R$ 20,00", at: 100, 180), StepScreen.text("card", "Visa •••• 4242", at: 100, 210),
                StepScreen.text("price", details, at: 100, 240), StepScreen.button("ok", "Concluir", at: 100, 300).with { $0.isFocused = true },
            ])
        }
        for action in Self.agreeing {
            for (was, now) in [("Frete a calcular", "Total: R$ 200,00"), ("1x de R$ 20,00", "12x de R$ 20,00"), ("Frete grátis", "Você será cobrado agora")] {
                let first = await answering(action, on: [order(was), order(now)])
                #expect(first.steps == 0 && first.questions.count == 2)
                let both = await answering(action, on: [order(was), order(now), order(now)])
                #expect(both.steps == 1 && both.questions.count == 2)
            }
        }
    }

    @Test("the same payment goes with one yes, whatever else changes on the page")
    func theSamePayment() async {
        let screens = ["Sua sessão expira em 4:59", "Sua sessão expira em 4:47"].map { Self.payment("R$ 20,00", with: "Visa •••• 4242", and: $0) }
        let counting = ["4:59", "4:47"].map { Self.payment("R$ 20,00", with: "Forma de pagamento: Pix, expira em \($0)") }
        for action in Self.agreeing {
            let told = await answering(action, on: screens, wait: .seconds(12))
            #expect(told.steps == 1 && told.questions.count == 1, "\(action): \(told)")
            let timed = await answering(action, on: counting, wait: .seconds(12))
            #expect(timed.steps == 1 && timed.questions.count == 1, "\(action): \(timed)")
        }
    }
}
