import Foundation
import Testing
import VersaillesCore
@testable import VersaillesProviders
import VersaillesTestSupport

@Suite("Basalt local decisions")
struct BasaltDecisionProviderTests {
    let questions = ["exists": DecisionQuestion(instructions: "Is the icon visible?", kind: .noul)]

    func envelope(_ text: String, reason: String = "stop") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["choices": [
            ["finish_reason": reason, "message": ["content": text]] as [String: Any]
        ]])
    }

    @Test func rejectsIncompleteAndInvalidDecisions() throws {
        let valid = #"{"answers":{"exists":{"noul":0.85}}}"#
        let result = try BasaltDecisionProvider.decode(envelope(valid), questions: questions)
        #expect(result["exists"] == .noul(0.85))
        for item in [
            #"{"answers":{}}"#,
            #"{"answers":{"exists":{"noul":true}}}"#,
            #"{"answers":{"exists":{"noul":1.1}}}"#,
            #"{"answers":{"exists":{"noul":1},"extra":{"score":1}}}"#,
            #"{"answers":{"exists":{"choice":"unknown"}}}"#
        ] {
            #expect(throws: VersaillesError.self) {
                try BasaltDecisionProvider.decode(envelope(item), questions: questions)
            }
        }
        #expect(throws: VersaillesError.self) {
            try BasaltDecisionProvider.decode(envelope(valid, reason: "length"), questions: questions)
        }
    }

    @Test func usesOnlyLocalChatEndpoint() async throws {
        let transport = MockHTTPTransport()
        let endpoint = try #require(URL(string: "http://127.0.0.1:8080/v1/chat/completions"))
        let response = try envelope(#"{"answers":{"exists":{"noul":0.98}}}"#)
        transport.addResponse(HTTPResponse(statusCode: 200, body: response), for: endpoint)
        let provider = BasaltDecisionProvider(key: Secret("fixture"), transport: transport)
        let image = ImagePayload(data: Data([1,2,3]), mimeType: "image/png", pixelWidth: 320, pixelHeight: 320)
        let result = try await provider.decide(.init(evidence: [.init(key: "screen", value: .image(image))], questions: questions))
        #expect(result.answers["exists"] == .noul(0.98))
        let recorded = transport.recordedRequests()
        #expect(recorded.count == 1)
        let request = try #require(recorded.first)
        #expect(request.url == endpoint)
        let body = try #require(request.body)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(payload["model"] as? String == "basalt")
        #expect(!String(decoding: body, as: UTF8.self).contains("fixture"))
    }
}
