import Foundation
import Testing
import VersaillesCore
@testable import VersaillesLinux

@Suite("What the windows drew around a picture")
struct ShellDrawnTests {
    private static let page = Rect(x: 0, y: 80, width: 1000, height: 700)
    private static let field: [Double] = [100, 200, 300, 40], below: [Double] = [100, 500, 300, 40]

    /// In milliseconds: the picture was taken at 5000 and it is now 5020.
    private func drawn(_ changes: [(Double, Double, [Double])], since: Double = 0, coming: Double? = nil) -> ShellDrawn {
        ShellDrawn(now: 5_020_000, pictured: 5_000_000, since: since * 1000, drawn: changes.map { .init(first: $0 * 1000, last: $1 * 1000, parts: [$2]) },
                   coming: coming.map { $0 * 1000 })
    }

    private func wait(_ drawn: ShellDrawn) -> Duration { drawn.wait(for: [Self.page], latest: .milliseconds(500)) }
    private func untold(_ drawn: ShellDrawn) -> [Rect] { drawn.untold(in: [Self.page], latest: .milliseconds(500), read: 5_500_000) }

    @Test("A page that did not change for a while costs nothing")
    func still() {
        #expect(wait(drawn([])) == .zero && untold(drawn([])).isEmpty)
        #expect(wait(drawn([(4000, 4010, Self.field)])) == .zero)
        #expect(wait(drawn([(4990, 4990, [100, 200, 1, 20])])) == .zero, "the cursor of a field")
        #expect(wait(drawn([(4990, 4990, [100, 0, 300, 40])])) == .zero, "somewhere else on the screen")
        #expect(wait(drawn([(5010, 5010, Self.field)])) == .zero, "after the picture")
    }

    @Test("What was drawn just before is waited for, counted from when it was drawn")
    func waits() {
        #expect(wait(drawn([(4900, 4900, Self.field)])) == .milliseconds(380))
        #expect(wait(drawn([(4900, 4900, Self.field), (4950, 5010, Self.below)])) == .milliseconds(480), "up to the picture, which is what it has")
        #expect(wait(drawn([], coming: 4995)) == .milliseconds(480), "changed and not drawn yet: it is in the picture")
        #expect(wait(drawn([], since: 4800)) == .milliseconds(280), "nothing is known of before")
    }

    @Test("Only what changed both before and after may have been in the picture with nobody to tell of it")
    func covers() {
        let field = Rect(x: 100, y: 200, width: 300, height: 40)
        #expect(untold(drawn([(4900, 4900, Self.field)])).isEmpty, "still there: the second reading tells of it")
        #expect(untold(drawn([(5100, 5100, Self.field)])).isEmpty, "there for long: the first one did")
        #expect(untold(drawn([(4900, 4900, Self.field), (5100, 5100, Self.field)])) == [field])
        #expect(untold(drawn([(4900, 4900, Self.field), (5100, 5100, Self.below)])).isEmpty)
        #expect(untold(drawn([(4900, 4900, [0, 0, 1000, 780]), (5100, 5100, Self.field)])) == [field])
        #expect(untold(drawn([(4990, 5010, Self.field)])) == [field], "drawn at once, a change of before and one of after")
        #expect(untold(drawn([(4900, 4900, Self.field), (5510, 5510, Self.field)], coming: 5520)).isEmpty, "it was there for the second reading")
        #expect(untold(drawn([(4000, 4000, Self.field), (5100, 5100, Self.field)])).isEmpty, "told long before the picture")
    }

    @Test("Where nobody knows what was drawn, it may have been anything")
    func unknown() {
        let field = Rect(x: 100, y: 200, width: 300, height: 40)
        #expect(untold(drawn([(5100, 5100, Self.field)], since: 4800)) == [field])
        #expect(untold(drawn([(4900, 4900, Self.field)], coming: 5480)) == [field])
        #expect(untold(drawn([], since: 4800)).isEmpty, "nothing changed since")
        #expect(untold(drawn([], since: 5010)) == [Self.page], "nobody looked when the picture was taken")
    }

    @Test("What changed a while before the picture is all that may not have been told of")
    func changed() {
        let field = Rect(x: 100, y: 200, width: 300, height: 40)
        func changed(_ drawn: ShellDrawn) -> [Rect] { drawn.changed(in: [Self.page], latest: .milliseconds(500)) }
        #expect(changed(drawn([(4900, 4900, Self.field), (4000, 4000, Self.below), (5010, 5010, Self.below)])) == [field])
        #expect(changed(drawn([(4990, 5010, Self.field)], coming: 5015)) == [field])
        #expect(changed(drawn([], since: 4800)) == [Self.page] && changed(drawn([], coming: 4990)) == [Self.page])
    }

    @Test("Of a frame that did not change nothing is asked, unless nobody knows")
    func hasChanged() {
        func hasChanged(_ drawn: ShellDrawn) -> Bool { drawn.hasChanged(in: Rect(x: 50, y: 150, width: 400, height: 200), latest: .milliseconds(500)) }
        #expect(hasChanged(drawn([(4900, 4900, Self.field)])) && hasChanged(drawn([(5010, 5010, Self.field)])))
        #expect(!hasChanged(drawn([(4900, 4900, Self.below)])) && !hasChanged(drawn([(4000, 4000, Self.field)])))
        #expect(hasChanged(drawn([], since: 4800)) && hasChanged(drawn([], coming: 4990)))
    }

    /// They give a rectangle back by value, or want it written where they are told, and GJS can do neither: the shell ends, and the session with it.
    @Test("The extension never asks a region for a rectangle")
    func neverARectangle() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources/linux")
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "js" }
        #expect(files.contains { $0.lastPathComponent == "windows.js" })
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in ["get_rectangle", "get_extents", "get_box"] { #expect(!text.contains(".\(name)("), "\(file.lastPathComponent): ask what it overlaps") }
        }
    }
}
