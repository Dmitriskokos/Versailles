#if os(Linux)
import Foundation
import FoundationNetworking
import Testing
@testable import VersaillesProviders
import VersaillesTestServer

/// The crash itself needs a secure server and the libcurl of a new Ubuntu. What avoids it is seen anywhere: no used session goes away.
@Suite("Sessions that stay on Linux")
struct KeptSessionsTests {
    private final class Listener: NSObject, URLSessionDataDelegate, @unchecked Sendable {}

    @Test("A session let go stays, and who listened to it does not")
    func aSessionLetGoStays() async throws {
        let server = try LocalHTTPServer()
        defer { server.stop() }
        weak var listener: Listener?
        let used = {
            let own = Listener()
            listener = own
            return URLSession(configuration: .ephemeral, delegate: own, delegateQueue: nil)
        }()
        _ = try await used.data(from: server.url("/size"))
        #expect(!KeptSessions.shared.holds(used))
        used.letGo()
        #expect(KeptSessions.shared.holds(used))
        for _ in 0..<100_000 where listener != nil { await Task.yield() }
        #expect(listener == nil)
    }

    @Test("The sessions of a transport stay when it goes away")
    func theSessionsOfATransportStay() async throws {
        let server = try LocalHTTPServer()
        defer { server.stop() }
        var transport: URLSessionTransport? = URLSessionTransport(keepAlive: nil)
        weak var gone: URLSessionTransport?
        gone = transport
        try await read(#require(transport), server, resting: 1)
        let sessions = try [#require(transport?.session), #require(transport?.resting.first?.session)]
        transport = nil
        // Whoever told the end of the answer may still hold it.
        for _ in 0..<100_000 where gone != nil { await Task.yield() }
        #expect(gone == nil)
        #expect(sessions.allSatisfy(KeptSessions.shared.holds))
    }

    @Test("A fresh session is used again only when its old connection is too old to be")
    func aFreshSessionIsUsedAgainWhenItsConnectionIsTooOld() async throws {
        let server = try LocalHTTPServer()
        defer { server.stop() }
        let start = SuspendingClock().now
        let time = Moment(start)
        let transport = URLSessionTransport(keepAlive: nil)
        transport.now = { time.value }
        try await read(transport, server, resting: 1)
        let first = try #require(transport.resting.first?.session)

        // A near miss: libcurl would still use the connection the first one left.
        time.value = start + .seconds(118)
        try await read(transport, server, resting: 2)
        #expect(transport.resting.count == 2)

        time.value = start + .seconds(121)
        try await read(transport, server, resting: 2)
        #expect(transport.resting.count == 2)
        #expect(transport.resting.last?.session === first)
        #expect(transport.freshSessionsOpened == 3)
    }

    private final class Moment: @unchecked Sendable {
        private let lock = NSLock()
        private var moment: SuspendingClock.Instant
        init(_ moment: SuspendingClock.Instant) { self.moment = moment }
        var value: SuspendingClock.Instant {
            get { lock.withLock { moment } }
            set { lock.withLock { moment = newValue } }
        }
    }

    private func read(_ transport: URLSessionTransport, _ server: LocalHTTPServer, resting: Int) async throws {
        let answer = HTTPConnectionScope.$requiresFreshConnection.withValue(true) {
            transport.stream(HTTPRequest(url: server.url("/stream")))
        }
        for try await _ in answer {}
        // It rests as the answer ends, which is told on another thread.
        for _ in 0..<10_000 where transport.resting.count < resting { await Task.yield() }
    }
}
#endif
