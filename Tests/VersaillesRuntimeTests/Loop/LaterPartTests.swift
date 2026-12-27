import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// "Abre a loja e clica em Continuar", with `done` written before the page of the shop was seen: the click is still to be done, and either the
/// next round does it or the person hears what is left.
@Suite("A later part of a request, still to be done on the page its first part opened")
struct LaterPartTests {
    private static let shop = "http://127.0.0.1:8765/loja.html", help = "http://127.0.0.1:8765/ajuda.html"

    private static func page(_ title: String, _ number: UInt64?, _ names: [String], role: ElementRole = .button) -> AccessibilitySnapshot {
        var snapshot = AccessibilitySnapshot(app: LoopTestFixtures.sampleApp, windowTitle: title, elements: names.enumerated().map { index, name in
            ScreenElement(id: ElementID(rawValue: "e\(index + 1)"), role: role, rawRole: role == .link ? "AXLink" : "AXButton", title: name, label: name, value: nil,
                          frame: Rect(x: 100, y: 200 + 40 * Double(index) + 300 * Double((number ?? 0) % 2), width: 200, height: 20), actions: ["AXPress"],
                          parent: nil, app: LoopTestFixtures.sampleApp)
        } + [bar], capturedAt: Date(timeIntervalSince1970: 0), truncated: false, focusedElement: bar.id)
        snapshot.pageFingerprint = number
        return snapshot
    }
    /// Where the keys go: nothing is typed with no field to take it.
    private static let bar = ScreenElement(id: ElementID(rawValue: "e9"), role: .textField, rawRole: "AXTextField", title: "Endereço", label: "Endereço", value: nil,
                                           frame: Rect(x: 100, y: 20, width: 600, height: 20), actions: [], parent: nil, app: LoopTestFixtures.sampleApp)
    private static let start = page("Início", 1, ["Notícia da horta", "Outra"], role: .link)
    private static let blank = page("Nova aba", nil, ["Favoritos"])
    private static let store = page("Loja", 2, ["Continuar", "Comprar", "Enviar"])
    private static let form = page("Cadastro", 3, ["Nome", "Salvar"])

    /// The screens, each from the reading of its number on.
    private static func model(_ rounds: [[String]], _ screens: [(from: Int, screen: AccessibilitySnapshot)] = [(0, store)]) -> TimedPlannerModel {
        TimedPlannerModel(rounds: rounds, screen: { index in screens.last { $0.from <= index ?? -1 }?.screen ?? start })
    }
    private static func left(_ part: String) -> [String] {
        [appText("Não terminei: faltou “\(part)”.", "I did not finish: “\(part)” is still to be done.")]
    }
    private static let typed = ["press cmd+l", "type \"\(shop)\"", "press return", "wait 1500"]
    private static let opened = ["open-url \(shop)"]

    // MARK: Done before the page was seen

    @Test("The keys of the log of #825: the new page is seen, and the click is made there", arguments: [2, 3], [
        "abre \(shop) e clica em Continuar", "open \(shop) and click Continue",
    ])
    func typedAddress(_ arrives: Int, _ request: String) async {
        let model = Self.model([Self.typed + ["done"], ["click @e1", "done"]], [(arrives, Self.store)])
        let run = await model.run(request)
        #expect(run.executedVerbs == ["press", "type", "press", "wait", "click"])
        #expect(model.account.calls == 2 && run.shownErrors.isEmpty, "\(run.shownErrors)")
    }

    @Test("So it is in a new tab, by an address the program opens, and by a link", arguments: [
        ["press cmd+t", "type \"\(shop)\"", "press return", "done"], ["open-url \(shop)", "done"], ["open-url \(shop)", "wait 500", "done"], ["click @e1", "done"],
    ])
    func otherWays(_ first: [String]) async {
        let isTab = first.count == 4
        for insists in [false, true] {
            let model = Self.model([first, insists ? ["done"] : ["click @e1", "done"], ["done"]], isTab ? [(0, Self.blank), (2, Self.store)] : [(0, Self.store)])
            let run = await model.run(first[0].hasPrefix("click") ? "abre a primeira notícia e clica em Continuar" : "abre \(Self.shop) e clica em Continuar")
            #expect(model.account.calls == 2)
            #expect(run.executedVerbs.count { $0 == "click" } == (first[0].hasPrefix("click") ? 1 : 0) + (insists ? 0 : 1), "\(run.executedVerbs)")
            #expect(run.shownErrors == (insists ? Self.left("clica em Continuar") : []))
        }
    }

    private static let ways: [(String, String)] = [
        ("abre \(shop) e clica em Continuar", "clica em Continuar"), ("abre \(shop), clica em Continuar", "clica em Continuar"),
        ("abre \(shop) depois clica em Continuar", "clica em Continuar"), ("abre \(shop), e depois clica em Continuar", "clica em Continuar"),
        ("abre \(shop) aí clica em Continuar.", "clica em Continuar"), ("abre \(shop) e aí você clica em Continuar", "clica em Continuar"),
        ("abre \(shop) para clicar em Continuar", "clicar em Continuar"), ("abre \(shop) pra clicar em Continuar", "clicar em Continuar"),
        ("abre \(shop) e também preenche o nome com Ana", "preenche o nome com Ana"), ("pesquisa sapatos no Google e abre o primeiro resultado", "abre o primeiro resultado"),
        ("abre \(shop) e abre \(help)", "abre \(help)"), ("abre \(shop) e me diz o preço", "me diz o preço"),
        ("open \(shop) and click Continue", "click Continue"), ("open \(shop), click Continue", "click Continue"), ("open \(shop) then click Continue", "click Continue"),
        ("open \(shop), and then click Continue", "click Continue"), ("open \(shop) to click Continue", "click Continue"),
        ("open \(shop) and fill in the name with Ana", "fill in the name with Ana"), ("search for shoes on Google and open the first result", "open the first result"),
        ("open \(shop) and open \(help)", "open \(help)"),
    ]

    @Test("The parts may be joined in any of these ways", arguments: ways)
    func joined(_ request: String, _ part: String) async {
        let model = Self.model([Self.opened + ["done"], ["done"], ["done"]])
        let run = await model.run(request)
        #expect(model.account.calls == 2 && run.executedVerbs == ["open-url"])
        #expect(run.shownErrors == Self.left(part))
    }

    @Test("Of three parts, each one is held to the page it is for", arguments: [
        ("abre \(shop), clica em Continuar e preenche o nome com Ana", "preenche o nome com Ana"),
        ("open \(shop), click Continue and then fill in the name with Ana", "fill in the name with Ana"),
    ])
    func threeParts(_ request: String, _ last: String) async {
        let screens: [(from: Int, screen: AccessibilitySnapshot)] = [(0, Self.store), (2, Self.form)]
        let whole = Self.model([Self.opened + ["done"], ["click @e1", "done"], ["type \"Ana\" @e1", "done"], ["done"]], screens)
        let run = await whole.run(request)
        #expect(run.executedVerbs == ["open-url", "click", "type"] && run.shownErrors.isEmpty)
        #expect(whole.account.calls == 3)
        let short = Self.model([Self.opened + ["done"], ["click @e1", "done"], ["done"], ["done"]], screens)
        let told = await short.run(request)
        #expect(told.executedVerbs == ["open-url", "click"] && told.shownErrors == Self.left(last))
        #expect(short.account.calls == 3)
    }

    @Test("Asked on the page itself, a done with nothing pressed is doubted too")
    func seenAndNotDone() async {
        let model = Self.model([Self.opened, ["done"], ["click @e1", "done"]])
        let run = await model.run("abre \(Self.shop) e clica em Continuar")
        #expect(run.executedVerbs == ["open-url", "click"] && run.shownErrors.isEmpty && model.account.calls == 3)
    }

    @Test("With no model to ask again, the person hears what is left")
    func noOtherRound() async {
        let model = Self.model([Self.opened + ["done"]])
        #expect(await model.run("abre \(Self.shop) e clica em Continuar").shownErrors == Self.left("clica em Continuar"))
    }

    // MARK: No call more

    private static let typedOne = typed + ["done"]
    private static let typedBoth = typed + ["press cmd+t", "type \"\(help)\"", "press return", "done"]
    private static let served: [(String, [String])] = [
        ("abre \(shop) e abre \(help)", ["open-url \(shop)", "open-url \(help)", "done"]),
        ("open \(shop) and open \(help)", ["open-url \(shop)", "open-url \(help)", "done"]),
        ("abre \(shop) e abre \(help)", typedBoth),
        ("abre o Safari e abre \(shop)", ["open \"Safari\"", "open-url \(shop)", "done"]),
        ("abre o Safari e abre \(shop)", ["open-url \(shop)", "done"]),
        ("abre o Safari, abre uma nova aba e entra no YouTube", ["press cmd+t", "type \"youtube.com\"", "press return", "done"]),
        ("abre uma nova aba e entra no YouTube", ["open-url https://www.youtube.com", "done"]),
        ("abre o Chrome e pesquisa gatos", ["open-url https://www.google.com/search?q=gatos", "done"]),
        ("open Chrome and search for cats", ["press cmd+l", "type \"cats\"", "press return", "done"]),
        ("abre a loja e vai no carrinho", ["open-url https://loja.example/cart", "done"]),
        ("abre \(shop) e clica em Continuar", ["open-url \(shop)", "press return", "done"]),
        ("abre \(shop)", ["open-url \(shop)", "done"]), ("open \(shop)", typedOne), ("abre \(shop), agora", ["open-url \(shop)", "done"]),
        ("abre \(shop) para eu ver", ["open-url \(shop)", "done"]), ("abre \(shop) e não clica em nada", ["open-url \(shop)", "done"]),
        ("abre \(shop) e, se aparecer um aviso, fecha", ["open-url \(shop)", "done"]), ("abre faturas e pagamentos", ["open-url https://loja.example/f", "done"]),
        ("abre \(shop) e espera", ["open-url \(shop)", "done"]), ("open \(shop) and wait", ["open-url \(shop)", "done"]),
        ("open \(shop) to see the prices", ["open-url \(shop)", "done"]),
        ("clica na notícia da horta", ["click @e1", "done"]),
        ("entra no YouTube e coloca Clair de Lune", ["open-url https://www.youtube.com/results?search_query=Clair%20de%20Lune", "done"]),
        ("e, abre \(shop)", ["open-url \(shop)", "done"]),
    ]

    @Test("Nothing is asked again when every part was done, or there is only one", arguments: served)
    func nothingMore(_ request: String, _ answer: [String]) async {
        let model = Self.model([answer, ["done"]])
        let run = await model.run(request)
        #expect(model.account.calls == 1 && run.shownErrors.isEmpty && run.executedVerbs.count == answer.count - 1, "\(request): \(run.executedVerbs) \(run.shownErrors)")
    }

    // MARK: Nothing twice

    @Test("The page is not opened again in the round that sees it", arguments: [["open-url \(shop)"], ["press cmd+l", "type \"\(shop)\"", "press return"], ["press cmd+t", "type \"\(shop)\"", "press return"]])
    func opensOnce(_ again: [String]) async {
        for first in [Self.opened, Self.typed] {
            let model = Self.model([first + ["done"], again + ["click @e1", "done"], ["click @e1", "done"], ["done"]], [(first.count == 1 ? 0 : 2, Self.store)])
            let run = await model.run("abre \(Self.shop) e clica em Continuar")
            #expect(run.executedVerbs.filter { $0 == "open-url" }.count == (first == Self.opened ? 1 : 0))
            #expect(run.typedTexts.count == (first == Self.opened ? 0 : 1) && run.executedVerbs.last == "click" && run.shownErrors.isEmpty, "\(run.executedVerbs)")
        }
    }

    @Test("What was sent or bought is not sent or bought again for the part that is left", arguments: [("envia", "@e3"), ("compra", "@e2")], [true, false])
    func actsOnce(_ act: (verb: String, button: String), _ atOnce: Bool) async {
        let (verb, button) = act
        let again = (atOnce ? [] : ["scroll 640,400 down"]) + ["click \(button)", "done"]
        let model = Self.model([Self.opened, ["click \(button)", "done"], again, ["click @e1", "done"], ["done"]])
        let run = await model.run("abre \(Self.shop), \(verb) o pedido e clica em Continuar")
        #expect(run.executedVerbs == ["open-url", "click"] + (atOnce ? [] : ["scroll"]) + ["click"] && run.shownErrors.isEmpty, "\(run.executedVerbs) \(run.shownErrors)")
    }

    // MARK: The person speaks

    @Test("What the person says while the page is being looked at once more stops it at once", arguments: ["para", "abre o Notas"])
    func spokenOver(_ said: String) async throws {
        let opening = LoopTestFixtures.step(.openURL(try #require(URL(string: Self.shop))))
        let click = LoopTestFixtures.step(.press(try KeyCombo(key: "return", modifiers: [])))
        let latch = AsyncStream<Void>.makeStream()
        let router = FakeTurnRouter(
            routeHandler: { transcript, _ in
                .planner(stream: AsyncThrowingStream { stream in
                    if transcript.text != said { stream.yield(.action(opening)) }
                    stream.yield(.control(.done))
                    stream.finish()
                })
            },
            continueHandler: { _, _ in
                AsyncThrowingStream { stream in
                    Task {
                        for await _ in latch.stream { break }
                        stream.yield(.action(click))
                        stream.yield(.control(.done))
                        stream.finish()
                    }
                }
            }
        )
        let harness = LoopTestHarness(observer: FakeObserver(snapshot: Self.start, reobserveHandler: { _, index in
            ObservationUpdate(snapshot: Self.store, changeRatio: 1, elementsInvalidated: true, generation: UInt64(index + 2))
        }), router: router)
        let turn = Task { await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("abre \(Self.shop) e clica em Continuar")) }
        #expect(await waitUntil { await router.continuationContexts.count == 1 })
        if said == "para" { await harness.coordinator.interrupt(source: .voice) } else { await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript(said)) }
        latch.continuation.finish()
        await turn.value
        #expect(await harness.executor.executedSteps.map { $0.action } == [opening.action])
        #expect(await harness.overlay.states.compactMap { $0.1 }.allSatisfy { !$0.contains("clica em Continuar") })
        await harness.coordinator.stop()
    }

    @Test("An address opened while the request was still being said counts too")
    func openedWhileSpeaking() throws {
        var ends = EndCheck.Watch(request: "abre \(Self.shop) e clica em Continuar", copiesBefore: nil)
        ends.asked(round: 0, on: Self.store)
        #expect(ends.doubt(.done, now: Self.store, worked: [], copies: nil) == nil)
        ends.ranAhead(.openURL(try #require(URL(string: Self.shop))))
        let found = try #require(ends.doubt(.done, now: Self.store, worked: [], copies: nil))
        #expect(found.isPartLeft && ends.mayAsk(for: found) && found.message == Self.left("clica em Continuar").first)
        #expect(ends.spend(on: found, of: .control(.done)).contains("\"clica\"") && !ends.mayAsk(for: found))
    }

    @Test("What counts as the part tried is what was done on the page it is for", arguments: [
        ("abre \(shop) e desce até o fim", "scroll 640,400 bottom", true), ("abre \(shop) e clica em Continuar", "scroll 640,400 bottom", false),
        ("abre \(shop) e clica em Continuar", "press cmd+f", false), ("abre \(shop) e aperta command F", "press cmd+f", true),
        ("abre \(shop) e procura o contrato", "type \"contrato\"", true), ("abre \(shop) e clica em Continuar", "type \"Ana\"", false),
        ("abre \(shop) e clica em Enviar", "press cmd+return", true), ("abre \(shop) e preenche o nome com Ana", "press tab", false),
        ("open \(shop) and fill in the name with Ana", "type \"Ana\"", true), ("open \(shop) and close the tab", "press cmd+w", true),
    ])
    func tried(_ request: String, _ line: String, _ isTried: Bool) throws {
        func did(_ line: String) throws -> RepeatedStepGuard.Worked {
            .init(action: try #require(Action(line: line)), scene: StepScene(), changedScreen: true, round: 0)
        }
        let open = try did("open-url \(Self.shop)"), act = try did(line)
        #expect((LaterPart.left(of: request, after: [open, act], on: Self.store, isTold: false) == nil) == isTried)
        #expect(LaterPart.left(of: request, after: [act, open], on: Self.store, isTold: false) != nil, "done before the page was there")
    }

    // MARK: More than one thing to open, with one verb

    @Test("The second application of one verb, not opened, is asked for once, and then the person is told", arguments: [
        ("abre as Notas e o Terminal", "open \"Notas\"", "open \"Terminal\"", "abre o Terminal"), ("abre Notas e Terminal", "open \"Notas\"", "open \"Terminal\"", "abre Terminal"),
        ("open Notes and Terminal", "open \"Notas\"", "open \"Terminal\"", "open Terminal"), ("open Notes and the Calculator", "open \"Notas\"", "open \"Calculadora\"", "open the Calculator"),
        ("abre o YouTube e o Gmail", "open-url https://www.youtube.com", "open-url https://mail.google.com", "abre o Gmail"),
        ("open YouTube and Gmail", "open-url https://www.youtube.com", "open-url https://mail.google.com", "open Gmail"),
    ])
    func oneVerb(_ request: String, _ first: String, _ second: String, _ left: String) async {
        // With an article, the first one is opened before any model is asked, and only the rest is the model's.
        let opensItself = ["abre as Notas e o Terminal", "open Notes and the Calculator", "abre o YouTube e o Gmail"].contains(request)
        let start = opensItself ? "" : "\(first)\n"
        let done = await MacInFront(answers: ["\(start)done", "\(second)\ndone", "done"]).run(request)
        #expect(done.verbs.count == 2 && done.calls == 2 && done.errors.isEmpty, "\(done.verbs) \(done.calls) \(done.errors)")
        let told = await MacInFront(answers: ["\(start)done", "done", "done"]).run(request)
        #expect(told.verbs.count == 1 && told.calls == 2 && told.errors == Self.left(left), "\(told.verbs) \(told.calls) \(told.errors)")
        for both in ["\(start)\(second)\ndone", "\(second)\n\(start)done"] {
            let whole = await MacInFront(answers: [both, "done"]).run(request)
            #expect(whole.verbs.count == 2 && whole.calls == 1 && whole.errors.isEmpty, "\(whole.verbs) \(whole.calls) \(whole.errors)")
        }
    }

    @Test("One verb opens more than one thing only when they are known, or have an article of their own", arguments: [
        ("abre o Safari e o Notas", ["abre o Safari", "abre o Notas"]), ("open Safari, Notes and Mail", ["open Safari", "open Notes", "open Mail"]),
        ("abre o Safari e a planilha", ["abre o Safari", "abre a planilha"]), ("abre faturas e pagamentos", ["abre faturas e pagamentos"]),
        ("abre a nota de compras e vendas", ["abre a nota de compras e vendas"]), ("abre Safari e pagamentos", ["abre Safari e pagamentos"]),
        ("abre Notas e Mail", ["abre Notas e Mail"]), ("open my mail and notes", ["open my mail and notes"]),
        ("abre o Safari e o Notas e clica em Continuar", ["abre o Safari", "abre o Notas", "clica em Continuar"]),
    ])
    func things(_ request: String, _ parts: [String]) {
        // "Notas e Mail" is here the name of one application.
        let known: Set<String> = ["safari", "notas", "notes", "mail", "notas e mail"]
        #expect(LaterPart.parts(of: request) { known.contains($0) }.map(\.text) == parts)
    }

    @Test("After something to play, what was done since it opened is what counts", arguments: [
        ("toca Queen e aumenta o volume", ["open-url https://www.youtube.com/results?search_query=Queen", "click @e1"], false),
        ("toca Queen e aumenta o volume", ["open-url https://www.youtube.com/results?search_query=Queen", "click @e1", "press space"], false),
        ("toca Queen e aumenta o volume", ["open-url https://www.youtube.com/results?search_query=Queen", "click @e1", "press volume-up"], true),
        ("play Queen and turn up the volume", ["press volume-up", "open-url https://www.youtube.com/watch?v=abc"], true),
        ("play Queen and turn it up", ["open-url https://www.youtube.com/watch?v=abc"], false),
        ("toca Queen e curte o vídeo", ["open-url https://www.youtube.com/watch?v=abc", "click @e2"], true),
        ("toca Queen e curte o vídeo", ["open-url https://www.youtube.com/results?search_query=Queen", "click @e1"], false),
        ("play Queen, then open Notes", ["click @e1", "open \"Notas\""], true), ("toca Queen e abre o Notas", ["click @e1"], false),
    ])
    func afterPlaying(_ request: String, _ lines: [String], _ isDone: Bool) throws {
        let worked = try lines.map { RepeatedStepGuard.Worked(action: try #require(Action(line: $0)), scene: StepScene(), changedScreen: true, round: 0) }
        let left = LaterPart.left(of: request, after: worked, on: Self.store, isTold: false)
        #expect((left == nil) == isDone && left?.isAfterPlaying != false, "\(String(describing: left))")
    }

    // MARK: The parts

    @Test("Only orders are parts, each with the words it was said in", arguments: [
        ("abre as Notas e escreve comprar pão e ligar pro banco", ["abre as Notas", "escreve comprar pão e ligar pro banco"]),
        ("abre o site da loja, clica em Entrar, preenche o nome com Ana, e depois envia", ["abre o site da loja", "clica em Entrar", "preenche o nome com Ana", "envia"]),
        ("abre a nota da reunião de vendas e compras", ["abre a nota da reunião de vendas e compras"]), ("abre o Contas e deixa pra lá", ["abre o Contas"]),
        ("abre a loja e clica em Aceitar se aparecer", ["abre a loja"]), ("abre a loja para a Ana ver", ["abre a loja para a Ana ver"]),
        ("open the shop, sign in and then buy the red one", ["open the shop", "sign in", "buy the red one"]), ("open my mail and notes", ["open my mail and notes"]),
        ("search for the invoice from, like, last week", ["search for the invoice from, like, last week"]), ("por favor, abre a loja", ["abre a loja"]),
        ("abre a loja e toca em Continuar", ["abre a loja", "toca em Continuar"]), ("abre o YouTube e toca Queen", ["abre o YouTube", "toca Queen"]),
        ("toca Queen e aumenta o volume", ["toca Queen", "aumenta o volume"]), ("play Queen, then turn it up", ["play Queen", "turn it up"]),
        ("Toca Vai e Volta", ["Toca Vai"]), ("toca Queen e me avisa quando acabar", ["toca Queen"]),
    ])
    func parts(_ request: String, _ parts: [String]) { #expect(LaterPart.parts(of: request).map(\.text) == parts) }
}
