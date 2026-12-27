import CoreAudio
import Foundation
import Testing
import VersaillesRuntime
@testable import VersaillesMac

@Suite("Apple's speech model: on this Mac, reserved, missing")
struct AppleSpeechInventoryTests {
    /// The system as measured: a language nobody reserved reads as missing, though its model is there.
    private final class System: @unchecked Sendable {
        let log = Locked<[String]>([]), reserved: Locked<[String]>
        let installed: [String], limit: Int, isBroken: Bool
        init(installed: [String], reserved: [String] = [], limit: Int = 5, isBroken: Bool = false) {
            self.installed = installed
            self.reserved = Locked(reserved)
            self.limit = limit
            self.isBroken = isBroken
        }
        var inventory: AppleSpeechInventory {
            AppleSpeechInventory(
                isSupported: { $0 != "xx_XX" },
                status: { [self] in installed.contains($0) && reserved.value.contains($0) ? .installed : .needsDownload },
                installed: { [self] in installed }, reserved: { [self] in reserved.value },
                reserve: { [self] identifier in
                    log.update { $0.append("reserve \(identifier)") }
                    guard !isBroken, reserved.value.count < limit else { throw CocoaError(.featureUnsupported) }
                    reserved.update { $0.append(identifier) }
                },
                release: { [self] identifier in
                    log.update { $0.append("release \(identifier)") }
                    reserved.update { $0.removeAll { $0 == identifier } }
                })
        }
    }

    @Test func aModelOnThisMacIsReservedAndReady() async {
        let system = System(installed: ["pt_BR", "en_US"])
        #expect(await system.inventory.reported(ofBCP47: "pt-BR") == .ready)
        #expect(system.log.value.isEmpty, "a report only reads")
        #expect(await system.inventory.state(ofBCP47: "pt-BR") == .installed)
        #expect(system.log.value == ["reserve pt_BR"])
        #expect(await system.inventory.reported(ofBCP47: "pt-BR") == .reserved)
        #expect(await system.inventory.state(ofBCP47: "pt-BR") == .installed)
        #expect(system.log.value.count == 1, "once is enough")
    }

    @Test func aMissingModelIsNotReserved() async {
        let system = System(installed: ["en_US"])
        #expect(await system.inventory.state(ofBCP47: "pt-BR") == .needsDownload)
        #expect(await system.inventory.state(ofBCP47: "xx-XX") == .unsupported)
        #expect(await system.inventory.reported(ofBCP47: "pt-BR") == .missing)
        #expect(system.log.value.isEmpty)
    }

    @Test func withNoRoomTheOthersGoAndWithoutAReservationItStillListens() async {
        let full = System(installed: ["pt_BR"], reserved: ["en_US", "fr_FR"], limit: 2)
        #expect(await full.inventory.state(ofBCP47: "pt-BR") == .installed)
        #expect(full.reserved.value == ["pt_BR"])
        let broken = System(installed: ["pt_BR"], isBroken: true)
        #expect(await broken.inventory.state(ofBCP47: "pt-BR") == .installed)
        #expect(broken.log.value == ["reserve pt_BR", "reserve pt_BR"], "tried twice, not forever")
    }
}

/// A question the system never answers is given up at the deadline: it
/// reads as "the system did not say" (`.unknown`), and while it is still
/// out no second question starts. Without the deadline this test never
/// finishes (the suite time limit ends it).
struct StuckInventoryTests {
    @Test func aQuestionThatNeverAnswersReadsAsUnknownOnce() async throws {
        let clock = HandClock()
        let gate = AppleSpeechInventoryGate(timeout: .seconds(2), clock: clock)
        let calls = MacLockedState(0)
        let release = MacLockedState<[CheckedContinuation<Void, Never>]>([])
        let inventory = AppleSpeechInventory(
            gate: gate,
            isSupported: { _ in
                // The system that never answers: held until the test lets go.
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    release.withValue { $0.append(done) }
                }
                calls.withValue { $0 += 1 }
                return true
            },
            status: { _ in .installed },
            installed: { ["pt_BR"] },
            reserved: { [] },
            reserve: { _ in },
            release: { _ in })

        let first = Task { await inventory.state(ofBCP47: "pt-BR") }
        try await waitUntil("the question was asked") { !release.read { $0.isEmpty } }
        clock.move(by: .seconds(3))
        #expect(await first.value == .unknown, "past the deadline the system did not say")

        // The next question does not start a second call while the first is out.
        let second = Task { await inventory.reported(ofBCP47: "pt-BR") }
        #expect(await second.value == .unsupported)
        #expect(release.read { $0.count } == 1, "no new call while the stuck one is out")

        // When the system finally answers, the next question tries again.
        let stuck = release.read({ $0 })
        release.withValue { $0 = [] }
        for done in stuck { done.resume() }
        try await waitUntil("the stuck question came back") { calls.read { $0 } == 1 }
        let third = Task { await inventory.state(ofBCP47: "pt-BR") }
        try await waitUntil("a fresh question started") { !release.read { $0.isEmpty } }
        let fresh = release.read({ $0 })
        release.withValue { $0 = [] }
        for done in fresh { done.resume() }
        #expect(await third.value == .installed, "the next question asks again")
    }
}
