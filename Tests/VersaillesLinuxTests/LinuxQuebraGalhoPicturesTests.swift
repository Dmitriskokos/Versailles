import Foundation
import Testing
import VersaillesProviders
@testable import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

private let service = "https://app.quebragalho.dev"
private let page = service + "/confirm?user_code=TEST-ABCD"
private let issued = "qg-sk-fake_for_testing"
private let both = #"{"id":"writer","type":"text"},{"id":"decider","type":"decision"}"#

private extension Bench {
    func serve() throws {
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
            (service + "/poll", 200, approved),
            (service + "/revoke", 204, ""),
            ("https://api.quebragalho.dev/v1/models", 200, #"{"data":[\#(both)]}"#),
        ] {
            transport.addResponse(HTTPResponse(statusCode: status, body: Data(body.utf8)), for: try #require(URL(string: address)))
        }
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
}

private struct Message: Encodable { var open: String, section: String? }

/// For the eye: the three states of the Linux card, as the window gets them.
@MainActor @Suite struct LinuxQuebraGalhoPicturesTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VERSAILLES_QG_PICTURES"] != nil), arguments: ["pt-BR", "en-US"])
    func statesForTheWindowToDraw(_ language: String) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["VERSAILLES_QG_PICTURES"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func write(_ bench: Bench, _ name: String) async throws {
            let line = try await JSONEncoder().encode(Message(open: SettingsLine.encode(bench.settings.lines), section: SettingsSection.providers.rawValue))
            try (line + Data("\n".utf8)).write(to: folder.appendingPathComponent("\(language)-quebragalho-\(name).json"))
        }
        func opened(waits: Bool) async throws -> Bench {
            let bench = try Bench(languages: [language]) {
                if !waits { $0.signInClock = RecordingClock() }
                $0.version = "9.8.7"
                $0.device = Here.says($0.device)
                $0.openSignIn = { _ in true }
            }
            try bench.serve()
            await bench.settings.show(welcome: false)
            return bench
        }
        let waiting = try await opened(waits: true)
        defer { waiting.end() }
        await waiting.take("provider.add\t", "provider.addKind:quebraGalho\t")
        try await write(waiting, "signed-out")
        await waiting.waitForTheCode()
        try await write(waiting, "code")
        let connected = try await opened(waits: false)
        defer { connected.end() }
        await connected.take("provider.add\t", "provider.addKind:quebraGalho\t", "provider.quebragalho.signIn\t")
        await connected.settled()
        try await write(connected, "connected")
    }
}
