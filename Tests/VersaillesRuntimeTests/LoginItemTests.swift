import Foundation
import Testing
import VersaillesRuntime

struct LoginItemTests {
    private final class System: LoginItemSystem, @unchecked Sendable {
        private let lock = NSLock()
        private var current: LoginItem.Status = .off
        let result: LoginItem.Status?
        init(_ result: LoginItem.Status? = nil) { self.result = result }
        func status() -> LoginItem.Status { lock.withLock { current } }
        func setEnabled(_ enabled: Bool) {
            lock.withLock { current = enabled ? result ?? .on : .off }
        }
    }

    @Test func openingOnlyReadsTheSystem() {
        let system = System()
        var item = LoginItem(system: system, preferredLanguages: ["pt-BR"])
        #expect(item.status == .off)
        #expect(item.title == "Abrir junto com o computador")
        #expect(item.detail == "Ao entrar na sua conta, o Versailles já fica pronto para o atalho, sem abrir janela.")
        system.setEnabled(true)
        item.refresh()
        #expect(item.status == .on)
        item.setEnabled(false)
        #expect(system.status() == .off)
        item.setEnabled(true)
        #expect(system.status() == .on)
        system.setEnabled(false)
        item.refresh()
        #expect(item.status == .off)
        #expect(LoginItem(system: nil).status == .unavailable)
    }

    @Test func aWriteThatDidNotStickDoesNotTurnTheSwitchOn() {
        var item = LoginItem(system: System(.off), preferredLanguages: ["en"])
        #expect(item.title == "Open with the computer")
        let original = item.detail
        #expect(original == "When you sign in, Versailles is ready for the shortcut, with no window.")
        item.setEnabled(true)
        #expect(item.status == .off)
        #expect(item.detail != original)
        item.refresh()
        #expect(item.detail == original)
    }

    @Test func approvalIsNotSuccessOrAWriteFailure() {
        var item = LoginItem(system: System(.requiresApproval), preferredLanguages: ["pt"])
        item.setEnabled(true)
        #expect(item.status == .requiresApproval)
        #expect(item.detail == "O macOS está bloqueando. Libere em Ajustes do Sistema › Geral › Itens de Início.")
    }
}
