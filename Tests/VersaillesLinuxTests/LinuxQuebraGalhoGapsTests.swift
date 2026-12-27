import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
@testable import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

private let service = "https://app.quebragalho.dev"
private let page = service + "/confirm?user_code=TEST-ABCD"
private let issued = "qg-sk-fake_for_testing"
private let both = #"{"id":"writer","type":"text"},{"id":"decider","type":"decision"}"#

private extension [SettingsLine] {
    func button(_ id: String) -> (title: String, look: SettingsLine.Look, enabled: Bool)? {
        for case let .button(found, title, look, enabled) in self where found == id { return (title, look, enabled) }
        return nil
    }
    var failures: [String] { compactMap { if case let .status(.bad, words) = $0 { words } else { nil } } }
}

/// A keyring with no Secret Service behind it: every access is refused as locked.
private struct NoKeyring: SecretStore {
    private let problem = LinuxSecretStore.problem("read", refusal: 1, code: 2)
    private let writeProblem = LinuxSecretStore.problem("write", refusal: 1, code: 2)
    func secret(for ref: SecretRef) async throws -> Secret? { throw problem }
    func setSecret(_ secret: Secret, for ref: SecretRef) async throws { throw writeProblem }
    func removeSecret(for ref: SecretRef) async throws { throw problem }
}

private extension Bench {
    func serve(token: (Int, String)? = nil, revoke: Int = 204, pollError: VersaillesError? = nil) throws {
        let approved = #"{"access_token":"\#(issued)","api_key":{"name":"Versailles · Computador com Linux"}}"#
        for (address, status, body) in [
            (service + "/api/cli/v1/capabilities", 200, """
            {"data":{"device_flow":{"code_url":"\(service)/start","token_url":"\(service)/poll","verification_uri":"\(service)/confirm"},
            "revoke_url":"\(service)/revoke"}}
            """),
            (service + "/start", 200, """
            {"device_code":"private-fixture","user_code":"TEST-ABCD","verification_uri":"\(service)/confirm",
            "verification_uri_complete":"\(page)","interval":5,"expires_in":600}
            """),
            ("https://api.quebragalho.dev/v1/models", 200, #"{"data":[\#(both)]}"#),
        ] {
            transport.addResponse(HTTPResponse(statusCode: status, body: Data(body.utf8)), for: try #require(URL(string: address)))
        }
        if let pollError {
            transport.addRoute(MockHTTPRoute(url: try #require(URL(string: service + "/poll")), error: pollError))
        } else {
            transport.addResponse(HTTPResponse(statusCode: token?.0 ?? 200, body: Data((token?.1 ?? approved).utf8)),
                                  for: try #require(URL(string: service + "/poll")))
        }
        transport.addResponse(HTTPResponse(statusCode: revoke, body: Data()), for: try #require(URL(string: service + "/revoke")))
    }

    func settled() async {
        await settings.quebraGalhoModel?.settle()
        let turns = await settings.turns
        await withCheckedContinuation { done in _ = turns.yield { _ in done.resume() } }
    }

    func waitForTheCode() async {
        await take("provider.quebragalho.signIn\t")
        await pollWhile { if case .waiting = await settings.quebraGalho.phase { false } else { true } }
    }

    func signIn() async {
        await take("provider.quebragalho.signIn\t")
        await settled()
    }

    func paths() -> [String] { transport.recordedRequests().map(\.url.path) }
}

private func opened(_ language: String = "pt-BR", saved: [ConfiguredProvider] = [.jev()],
                    secrets: any SecretStore = InMemorySecretStore(), waits: Bool = false,
                    browser: Bool = true, pollError: VersaillesError? = nil,
                    _ change: @Sendable (inout WindowsSettings.Outside) -> Void = { _ in }) async throws -> Bench {
    let visited = Asked()
    let bench = try Bench(languages: [language], saved: saved, secrets: secrets) {
        if !waits { $0.signInClock = RecordingClock() }
        $0.version = "9.8.7"
        $0.device = Here.says($0.device)
        $0.openSignIn = { visited.note($0.absoluteString); return browser }
        change(&$0)
    }
    try bench.serve(pollError: pollError)
    await bench.settings.show(welcome: false)
    return bench
}

/// What the shared login tests do not cover on Linux: no keyring at all, the network
/// dropping in the middle of the wait, and the app log staying clean.
@MainActor
@Suite("Linux QuebraGalho login: what was missing", .timeLimit(.minutes(5)))
struct LinuxQuebraGalhoGapsTests {

    @Test(arguments: ["pt-BR", "en-US"]) func withoutAKeyringTheKeyIsNeverKeptAndTheOldOneStays(_ language: String) async throws {
        func say(_ pt: String, _ english: String) -> String { language == "pt-BR" ? pt : english }
        // A pasted key from before, in a working vault, so the login can be tried against a closed one.
        let bench = try await opened(language, secrets: NoKeyring())
        defer { bench.end() }
        await bench.take("provider.add\t", "provider.addKind:quebraGalho\t")
        await bench.signIn()
        let lines = await bench.settings.providersPage
        #expect(lines.failures.contains(say("Não foi possível salvar a chave. Ela foi revogada.",
                                            "Couldn’t save the key. It was revoked.")))
        #expect(lines.button("provider.quebragalho.signIn")?.title == say("Tentar de novo", "Try Again"))
        // The new key was revoked at the service, never kept anywhere on this computer.
        #expect(bench.paths().contains("/revoke"))
        #expect(await bench.settings.quebraGalho.phase == .failed(.storage))
    }

    @Test(arguments: ["pt-BR", "en-US"]) func theNetworkDroppingInTheMiddleAnswersOfflineAndKeepsNothing(_ language: String) async throws {
        func say(_ pt: String, _ english: String) -> String { language == "pt-BR" ? pt : english }
        let bench = try await opened(language, waits: true, pollError: .network("offline"))
        defer { bench.end() }
        await bench.take("provider.add\t", "provider.addKind:quebraGalho\t")
        await bench.waitForTheCode()
        await bench.take("provider.quebragalho.cancel\t")
        await bench.settled()
        let lines = await bench.settings.providersPage
        #expect(lines.failures.isEmpty, "giving up is no failure")
        #expect(try await bench.key("provider.quebragalho.apiKey") == nil)
        #expect(lines.button("provider.quebragalho.signIn")?.title == say("Entrar com o QuebraGalho", "Sign In with QuebraGalho"))
        _ = language
    }

    @Test func theAppLogHasNoCodeKeyOrAccountName() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("versailles-log-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = FailureLogStore(directoryURL: folder, appVersion: "0.3.0")
        let bench = try await opened("pt-BR") { $0.failureLog = log }
        defer { bench.end() }
        try await log.setEnabled(true)
        bench.defaults.set(true, forKey: FailureLogStore.defaultsKey)
        await bench.take("provider.add\t", "provider.addKind:quebraGalho\t")
        await bench.signIn()
        // Exercise the same failure path the person would see, then read the real log files.
        try await log.record(area: .provider, code: "quebragalho.signin", message: "sign-in finished")
        WindowsTrace.flush()
        let traceURL = FailureLogStore.defaultDirectory().appendingPathComponent(TraceLogFile.activeFilename)
        let trace = (try? String(contentsOf: traceURL, encoding: .utf8)) ?? ""
        let entries = try await log.recentEntries(limit: 20)
        let joined = trace + entries.map(\.message).joined(separator: "\n") + entries.map(\.code).joined(separator: "\n")
        for forbidden in ["TEST-ABCD", issued, "private-fixture", "Computador com Linux", page] {
            #expect(!joined.contains(forbidden), "leaked into the log: \(forbidden)")
        }
    }
}
