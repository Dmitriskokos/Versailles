import Testing
@testable import VersaillesWindows

struct BasaltHandsFreeTests {
    @Test func requiresAnAddressAtTheStart() {
        #expect(BasaltUtterance.command("Джарвис, открой калькулятор.") == "открой калькулятор")
        #expect(BasaltUtterance.command("Jarvis! Пауза.") == "Пауза")
        #expect(BasaltUtterance.command("Там Джарвис, открой сайт") == nil)
        #expect(BasaltUtterance.command("Джарвисов, открой сайт") == nil)
        #expect(BasaltUtterance.command("Джарвис.") == nil)
        #expect(BasaltUtterance.command("открой калькулятор") == nil)
    }

    @Test func keepsSpokenOrigin() {
        let transcript = BasaltUtterance.transcript("Открой калькулятор")
        #expect(transcript.origin == .wakePhrase)
        #expect(transcript.origin.speaker(soundPlaying: true) == .loudspeaker)
    }

    @Test func routesOnlySimpleLaunchRequests() {
        #expect(BasaltUtterance.routed("Открой блокнот") == "open Notepad")
        #expect(BasaltUtterance.routed("запусти калькулятор") == "open Calculator")
        #expect(BasaltUtterance.routed("не открой блокнот") == "не открой блокнот")
        #expect(BasaltUtterance.routed("открой блокнот и напиши") == "открой блокнот и напиши")
    }

    @Test func adaptsToConstantNoise() {
        var gate = BasaltUtterance()
        let fan = [Float](repeating: 0.006, count: 640)
        for _ in 0..<100 { _ = gate.feed(fan) }
        #expect(!gate.speaking)
        for _ in 0..<100 { #expect(gate.feed(fan) == nil) }
    }

    @Test func segmentsAndBoundsAudio() {
        let quiet = [Float](repeating: 0, count: 640)
        let speech = [Float](repeating: 0.075, count: 640)
        var gate = BasaltUtterance()
        for _ in 0..<200 { #expect(gate.feed(quiet) == nil) }
        for _ in 0..<12 { #expect(gate.feed(speech) == nil) }
        #expect(gate.speaking)
        for _ in 0..<12 { #expect(gate.feed(quiet) == nil) }
        #expect(gate.feed(quiet)?.count == 4800 + 25 * 640)
        #expect(!gate.speaking)
        for i in 0..<510 { #expect(gate.feed(i % 4 == 0 ? quiet : speech) == nil) }
        for _ in 0..<12 { #expect(gate.feed(quiet) == nil) }
        #expect(gate.feed(quiet) == [])
    }
}
