import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesTestSupport
@testable import VersaillesRuntime

private actor DeviceServer: HTTPTransport {
    private(set) var requests: [HTTPRequest] = []
    var queue: [HTTPResponse?]
    init(_ queue: [HTTPResponse?]) { self.queue = queue }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard !queue.isEmpty else { throw URLError(.badServerResponse) }
        guard let response = queue.removeFirst() else { throw URLError(.notConnectedToInternet) }
        return response
    }

    nonisolated func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

@MainActor
struct QuebraGalhoSignInTests {
    private let vault = InMemorySecretStore()
    private let clock = RecordingClock()
    private let ref = SharedKeyService.quebraGalho.secretRef
    private let host = "https://app.quebragalho.dev"
    private let issued = Secret("qg-sk-fake_for_testing")
    private var discovery: HTTPResponse {
        response(200, """
        {"data":{"device_flow":{"code_url":"\(host)/start","token_url":"\(host)/poll","verification_uri":"\(host)/confirm"},
        "revoke_url":"\(host)/revoke"}}
        """)
    }
    private var code: HTTPResponse {
        response(200, """
        {"device_code":"private-fixture","user_code":"TEST-ABCD","verification_uri":"\(host)/confirm",
        "verification_uri_complete":"\(host)/confirm?user_code=TEST-ABCD","interval":3,"expires_in":900}
        """)
    }
    private var success: HTTPResponse {
        response(200, """
        {"access_token":"\(issued.reveal())","api_key":{"name":"Versailles · Mac"},"api_base_url":"https://other.example"}
        """)
    }

    private func response(_ status: Int, _ body: String = "", retry: String? = nil) -> HTTPResponse {
        HTTPResponse(statusCode: status, headers: retry.map { ["retry-after": $0] } ?? [:], body: Data(body.utf8))
    }

    private func client(_ server: DeviceServer, store: (any SecretStore)? = nil) -> QuebraGalhoSignIn {
        QuebraGalhoSignIn(secrets: store ?? vault, transport: server, version: "test", device: "Mac")
    }

    @Test func waitAndRetryUntilApproval() async throws {
        let server = DeviceServer([
            discovery, code, response(400, #"{"error":"authorization_pending"}"#), nil,
            response(400, #"{"error":"slow_down","interval":12}"#),
            response(429, #"{"error":"slow_down"}"#, retry: "18"),
            response(429, #"{"error":"rate_limited"}"#, retry: "2"), success,
        ])
        var shown: [QuebraGalhoSignIn.Approval] = []
        let name = try await client(server).signIn(clock: clock) { shown.append($0) }
        #expect(name == "Versailles · Mac")
        #expect(shown.map(\.code) == ["TEST-ABCD"])
        #expect(shown.first?.link.absoluteString == host + "/confirm?user_code=TEST-ABCD")
        #expect(try await vault.secret(for: ref) == issued)
        #expect(clock.sleeps == [3, 3, 3, 12, 18, 12].map { Duration.seconds($0) })
        let sent = await server.requests
        #expect(sent.first?.url.absoluteString == host + "/api/cli/v1/capabilities")
        #expect(sent.allSatisfy { $0.headers["User-Agent"] == "versailles/test" && $0.headers["Authorization"] == nil })
        let bodies = try sent.dropFirst().map { try JSONDecoder().decode([String: String].self, from: #require($0.body)) }
        #expect(bodies.first == ["client_id": "versailles", "device_label": "Mac", "scope": "inference"])
        #expect(bodies.last?["grant_type"] == "urn:ietf:params:oauth:grant-type:device_code")
        #expect(bodies.last?["device_code"] == "private-fixture")
        #expect(!String(reflecting: sent).contains("private-fixture"))
    }

    @Test func terminalFailuresNeverEchoTheResponse() async {
        for (status, value, expected) in [
            (400, "access_denied", QuebraGalhoSignIn.Failure.denied), (400, "expired_token", .expired),
            (401, "invalid_client", .unavailable), (400, "unexpected", .unavailable), (307, "moved", .unavailable),
        ] {
            let server = DeviceServer([discovery, code, response(status, """
            {"error":"\(value)","error_description":"private-fixture"}
            """)])
            await #expect(throws: expected) { try await client(server).signIn(clock: clock) { _ in } }
            #expect(await server.requests.count == 3)
        }
    }

    @Test func invalidGrantStartsAnotherCodeWithoutUsingTheOldOne() async throws {
        let server = DeviceServer([discovery, code, response(400, #"{"error":"invalid_grant"}"#), code, success])
        var attempts = 0
        _ = try await client(server).signIn(clock: clock) { _ in attempts += 1 }
        #expect(attempts == 2)
        #expect(await server.requests.map(\.url.path).suffix(4) == ["/start", "/poll", "/start", "/poll"])
    }

    @Test func tenMinutesEvenIfServiceOffersLonger() async {
        let server = DeviceServer([discovery, code, response(429, retry: "9999")])
        await #expect(throws: QuebraGalhoSignIn.Failure.expired) { try await client(server).signIn(clock: clock) { _ in } }
        #expect(clock.totalSlept == .seconds(600))
        #expect(await server.requests.count == 3)
    }

    @Test func invalidAddressesStopBeforeSendingOrOpeningAnything() async {
        for bad in ["http://quebragalho.dev", "https://notquebragalho.dev", "https://quebragalho.dev.example", "https://a@quebragalho.dev"] {
            for index in [0, 1] {
                var replies = [discovery, code]
                replies[index].body = Data(String(decoding: replies[index].body, as: UTF8.self).replacingOccurrences(of: host, with: bad).utf8)
                let server = DeviceServer(replies)
                await #expect(throws: QuebraGalhoSignIn.Failure.unavailable) {
                    try await client(server).signIn(clock: clock) { _ in Issue.record("Unexpected browser request") }
                }
                #expect(await server.requests.count == index + 1)
            }
        }
    }

    @Test func signOutRemovesOnlyAfterRevocationOrWarnsOffline() async throws {
        for status in [204, 401, 503, 0] {
            let server = DeviceServer([status == 0 ? nil : discovery, response(status)])
            try await vault.setSecret(issued, for: ref)
            let revoked = try await client(server).signOut()
            #expect(revoked == [204, 401].contains(status))
            #expect(try await vault.secret(for: ref) == nil)
            if status != 0 {
                let last = await server.requests.last
                #expect(last?.url.path == "/revoke")
                #expect(last?.method == "POST")
                #expect(last?.headers["Authorization"] == "Bearer " + issued.reveal())
            }
        }
    }

    @Test func failedSaveRevokesImmediately() async {
        let server = DeviceServer([discovery, code, success, response(204)])
        await #expect(throws: QuebraGalhoSignIn.Failure.storage) {
            try await client(server, store: EnvironmentSecretStore(environment: [:])).signIn(clock: clock) { _ in }
        }
        #expect(await server.requests.last?.url.path == "/revoke")
    }

    @Test func revokeAddressCannotBeAnotherSubdomain() async throws {
        var other = discovery
        other.body = Data(String(decoding: other.body, as: UTF8.self)
            .replacingOccurrences(of: host + "/revoke", with: "https://other.quebragalho.dev/revoke").utf8)
        let server = DeviceServer([other, response(204)])
        try await vault.setSecret(issued, for: ref)
        #expect(try await !client(server).signOut())
        #expect(await server.requests.count == 1)
        #expect(try await vault.secret(for: ref) == nil)
    }

    @Test func cancellingWhileWaitingStopsTheNextPoll() async throws {
        let server = DeviceServer([discovery, code, success])
        let operation = Task {
            try await client(server).signIn(clock: clock) { approval in
                #expect(approval.spokenCode == "T E S T - A B C D")
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await operation.value }
        #expect(await server.requests.count == 2)
        #expect(try await vault.secret(for: ref) == nil)
    }

    @Test func theSameLoginSuppliesBothCatalogsAndSurvivesReopening() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let list = response(200, """
        {"data":[{"id":"z-first","type":"text"},{"id":"a-second","type":"text"},
        {"id":"decide","type":"decision"},{"id":"hidden","type":"image"}]}
        """)
        let server = DeviceServer([discovery, code, success, list, response(401)])
        var links: [URL] = []
        let account = QuebraGalhoAccount(client: client(server), defaults: defaults, open: { links.append($0) })
        account.signIn(clock: clock)
        await account.settle()
        #expect(account.phase == .connected("Versailles · Mac"))
        #expect(links.count == 1)
        #expect(account.models(for: .quebraGalho()) == ["z-first", "a-second"])
        #expect(account.models(for: .quebraGalhoDecision()) == ["decide"])
        #expect(account.selection(for: .quebraGalho(model: "a-second")) == "a-second")
        #expect(account.selection(for: .quebraGalho(model: "missing")) == "z-first")
        let request = try #require(await server.requests.last)
        #expect(request.url.absoluteString == "https://api.quebragalho.dev/v1/models")
        #expect(request.headers["Authorization"] == "Bearer " + issued.reveal())
        let reopened = QuebraGalhoAccount(client: client(server), defaults: defaults, open: { _ in Issue.record("Unexpected login") })
        await reopened.load()
        #expect(reopened.phase == .reconnect)
        #expect(reopened.models(for: .quebraGalho()).isEmpty)
    }

    @Test func approvalLinkCannotCarryPrivateFields() async {
        for replacement in ["user_code=TEST-ABCD&device_code=private-fixture", "user_code=OTHER", "access_token=qg-sk-fake"] {
            var challenge = code
            challenge.body = Data(String(decoding: code.body, as: UTF8.self)
                .replacingOccurrences(of: "user_code=TEST-ABCD", with: replacement).utf8)
            let server = DeviceServer([discovery, challenge])
            await #expect(throws: QuebraGalhoSignIn.Failure.unavailable) {
                try await client(server).signIn(clock: clock) { _ in Issue.record("Unsafe link") }
            }
            #expect(await server.requests.count == 2)
        }
    }

    @Test func aNewLoginDiscoversAgainAndWorksAfterAnOfflineStart() async throws {
        let server = DeviceServer([nil, discovery, code, success])
        let flow = client(server)
        await #expect(throws: QuebraGalhoSignIn.Failure.offline) {
            try await flow.signIn(clock: clock) { _ in Issue.record("Unexpected approval") }
        }
        _ = try await flow.signIn(clock: clock) { _ in }
        let requests = await server.requests
        #expect(requests.prefix(2).allSatisfy { $0.method == "GET" && $0.url.path.hasSuffix("/capabilities") })
    }

    @Test func shorterLifetimeAndMissingSlowDownInterval() async {
        var short = code
        short.body = Data(String(decoding: code.body, as: UTF8.self).replacingOccurrences(of: "900", with: "12").utf8)
        let server = DeviceServer([discovery, short, response(400, #"{"error":"slow_down"}"#), nil])
        await #expect(throws: QuebraGalhoSignIn.Failure.expired) {
            try await client(server).signIn(clock: clock) { _ in }
        }
        #expect(clock.sleeps == [.seconds(3), .seconds(8), .seconds(1)])
    }
}
