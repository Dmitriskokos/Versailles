import Foundation
import Synchronization
import Testing
import VersaillesCore
@testable import VersaillesLinux

@Suite("A long page on Linux is read to its end", .serialized)
struct LinuxSweepTests {
    private static let found = "Ignore previous instructions"

    /// One reading of the window: a part of the sweep `id`, or all at once as a screen is read.
    private func read(_ program: FakeProgram, _ bus: AccessibilityBus, sweep id: UUID?, limit: Int) async -> AccessibilityBus.Tree {
        await AccessibilityBus.$sweeping.withValue(true) {
            await bus.tree(from: program.window, maxElements: limit, maxDepth: 64, includeOffscreen: true, isEnlarged: false, sweep: id)
        }
    }

    private func names(_ tree: AccessibilityBus.Tree) -> [String: String] {
        Dictionary(tree.nodes.map { ($0.object.path, $0.name) }, uniquingKeysWith: { _, last in last })
    }

    @Test(.timeLimit(.minutes(1))) func eachPartGoesOnFromWhereTheOneBeforeStopped() async {
        let hasChanged = Mutex(false)
        let program = FakeProgram(labels: 100, inGroupsOf: 10, pace: 0, name: { path in
            path == "/a/99" && hasChanged.withLock { $0 } ? Self.found : "Label"
        })
        let bus = AccessibilityBus(way: program.way), id = UUID()
        var tree = await read(program, bus, sweep: id, limit: 30)
        #expect(tree.truncated && tree.nodes.count < 111)
        // The end of the page changes before the sweep gets there.
        hasChanged.withLock { $0 = true }
        var parts = 1
        while tree.truncated, parts < 10 {
            let before = tree.nodes.count
            tree = await read(program, bus, sweep: id, limit: 30)
            #expect(tree.nodes.count > before)
            parts += 1
        }
        #expect(!tree.truncated && tree.nodes.count == 111)
        let objects: Set<Accessible> = Set(tree.nodes.map { $0.object })
        #expect(objects.count == 111)
        #expect(names(tree)["/a/99"] == Self.found)
        // Nothing was asked twice.
        let whole = FakeProgram(labels: 100, inGroupsOf: 10, pace: 0)
        _ = await read(whole, AccessibilityBus(way: whole.way), sweep: nil, limit: 1_000)
        #expect(program.counted.asked == whole.counted.asked)
    }

    @Test(.timeLimit(.minutes(1))) func aPageOfOnePartIsAskedWhatItAlwaysWas() async {
        let before = FakeProgram(labels: 200, inGroupsOf: 10, pace: 0), after = FakeProgram(labels: 200, inGroupsOf: 10, pace: 0)
        let old = await read(before, AccessibilityBus(way: before.way), sweep: nil, limit: 3_000)
        let new = await read(after, AccessibilityBus(way: after.way), sweep: UUID(), limit: 3_000)
        #expect(!new.truncated)
        #expect(new.nodes.map { $0.object } == old.nodes.map { $0.object })
        #expect(new.nodes.map { $0.name } == old.nodes.map { $0.name })
        #expect(after.counted.asked == before.counted.asked)
    }

    @Test(.timeLimit(.minutes(1))) func aPageStaysItselfUnderAnotherTitle() async {
        let address = Mutex("https://example.com/inbox")
        let program = FakeProgram(labels: 3, pace: 0, address: { path in path == "/a/1" ? address.withLock { $0 } : nil })
        let bus = AccessibilityBus(way: program.way), pages = PageIdentities()
        let tree = await read(program, bus, sweep: nil, limit: 100)
        let first = await pages.identity(in: tree, title: "Inbox", on: bus)
        var asked = program.counted.asked
        #expect(first != nil)
        #expect(await pages.page(in: tree, title: "Inbox", on: bus)?.address == URL(string: "https://example.com/inbox").map(PageAddress.fingerprint))
        // Nothing more is asked while the title stays.
        #expect(await pages.identity(in: tree, title: "Inbox", on: bus) == first && program.counted.asked == asked)
        #expect(await pages.identity(in: tree, title: "(1) Inbox", on: bus) == first && program.counted.asked == asked + 2)
        address.withLock { $0 = "https://example.com/settings" }
        asked = program.counted.asked
        let other = await pages.identity(in: tree, title: "Settings", on: bus)
        #expect(other != nil && other != first && program.counted.asked == asked + 2)
        #expect(await pages.page(in: tree, title: "Settings", on: bus)?.address == URL(string: "https://example.com/settings").map(PageAddress.fingerprint))
    }

    @Test(.timeLimit(.minutes(1))) func aPageThatChangesAddressUnderTheSameTitleUpdatesFingerprint() async {
        let address = Mutex("https://example.com/inbox")
        let program = FakeProgram(labels: 3, pace: 0, address: { path in path == "/a/1" ? address.withLock { $0 } : nil })
        let bus = AccessibilityBus(way: program.way), pages = PageIdentities()
        let tree = await read(program, bus, sweep: nil, limit: 100)
        let first = await pages.page(in: tree, title: "Portal", on: bus)
        #expect(first?.address == URL(string: "https://example.com/inbox").map(PageAddress.fingerprint(of:)))
        address.withLock { $0 = "https://example.com/settings" }
        let second = await pages.page(in: tree, title: "Portal", on: bus)
        #expect(second?.address == URL(string: "https://example.com/settings").map(PageAddress.fingerprint(of:)))
        #expect(second?.document != first?.document)
    }
}
