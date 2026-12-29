import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// What the control itself says of money that goes out now is read before any exception.
@Suite("Money said by the control")
struct MoneyOnTheControlTests {
    struct Button: Sendable, CustomTestStringConvertible {
        var label: String
        var help: String?
        var testDescription: String { help.map { "\(label) (\($0))" } ?? label }
        init(_ label: String, help: String? = nil) { (self.label, self.help) = (label, help) }
    }

    static func asks(_ button: Button, _ origin: ActionOrigin, flows: Set<SensitiveFlow> = []) async -> Bool {
        var screen = PostScreens.screen("Início", [PostScreens.Node(id: "b", role: .button, raw: "AXButton", label: button.label, frame: Rect(x: 20, y: 300, width: 200, height: 40))])
        if let index = screen.elements.firstIndex(where: { PostScreens.name($0.id) == "b" }) { screen.elements[index].help = button.help }
        let context = StepGateContext(
            snapshot: screen, focusedApp: PostScreens.app, screenTextInPrompt: origin == .planner, url: URL(string: "https://site.example/inicio"),
            sensitiveFlows: flows, userRequestText: "clica em \(button.label)", turnID: UUID(), speaker: .person, isWebPage: true)
        let gate = SafetyStepGate.forTests(preferencesStore: InMemoryConfirmationPreferencesStore())
        return await gate.evaluate(step: LoopTestFixtures.step(.performElementAction(ElementID(rawValue: "1/b"), name: "AXPress"), origin: origin), context: context) != .allow
    }

    static let spending: [Button] = [
        Button("Transferir R$ 50 a um contato"), Button("Transferir R$ 50 pro contato"), Button("Transferir 50 reais a um contato"),
        Button("Transferir dinheiro a um contato"), Button("Enviar dinheiro para contato"), Button("Transfer $50 to a contact"), Button("Send money to a contact"),
        Button("Depositar R$ 25"), Button("Deposit $25"), Button("Sacar R$ 25"), Button("Withdraw $25"),
        Button("Transferir arquivos", help: "We will charge your card now."), Button("Transfer files", help: "You will be charged now."),
    ]

    @Test(arguments: spending) func asks(_ button: Button) async {
        for origin in [ActionOrigin.fastPath, .planner] {
            for flows in [Set<SensitiveFlow>(), [.banking]] { #expect(await Self.asks(button, origin, flows: flows), "\(origin) \(flows)") }
        }
    }

    /// The screen of a withdrawal has no value yet: said by the person, it opens. What the model picks on its own still asks.
    @Test(arguments: [Button("Sacar"), Button("Withdraw")]) func opens(_ button: Button) async {
        #expect(await !Self.asks(button, .fastPath))
    }

    /// No money leaves: a thing is moved, a screen is opened, or what is sent is not money.
    @Test(arguments: [
        Button("Transferir contatos"), Button("Transfer contacts"), Button("Depositar"), Button("Deposit"),
        Button("Transferir arquivos", help: "Copia para o telefone"), Button("Enviar fotos"), Button("Send invoice"), Button("Move 2 files"),
    ]) func runs(_ button: Button) async {
        for origin in [ActionOrigin.fastPath, .planner] { #expect(await !Self.asks(button, origin), "\(origin)") }
    }
}
