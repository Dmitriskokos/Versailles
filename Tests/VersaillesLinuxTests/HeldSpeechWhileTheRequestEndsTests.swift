import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// What is said with the shortcut held while the request before still ends: it is kept, done in its turn, and asked about first
/// when it waited too long.
extension HoldToTalkTests {
    /// How loud each piece of 10 ms was that went to who writes it down.
    private static func pieces(sentBy app: App) throws -> [Int16] {
        let body = try #require(app.transport.recordedRequests().last?.body), mark = try #require(body.range(of: Data("data".utf8)))
        let count = body[mark.upperBound..<mark.upperBound + 4].reversed().reduce(0) { $0 << 8 | Int($1) }
        let bytes = [UInt8](body[(mark.upperBound + 4)...].prefix(count))
        return stride(from: 0, to: bytes.count - 1, by: 320).map { Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8) }
    }
    private static let said: Int16 = 12_000

    /// The request before takes its time in the hands: what the person says meanwhile is kept, and heard whole after it.
    @Test func whatWaitsForItsTurnIsHeardWhole() async throws {
        let app = try await App(hears: "abra a calculadora")
        app.hands.gate.shut()
        defer { app.hands.gate.open() }
        let before = Task { await app.assembly.submitText("abra a calculadora") }
        try await eventually("it is being done") { app.hands.gate.isReached }
        app.assembly.tail.beginAtThePress(at: app.press)
        app.assembly.listening.holdBegins()
        await app.assembly.listening.openAhead(WindowsHoldToTalk.inputOfARequest)
        app.say([Int16](repeating: Self.said, count: 80))
        app.assembly.tail.endAtTheRelease(at: app.press + 800_000_000)
        app.assembly.listening.holdEnds()
        let waits = Gate()
        waits.shut()
        defer { waits.open() }
        async let listens = app.assembly.listenForTheBar(held: true, inTurn: { end in
            await waits.isPassed()
            await end()
            return true
        })
        try await eventually("it waits") { waits.isReached }
        waits.open()
        app.hands.gate.open()
        await before.value
        _ = await listens
        await app.assembly.finishHeldUtterance()
        try await eventually("both were done") { await app.hands.actions.count == 2 }
        #expect(try Self.pieces(sentBy: app).count { $0 == Self.said } == 80, "from its first word to its last")
        try await app.rests()
        await app.end()
    }

    /// Nobody spoke to a bar that only opened: the request goes on, and nothing listens.
    @Test func aBarOpenedOverARequestLeavesItAlone() async throws {
        let app = try await App(hears: "abra a calculadora"), missed = OSAllocatedUnfairLock(initialState: 0), asked = OSAllocatedUnfairLock(initialState: 0)
        app.assembly.followTheHands()
        app.assembly.whenWordsAreMissed { missed.withLock { $0 += 1 } }
        app.hands.gate.shut()
        defer { app.hands.gate.open() }
        let before = Task { await app.assembly.submitText("abra a calculadora") }
        try await eventually("it is being done") { app.hands.gate.isReached }
        let listens = await app.assembly.listenForTheBar(inTurn: { _ in asked.withLock { $0 += 1 }; return false })
        #expect(!listens)
        #expect(asked.withLock { $0 } == 1)
        #expect(missed.withLock { $0 } == 0)
        try await app.isClosed()
        #expect(!app.assembly.voiceSession.isOpening)
        #expect(await app.assembly.currentSession()?.state == .acting)
        app.hands.gate.open()
        await before.value
        #expect(await app.hands.actions.count == 1)
        await app.end()
    }

    /// Said so long ago that the screen is another: it is shown, and done only with a yes.
    @Test("what waited too long is asked about", arguments: [true, false]) func whatWaitedTooLong(isWanted: Bool) async throws {
        let app = try await App(hears: "abra a calculadora", ago: 60, allows: isWanted)
        try await app.press(before: .session) {
            try await eventually("the microphone opens by itself") { app.microphone.isOpen }
            app.say()
            app.keys(.released, at: 2_000)
        }
        try await eventually("it asks") { !app.overlay.recordedConfirmationRequests().isEmpty }
        try await app.rests()
        #expect(app.overlay.recordedConfirmationRequests().map { $0.onScreen.contains("abra a calculadora") } == [true])
        #expect(await app.hands.actions.count == (isWanted ? 1 : 0))
        await app.end()
    }

    /// A request is in the way of the press: the microphone of the bar waits for its end, and what is said meanwhile is kept.
    @Test func theKeysOfTheBarWaitInLineForTheRequest() async throws {
        let app = try await App(hears: "abra a calculadora")
        app.hands.gate.shut()
        defer { app.hands.gate.open() }
        let before = Task { await app.assembly.submitText("abra a calculadora") }
        try await eventually("it is being done") { app.hands.gate.isReached }
        app.assembly.followTheHands()
        let pressed = Task { await app.assembly.listenForTheBar(held: true, inTurn: { end in
            await end()
            return true
        }) }
        try await eventually("it is in line") { app.assembly.voiceSession.isOpening }
        #expect(await app.assembly.currentSession()?.state == .acting, "the request goes on")
        app.hands.gate.open()
        await before.value
        let listens = await pressed.value
        #expect(listens)
        app.keys(.released, at: 2_000)
        try await app.rests()
        await app.end()
    }
}
