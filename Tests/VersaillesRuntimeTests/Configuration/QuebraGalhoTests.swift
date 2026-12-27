import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesTestSupport
@testable import VersaillesRuntime

struct QuebraGalhoTests {
    private let shared = SharedKeyService.quebraGalho.secretRef

    private func legacy(_ model: String = "old-model", priority: Int = 84, enabled: Bool = true) -> ConfiguredProvider {
        var entry = ConfiguredProvider.anthropic()
        entry.id = ProviderID(rawValue: "quebragalho-anthropic")
        entry.secretRef = SecretRef(name: "provider.quebragalho-anthropic.apiKey")
        entry.baseURL = URL(string: "https://api.quebragalho.dev")
        (entry.model, entry.priority, entry.enabled) = (model, priority, enabled)
        return entry
    }

    /// A file with these entries, for the length of `body`.
    private func withFile(_ entries: [ConfiguredProvider], _ body: (ConfigurationStore) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ConfigurationStore(fileURL: folder.appendingPathComponent("providers.json"))
        try store.save(.init(providers: entries))
        try await body(store)
    }

    /// The option that is on stays, wherever it is in the list; alike, the one above, always in the current format.
    @Test(arguments: [
        // old: priority, on; current: priority, on; the model that stays
        (91, true, 90, true, "old-model"), (89, true, 90, true, "current"), (90, true, 90, true, "current"),
        (91, false, 90, true, "current"), (89, true, 90, false, "old-model"), (91, false, 90, false, "old-model"),
    ]) func migrationNeverErasesTheOptionThatIsOn(old: Int, oldIsOn: Bool, now: Int, nowIsOn: Bool, model: String) async throws {
        let current = ConfiguredProvider.quebraGalho(model: "current", priority: now, enabled: nowIsOn)
        let decision = ConfiguredProvider.quebraGalhoDecision()
        let kept = model == "current" ? current : .quebraGalho(model: model, priority: old, enabled: oldIsOn)
        try await withFile([current, decision, legacy(priority: old, enabled: oldIsOn)]) { store in
            let loaded = try #require(try await store.loadIfPresent(migratingKeysIn: InMemorySecretStore()))
            #expect(loaded.providers.filter { $0 != decision } == [kept])
            #expect(loaded.providers.contains(decision))
            #expect(try store.load() == loaded)
        }
    }

    @Test func migrationKeepsThePlaceOfAnOptionAlone() async throws {
        let decision = ConfiguredProvider.quebraGalhoDecision()
        try await withFile([decision, legacy(priority: 91, enabled: false)]) { store in
            let loaded = try await store.loadIfPresent(migratingKeysIn: InMemorySecretStore())
            #expect(loaded?.providers == [decision, .quebraGalho(model: "old-model", priority: 91, enabled: false)])
        }
        // Edited to another server: it is no QuebraGalho, and its key stays where it is.
        var proxy = legacy()
        proxy.baseURL = URL(string: "https://proxy.example")
        try await withFile([proxy]) { store in
            let loaded = try await store.loadIfPresent(migratingKeysIn: InMemorySecretStore())
            #expect(loaded?.providers == [proxy])
        }
    }

    /// Reading the file somewhere else and saving it again cannot lose the way to the old key.
    @Test func aPlainLoadLeavesTheMigrationForLater() async throws {
        let old = try #require(legacy().secretRef)
        let vault = InMemorySecretStore(secrets: [old: Secret("legacy")])
        try await withFile([legacy()]) { store in
            #expect(try store.load().providers == [legacy()])
            try store.save(store.load())
            #expect(try await store.loadIfPresent(migratingKeysIn: vault)?.providers.first?.secretRef == shared)
            #expect(try await vault.secret(for: shared) == Secret("legacy"))
        }
    }

    // MARK: - The shared reference at another address

    private func custom(_ address: String, anthropic: Bool = false) -> ConfiguredProvider {
        var entry = anthropic ? ConfiguredProvider.anthropic() : .openAI()
        entry.id = ProviderID(rawValue: "quebragalho")
        entry.baseURL = URL(string: address)
        entry.secretRef = shared
        return entry
    }

    /// Whatever the file says, Settings open: the entry gets a reference of its own, and the key of QuebraGalho never goes
    /// with it to another server.
    @Test(arguments: [
        ("https://api.quebragalho.dev", true, "qg-sk-fixture", true), ("https://api.quebragalho.dev/other", false, "qg-sk-fixture", true),
        ("https://proxy.example/v1", false, "qg-sk-fixture", false), ("https://api.quebragalho.dev:8443/v1", false, "qg-sk-fixture", false),
        ("https://proxy.example/v1", false, "key-of-the-proxy", true),
    ]) func anEntryAtAnotherAddressNeverStopsTheFile(address: String, anthropic: Bool, key: String, keepsKey: Bool) async throws {
        let entry = custom(address, anthropic: anthropic)
        let vault = InMemorySecretStore(secrets: [shared: Secret(key)])
        try await withFile([.anthropic(), entry]) { store in
            #expect(try store.load().providers.count == 2)
            let loaded = try #require(try await store.loadIfPresent(migratingKeysIn: vault))
            #expect(loaded.providers.map(\.id) == [ConfiguredProvider.anthropic().id, entry.id])
            let own = try #require(loaded.providers[1].secretRef)
            #expect(own != shared)
            #expect(ConfigurationValidator.validate(loaded.providers[1]) == nil)
            #expect(try await vault.secret(for: own) == (keepsKey ? Secret(key) : nil))
            #expect(try await store.loadIfPresent(migratingKeysIn: vault) == loaded)
        }
        // While the keychain refuses, the list opens all the same.
        struct Locked: SecretStore {
            func secret(for ref: SecretRef) async throws -> Secret? { throw VersaillesError.unsupported("locked") }
            func setSecret(_ secret: Secret, for ref: SecretRef) async throws { throw VersaillesError.unsupported("locked") }
            func removeSecret(for ref: SecretRef) async throws {}
        }
        try await withFile([entry]) { store in
            let loaded = try await store.loadIfPresent(migratingKeysIn: Locked())
            #expect(loaded?.providers == [entry])
        }
    }

    @Test func theOldOptionBringsItsKeyWhenTheSharedOneWasOfAnotherServer() async throws {
        let old = try #require(legacy().secretRef)
        let vault = InMemorySecretStore(secrets: [shared: Secret("key-of-the-proxy"), old: Secret("legacy")])
        try await withFile([custom("https://proxy.example/v1"), legacy()]) { store in
            let loaded = try #require(try await store.loadIfPresent(migratingKeysIn: vault))
            let own = try #require(loaded.providers[0].secretRef)
            #expect(try await vault.secret(for: own) == Secret("key-of-the-proxy"))
            #expect(loaded.providers[1].secretRef == shared)
            #expect(try await vault.secret(for: shared) == Secret("legacy"))
        }
    }

    @Test func theUsualPortWrittenOutIsTheSameAddress() async throws {
        var entry = ConfiguredProvider.quebraGalho()
        entry.baseURL = URL(string: "https://api.quebragalho.dev:443/v1")
        try await withFile([entry]) { store in
            let loaded = try store.load()
            #expect(loaded.providers == [.quebraGalho()])
        }
    }

    @Test(arguments: ["https://api.quebragalho.dev", "https://proxy.example/v1", "https://api.quebragalho.dev:443/v1"])
    func aProviderNamedAsTheServiceCanBeAdded(address: String) async throws {
        guard let url = URL(string: address) else { return }
        for anthropic in [true, false] {
            var list = ProvidersConfiguration()
            let added = anthropic ? try list.addAnthropicCompatible(displayName: "QuebraGalho", baseURL: url, model: "m")
                : try list.addOpenAICompatible(displayName: "QuebraGalho", baseURL: url, model: "m")
            #expect(added.secretRef != nil && ConfigurationValidator.validate(added) == nil)
            try await withFile(list.providers) { store in
                let loaded = try store.load()
                #expect(loaded.providers.map(\.secretRef) == [added.secretRef])
            }
        }
    }

    @Test func wholeKeyIsHiddenEvenWithoutWhitespace() {
        let text = PrivacyRedactor().redactText("prefixqg-sk-fake_test_suffix,qg-sk-demo!")
        #expect(text.text == "prefix<redacted:api-key>,<redacted:api-key>!")
    }
    @Test func onlyAnEmptyDestinationReceivesTheLegacyKey() async throws {
        for existing in [nil, Secret(""), Secret("keep-me")] {
            let destination = SharedKeyService.quebraGalho.secretRef
            let old = SecretRef(name: "provider.quebragalho-anthropic.apiKey")
            let vault = InMemorySecretStore(secrets: [old: Secret("legacy")])
            if let existing { try await vault.setSecret(existing, for: destination) }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let store = ConfigurationStore(fileURL: folder.appendingPathComponent("providers.json"))
            var legacy = ConfiguredProvider.anthropic()
            legacy.id = ProviderID(rawValue: "quebragalho-anthropic")
            legacy.baseURL = URL(string: "https://api.quebragalho.dev")
            legacy.secretRef = old
            try store.save(.init(providers: [legacy]))
            let loaded = try await store.loadIfPresent(migratingKeysIn: vault)
            #expect(loaded?.providers.first?.secretRef == destination)
            #expect(try await vault.secret(for: destination) == (existing == Secret("keep-me") ? existing : Secret("legacy")))
            try await vault.removeSecret(for: destination)
            _ = try await store.loadIfPresent(migratingKeysIn: vault)
            #expect(try await vault.secret(for: destination) == nil)
        }
    }

    /// The vault refuses while the Mac is locked, for example: the old option goes on as it was until the key can move.
    @Test func aRefusingVaultLeavesTheOldOptionForTheNextOpening() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ConfigurationStore(fileURL: folder.appendingPathComponent("providers.json"))
        let old = SecretRef(name: "provider.quebragalho-anthropic.apiKey")
        var legacy = ConfiguredProvider.anthropic()
        legacy.id = ProviderID(rawValue: "quebragalho-anthropic")
        legacy.baseURL = URL(string: "https://api.quebragalho.dev")
        legacy.secretRef = old
        try store.save(.init(providers: [legacy]))
        // Reads the environment and refuses every write.
        struct ReadOnly: SecretStore {
            func secret(for ref: SecretRef) async throws -> Secret? { ref.name.contains("anthropic") ? Secret("legacy") : nil }
            func setSecret(_ secret: Secret, for ref: SecretRef) async throws { throw VersaillesError.unsupported("locked") }
            func removeSecret(for ref: SecretRef) async throws {}
        }
        #expect(try await store.loadIfPresent(migratingKeysIn: ReadOnly())?.providers == [legacy])
        let vault = InMemorySecretStore(secrets: [old: Secret("legacy")])
        let destination = SharedKeyService.quebraGalho.secretRef
        #expect(try await store.loadIfPresent(migratingKeysIn: vault)?.providers.first?.secretRef == destination)
        #expect(try await vault.secret(for: destination) == Secret("legacy"))
    }

    @Test func aSharedKeyCannotBeSentToAnotherOrigin() async throws {
        var entry = ConfiguredProvider.quebraGalho()
        entry.baseURL = URL(string: "https://other.example/v1")
        let transport = MockHTTPTransport()
        let vault = InMemorySecretStore(secrets: [SharedKeyService.quebraGalho.secretRef: Secret("fixture")])
        let report = await ProviderConnectionTester(secretStore: vault, transport: transport).test(entry)
        #expect(report.failure == .invalidConfiguration)
        #expect(transport.recordedRequests().isEmpty)
    }

    @Test func a401OffersReconnectionForBothUses() async throws {
        let base = try #require(URL(string: "https://api.quebragalho.dev/v1"))
        let transport = MockHTTPTransport()
        for path in ["systemone", "chat/completions"] {
            transport.addResponse(.init(statusCode: 401, body: Data("private-response".utf8)), for: base.appending(path: path))
        }
        // One for each: a refused key is not sent twice.
        let keys = (0..<2).map { _ in Secret("fictional-test-key-" + UUID().uuidString) }
        let decision = JevDecisionProvider(configuration: .init(baseURL: base, apiKey: keys[0]), transport: transport)
        do {
            _ = try await decision.decide(.init(evidence: [NamedEvidence(key: "state", value: .text("a"))],
                                                 questions: ["a": DecisionQuestion(instructions: "?", kind: .noul)]))
            Issue.record("Expected a refusal")
        } catch {
            let problem = SpokenMessages.DecisionProblem(failure: error)
            #expect(SpokenMessages.decisionUnavailable(problem, preferredLanguages: ["pt"]).contains("conectar novamente"))
        }
        let text = OpenAICompatibleGenerator(configuration: .init(baseURL: base, model: "writer", apiKey: keys[1]), transport: transport)
        do {
            for try await _ in text.generate(.init(messages: [ChatMessage(role: .user, content: [.text("a")])])) {}
            Issue.record("Expected a refusal")
        } catch {
            #expect(SpokenMessages.textModelFailure(error, preferredLanguages: ["en"])?.contains("reconnect") == true)
            #expect(!String(describing: error).contains("private-response"))
        }
        #expect(transport.recordedRequests().count == 2)
        #expect(transport.recordedRequests().allSatisfy { $0.headers["User-Agent"]?.hasPrefix("versailles/") == true })
    }
}
