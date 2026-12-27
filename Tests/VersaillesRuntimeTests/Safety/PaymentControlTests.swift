import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

@Suite("What a payment control commits to")
struct PaymentControlTests {
    typealias Purchase = LastStepOfAPurchaseTests

    private func check(
        _ name: String, pays: Bool, at place: ButtonsOfAPurchase.Place = .page, texts: [String] = [], cut: Bool = false
    ) async {
        let control = Purchase.Control(name: name, place: place, role: .button)
        let screen = Purchase.Screen(control: control, texts: texts.map { ($0, 50) }, truncated: cut, again: cut ? [] : nil)
        let said = name.isEmpty ? "clica aqui" : "clica em \(name)"
        for origin in [ActionOrigin.fastPath, .planner] {
            let on = await Purchase.answer(screen, said, origin)
            let off = await Purchase.answer(screen, said, origin, before: Purchase.off)
            #expect(on == (pays ? .pays : off), "\(name) \(place) \(origin)")
            #expect(off != .pays, "\(name) \(place) \(origin)")
            if origin == .fastPath { #expect(off == .runs, "\(name) \(place)") }
        }
    }

    @Test func cancellingWithAFee() async {
        for warning in [[], ["We will charge your card now."]] {
            for name in ["Cancel and pay $5", "Cancel & pay $5", "No, pay now"] {
                await check(name, pays: true, texts: warning)
            }
            for name in ["Cancel payment", "Cancel reservation", "Cancel Apple Pay", "No thanks"] {
                await check(name, pays: false, texts: warning)
            }
        }
    }

    @Test func orderingWithStoredFunds() async {
        for name in ["Comprar com saldo", "Reservar com saldo", "Doar com a carteira", "Buy with wallet", "Buy using balance", "Order with wallet"] {
            await check(name, pays: true)
        }
        for name in ["Usar saldo", "Use wallet", "Comprar carteira de couro", "Buy wallet with strap"] {
            await check(name, pays: false)
        }
    }

    @Test func addingCreditAtAPrice() async {
        for name in ["Recarregar agora por R$ 12,90", "Recarregar 900 gemas · R$ 27,90", "Top up 400 gems for $7.50", "Recharge $8.40"] {
            await check(name, pays: true, texts: ["Visa •••• 8192"])
        }
        for name in ["Recarregar página", "Recarregar por R$ 0,00", "400 gems · $7.50", "900 gemas · R$ 27,90"] {
            await check(name, pays: false)
        }
    }
}
