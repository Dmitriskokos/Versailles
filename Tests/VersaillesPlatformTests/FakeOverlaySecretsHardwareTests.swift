import Foundation
import Testing
@testable import VersaillesPlatform
import VersaillesCore

@Test func environmentSecretStoreFollowsTheContract() async throws {
    let ref = SecretRef(name: "provider.jev.apiKey")
    let environment = EnvironmentSecretStore(environment: ["VERSAILLES_TYPESAFE_API_KEY": "fake-test-value"])

    #expect(try await environment.secret(for: ref)?.reveal() == "fake-test-value")
    #expect(try await environment.secret(for: SecretRef(name: "unknown")) == nil)
    do {
        try await environment.setSecret(Secret("x"), for: ref)
        Issue.record("Expected environment secret writes to be unsupported")
    } catch {
        #expect(error is VersaillesError)
    }
}

@Test func environmentSecretStoreDistinguishesUnmappedMissingAndPresentReferences() {
    let store = EnvironmentSecretStore(environment: [
        "VERSAILLES_TYPESAFE_API_KEY": "present-secret",
        "VERSAILLES_GEMINI_API_KEY": "",
    ])

    #expect(store.status(for: SecretRef(name: "provider.new.apiKey")) == .unmapped)
    #expect(store.status(for: SecretRef(name: "provider.gemini.apiKey")) == .missing(variable: "VERSAILLES_GEMINI_API_KEY"))
    #expect(store.status(for: SecretRef(name: "provider.jev.apiKey")) == .present(variable: "VERSAILLES_TYPESAFE_API_KEY"))
}

@Test func environmentSecretStoreMapsAllVersaillesKeysAndIgnoresLegacyNames() async throws {
    let references = [
        ("provider.jev.apiKey", "VERSAILLES_TYPESAFE_API_KEY"),
        ("provider.gemini.apiKey", "VERSAILLES_GEMINI_API_KEY"),
        ("provider.openrouter.apiKey", "VERSAILLES_OPENROUTER_API_KEY"),
        ("provider.quebragalho.apiKey", "VERSAILLES_QUEBRAGALHO_API_KEY"),
        ("provider.quebragalho-anthropic.apiKey", "VERSAILLES_QUEBRAGALHO_API_KEY"),
        ("provider.opencode.apiKey", "VERSAILLES_OPENCODE_API_KEY"),
        ("provider.openai.apiKey", "OPENAI_API_KEY"),
        ("provider.anthropic.apiKey", "ANTHROPIC_API_KEY"),
    ]
    var environment: [String: String] = [
        "TYPESAFE_API_KEY": "legacy-typesafe",
        "GEMINI_API_KEY": "legacy-gemini",
        "OPENROUTER_API_KEY": "legacy-openrouter",
        "QUEBRAGALHO_API_KEY": "legacy-quebragalho",
    ]
    for (_, variable) in references {
        environment[variable] = "value-for-\(variable)"
    }
    let store = EnvironmentSecretStore(environment: environment)

    for (name, variable) in references {
        let ref = SecretRef(name: name)
        #expect(EnvironmentSecretStore.environmentVariable(for: ref) == variable)
        #expect(store.status(for: ref) == .present(variable: variable))
        #expect(try await store.secret(for: ref)?.reveal() == "value-for-\(variable)")
    }

    let legacyOnly = EnvironmentSecretStore(environment: [
        "TYPESAFE_API_KEY": "legacy-typesafe",
        "GEMINI_API_KEY": "legacy-gemini",
        "OPENROUTER_API_KEY": "legacy-openrouter",
        "QUEBRAGALHO_API_KEY": "legacy-quebragalho",
    ])
    for (name, variable) in references {
        let ref = SecretRef(name: name)
        #expect(legacyOnly.status(for: ref) == .missing(variable: variable))
        #expect(try await legacyOnly.secret(for: ref) == nil)
    }
}
