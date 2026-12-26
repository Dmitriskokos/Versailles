import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesLinux

@Suite("The arrow that shows where it acts", .timeLimit(.minutes(1)))
struct LinuxPointerGuideTests {
    private func guided(time: String, _ work: (WindowsPointerGuide) async -> Void) async -> [String] {
        let extensionOfGnome = FakeShell { $0 == "Arrow" ? time : "null" }
        let host = LinuxUIHost(languages: ["pt-BR"], shell: GnomeShell(bus: extensionOfGnome.way))
        await work(WindowsPointerGuide(host: host))
        // The last thing asked, and so all before it.
        host.overlayHighlight(x: 1, y: 2, width: 3, height: 4, style: 2)
        await extensionOfGnome.wasAsked("Highlight")
        host.stop()
        return extensionOfGnome.everythingAsked.filter { $0.method == "Arrow" || $0.method == "Highlight" }.map { call in
            let whole = try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))
            return whole.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
    }

    @Test("It is there, and drawn there, before the click; and nothing waits for the ring")
    func click() async throws {
        let clock = ContinuousClock()
        var way = Duration.zero
        let asked = await guided(time: "40") { guide in
            way = await clock.measure { await guide.travel(to: Point(x: 10, y: 20)) }
            await guide.click()
            await guide.finish()
        }
        #expect(way >= .milliseconds(56))
        #expect(asked == [#"{"does":"travel","x":10,"y":20}"#, #"{"does":"click"}"#, #"{"does":"leave"}"#, #"{"height":4,"style":2,"width":3,"x":1,"y":2}"#])
    }

    @Test("The click pulse can finish in the background")
    func pulse() async throws {
        let extensionOfGnome = FakeShell { $0 == "Arrow" ? "40" : "null" }
        let host = LinuxUIHost(languages: ["pt-BR"], shell: GnomeShell(bus: extensionOfGnome.way))
        let guide = WindowsPointerGuide(host: host)
        await guide.travel(to: Point(x: 10, y: 20))
        await guide.click()
        let elapsed = await ContinuousClock().measure { await guide.waitForClickPulse() }
        #expect(elapsed >= .milliseconds(180))
        await guide.finish()
        host.stop()
    }

    @Test("It is seen beside what is written, and no longer once the work was stopped")
    func stopped() async {
        let asked = await guided(time: "0") { guide in
            await guide.beginTyping(near: Point(x: 5, y: 6))
            let work = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                await guide.travel(to: Point(x: 1, y: 1))
                await guide.click()
                await guide.beginTyping(near: nil)
                await guide.finish()
            }
            await work.value
        }
        #expect(asked.dropLast() == [#"{"does":"type","x":5,"y":6}"#, #"{"does":"leave"}"#])
    }
}
