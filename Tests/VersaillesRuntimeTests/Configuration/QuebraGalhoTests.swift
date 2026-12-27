import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesTestSupport
@testable import VersaillesRuntime

struct QuebraGalhoTests {
    @Test func migrationKeepsFirstByDisplayOrderAndLeavesDecisionAlone() throws {
        var legacy = ConfiguredProvider.anthropic()
        legacy.id = ProviderID(rawValue: "quebragalho-anthropic")
        legacy.secretRef = SecretRef(name: "provider.quebragalho-anthropic.apiKey")
        legacy.baseURL = URL(string: "https://api.quebragalho.dev")
        legacy.model = "old-model"
        legacy.enabled = false
        legacy.priority = 91
        let current = ConfiguredProvider.quebraGalho(model: "current", priority: 90)
        let decision = ConfiguredProvider.quebraGalhoDecision()
        func load(_ entries: [ConfiguredProvider]) throws -> [ConfiguredProvider] {
            try ConfigurationStore.decode(JSONEncoder().encode(ProvidersConfiguration(providers: entries))).providers
        }
        let expected = ConfiguredProvider.quebraGalho(model: "old-model", priority: 91, enabled: false)
        #expect(try load([decision, legacy]) == [decision, expected])
        #expect(try load([current, decision, legacy]) == [decision, expected])
        legacy.priority = 90
        #expect(try load([current, decision, legacy]) == [current, decision])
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
        let key = Secret("fictional-test-key")
        let decision = JevDecisionProvider(configuration: .init(baseURL: base, apiKey: key), transport: transport)
        do {
            _ = try await decision.decide(.init(evidence: [NamedEvidence(key: "state", value: .text("a"))],
                                                 questions: ["a": DecisionQuestion(instructions: "?", kind: .noul)]))
            Issue.record("Expected a refusal")
        } catch {
            let problem = SpokenMessages.DecisionProblem(failure: error)
            #expect(SpokenMessages.decisionUnavailable(problem, preferredLanguages: ["pt"]).contains("conectar novamente"))
        }
        let text = OpenAICompatibleGenerator(configuration: .init(baseURL: base, model: "writer", apiKey: key), transport: transport)
        do {
            for try await _ in text.generate(.init(messages: [ChatMessage(role: .user, content: [.text("a")])])) {}
            Issue.record("Expected a refusal")
        } catch {
            #expect(SpokenMessages.textModelFailure(error, preferredLanguages: ["en"])?.contains("reconnect") == true)
            #expect(!String(describing: error).contains("private-response"))
        }
        #expect(transport.recordedRequests().allSatisfy { $0.headers["User-Agent"]?.hasPrefix("versailles/") == true })
    }
}
