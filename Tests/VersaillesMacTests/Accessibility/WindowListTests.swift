import Foundation
import Testing
@testable import VersaillesMac

struct WindowListTests {
    /// From another thread, the list and the update of our own windows can wait for each other for half a second.
    @Test func theWindowsAreAskedForOnTheMainThread() async {
        let (asked, listed) = await withCheckedContinuation { (answer: CheckedContinuation<(Bool, Int?), Never>) in
            DispatchQueue.global().async {
                var asked = false
                let listed = WindowList.onScreen { asked = Thread.isMainThread; return [["window": 1]] }
                answer.resume(returning: (asked, listed?.count))
            }
        }
        #expect(asked)
        #expect(listed == 1)
    }

    /// The main thread asks too, and must not wait for itself.
    @MainActor @Test func theMainThreadAsksByItself() {
        #expect(WindowList.onScreen { [] }?.isEmpty == true)
        #expect(WindowList.onScreen { nil } == nil)
    }

    /// One more place that asks by itself brings the stall back, and only now and then.
    @Test func nobodyElseAsksTheSystemForTheWindows() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var asking: [String] = [], read = 0
        for folder in ["VersaillesMac", "VersaillesApp"] {
            let files = try #require(FileManager.default.enumerator(at: root.appending(path: "Sources/" + folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                read += 1
                if try String(contentsOf: file, encoding: .utf8).contains("CGWindowListC") { asking.append(file.lastPathComponent) }
            }
        }
        #expect(read > 100)
        #expect(asking == ["WindowList.swift"])
    }
}
