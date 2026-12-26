#if os(Linux)
import Foundation
import Testing
import VersaillesTestSupport

@Suite("Settings of the tests")
struct TestDefaultsTests {
    /// With `UserDefaults(suiteName:)` about one in a hundred of these never sees what is written to it.
    @Test func whatIsWrittenIsThereWithManyAtOnce() async {
        let lost = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<16 {
                group.addTask {
                    (0..<50).count { _ in
                        let defaults = TestDefaults.open("TestDefaultsTests.\(UUID().uuidString)")!
                        defaults.set("kept", forKey: "a")
                        defaults.set(true, forKey: "b")
                        let isThere = defaults.string(forKey: "a") == "kept" && defaults.bool(forKey: "b")
                        defaults.removeObject(forKey: "a")
                        return !isThere || defaults.object(forKey: "a") != nil || Set(defaults.dictionaryRepresentation().keys) != ["b"]
                    }
                }
            }
            return await group.reduce(0, +)
        }
        #expect(lost == 0)
    }
}
#endif
