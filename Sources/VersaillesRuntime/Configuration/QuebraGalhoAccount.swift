import Foundation
import Observation
import VersaillesCore
import VersaillesProviders

@MainActor @Observable
public final class QuebraGalhoAccount {
    public enum Phase: Equatable {
        case signedOut, starting, waiting(QuebraGalhoSignIn.Approval), connected(String), signingOut, reconnect
        case failed(QuebraGalhoSignIn.Failure)
    }

    public private(set) var phase: Phase = .signedOut
    public private(set) var catalog: [ProviderModelInfo]?
    public private(set) var notice: String?
    public var connected: Bool {
        if case .connected = phase { return true }
        return false
    }

    private let client: QuebraGalhoSignIn
    private let defaults: UserDefaults
    private let open: (URL) -> Void
    private let changed: () async -> Void
    private var work: Task<Void, Never>?
    private static let nameKey = "quebraGalho.signIn.name"

    public init(client: QuebraGalhoSignIn, defaults: UserDefaults, open: @escaping (URL) -> Void,
                changed: @escaping () async -> Void = {}) {
        self.client = client
        self.defaults = defaults
        self.open = open
        self.changed = changed
    }

    public func load() async {
        guard work == nil, let name = defaults.string(forKey: Self.nameKey) else { return }
        guard let key = try? await client.secrets.secret(for: QuebraGalhoSignIn.reference), !key.reveal().isEmpty else {
            if work == nil { phase = .reconnect }
            return
        }
        guard work == nil, !Task.isCancelled else { return }
        phase = .connected(name)
        await refreshModels()
    }

    public func signIn<C: Clock>(clock: C) where C.Duration == Duration {
        guard work == nil else { return }
        notice = nil
        phase = .starting
        work = Task {
            defer { work = nil }
            do {
                let name = try await client.signIn(clock: clock) { approval in
                    phase = .waiting(approval)
                    open(approval.link)
                }
                defaults.set(name, forKey: Self.nameKey)
                phase = .connected(name)
                await changed()
                if !Task.isCancelled { await refreshModels() }
            } catch {
                if !Task.isCancelled { phase = .failed(error as? QuebraGalhoSignIn.Failure ?? .unavailable) }
            }
        }
    }

    public func cancel() {
        switch phase {
        case .starting, .waiting:
            work?.cancel()
            phase = .signedOut
        case .connected: work?.cancel()
        default: break
        }
    }

    public func reopen() {
        if case let .waiting(approval) = phase { open(approval.link) }
    }

    public func requireReconnect() {
        guard work == nil else { return }
        catalog = nil
        phase = .reconnect
    }

    public func signOut() {
        guard work == nil, connected else { return }
        let before = phase
        phase = .signingOut
        work = Task {
            defer { work = nil }
            do {
                let confirmed = try await client.signOut()
                forgetLogin()
                if !confirmed {
                    notice = appText("A chave foi apagada deste aparelho. Revogue-a também no painel do QuebraGalho.",
                                     "The key was removed from this device. Revoke it in the QuebraGalho dashboard too.")
                }
                await changed()
            } catch {
                phase = before
                notice = appText("Não foi possível apagar a chave deste aparelho.", "Couldn’t remove the key from this device.")
            }
        }
    }

    public func forgetLogin() {
        defaults.removeObject(forKey: Self.nameKey)
        phase = .signedOut
        catalog = nil
        notice = nil
    }

    public func refreshModels() async {
        guard connected else { return }
        notice = nil
        let result = await client.catalog()
        guard connected, !Task.isCancelled else { return }
        switch result {
        case .loaded(let models): catalog = models
        case .unavailable(let report):
            catalog = nil
            if report.httpStatus == 401 { phase = .reconnect }
            else { notice = appText("Não foi possível listar os modelos.", "Couldn’t load the models.") }
        }
    }

    public func models(for entry: ConfiguredProvider) -> [String] {
        (catalog ?? []).filter { $0.serves(entry) }.map(\.id)
    }

    public func selection(for entry: ConfiguredProvider) -> String? {
        let names = models(for: entry)
        return names.contains(entry.model) ? entry.model : names.first
    }

    func settle() async { await work?.value }
}
