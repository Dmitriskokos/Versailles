import Foundation

public protocol LoginItemSystem: Sendable {
    func status() throws -> LoginItem.Status
    func setEnabled(_ enabled: Bool) throws
}

/// A snapshot for General. Only a click writes, and even a successful write may still need approval.
public struct LoginItem: Sendable {
    public enum Status: Sendable { case off, on, requiresApproval, unavailable }

    private let system: (any LoginItemSystem)?
    private let languages: [String]
    public private(set) var status: Status = .unavailable
    private var failure: String?

    public init(system: (any LoginItemSystem)?, preferredLanguages: [String] = Locale.preferredLanguages) {
        self.system = system
        languages = preferredLanguages
        refresh()
    }

    public mutating func refresh() {
        failure = nil
        do { status = try system?.status() ?? .unavailable }
        catch {
            status = .off
            failure = say("O sistema não deixou consultar os itens de início.", "The system did not allow reading startup items.")
        }
    }

    public mutating func setEnabled(_ enabled: Bool) {
        guard let system, status != .unavailable else { return }
        var denied = false
        do { try system.setEnabled(enabled) }
        catch { denied = (error as? CocoaError)?.code == .fileWriteNoPermission }
        refresh()
        guard failure == nil, status != .requiresApproval, status != (enabled ? .on : .off) else { return }
        failure = denied
            ? say("O Versailles não tem permissão para alterar os itens de início.", "Versailles does not have permission to change startup items.")
            : say("O sistema não aceitou a mudança nos itens de início.", "The system did not accept the change to startup items.")
    }

    private func say(_ pt: String, _ en: String) -> String { appText(pt, en, preferredLanguages: languages) }

    public var title: String { say("Abrir junto com o computador", "Open with the computer") }
    public var openSettings: String { say("Abrir Itens de Início", "Open Login Items") }
    public var detail: String {
        if status == .requiresApproval {
            return say("O macOS está bloqueando. Libere em Ajustes do Sistema › Geral › Itens de Início.",
                       "macOS is blocking this. Allow it in System Settings › General › Login Items.")
        }
        return failure ?? say("Ao entrar na sua conta, o Versailles já fica pronto para o atalho, sem abrir janela.",
                              "When you sign in, Versailles is ready for the shortcut, with no window.")
    }
}
