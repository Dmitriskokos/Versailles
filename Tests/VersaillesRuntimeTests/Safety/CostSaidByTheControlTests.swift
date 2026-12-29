import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// A fee to give something up, a warning under a free label and a question after a status are payments too.
@Suite("A cost said by the control")
struct CostSaidByTheControlTests {
    typealias Button = MoneyOnTheControlTests.Button

    static let costing: [Button] = [
        Button("Cancel and be charged $5"), Button("Cancel for $5"), Button("Cancelar e ser cobrado R$ 5"), Button("Cancelar por R$ 5"),
        Button("Cancelar reserva · multa de R$ 20"), Button("Cancel · $5 fee"), Button("Cancelar · não reembolsável, taxa de R$ 20"),
        Button("Cancelar o pedido por R$ 0,99"), Button("Cancel order for $5"), Button("Cancelar a assinatura por onze reais"),
        Button("Cancelar por 5 pesos"), Button("Cancelar o pedido por cinco pesos"),
        Button("Continuar grátis", help: "We will charge your card now."), Button("Continuar grátis", help: "Será cobrado agora"),
        Button("Continue for free", help: "We will charge your card now."), Button("Transferir onze reais para Ana"),
    ]

    @Test(arguments: costing) func asks(_ button: Button) async {
        for origin in [ActionOrigin.fastPath, .planner] { #expect(await MoneyOnTheControlTests.asks(button, origin), "\(origin)") }
    }

    @Test(arguments: [
        Button("Cancel Apple Pay"), Button("Cancelar reserva"), Button("Cancelar pedido de R$ 50"), Button("Cancel order · $50 refunded"),
        Button("Cancelar por engano o pedido de R$ 50"), Button("Cancel the order for Ana · $50 refunded"),
        Button("Cancelar reserva de R$ 50 — você não será cobrado"), Button("Cancel booking of $50 · you won't be charged"), Button("Cancelar sem multa · R$ 50"),
        Button("Continuar grátis", help: "Você não será cobrado"), Button("Transferir onze fotos"), Button("Transfer eleven files"),
        Button("Transferir conversas para Android"), Button("Transfer chats"), Button("Transfer twenty photos"),
    ]) func runs(_ button: Button) async {
        for origin in [ActionOrigin.fastPath, .planner] { #expect(await !MoneyOnTheControlTests.asks(button, origin), "\(origin)") }
    }
}
