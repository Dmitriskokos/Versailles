import Foundation
import Testing
@testable import VersaillesRuntime
@testable import VersaillesWindows

struct BasaltHandsFreeTests {
    @Test func allSettingsSectionsHaveRussianTitles() async throws {
        let bench = try Bench(languages: ["en"])
        defer { bench.end() }
        let pages = await bench.settings.lines
        let titles = pages.compactMap { line -> String? in
            guard case let .page(_, title, _) = line else { return nil }
            return BasaltRussian.translate(title)
        }
        #expect(titles.count == SettingsSection.allCases.count)
        for title in titles { #expect(title.contains { ("А"..."я").contains($0) }) }
    }
    @Test func russianLabelsAndDynamicReplies() {
        #expect(BasaltRussian.translate("Confirmations") == "Подтверждения")
        #expect(BasaltRussian.translate("Close a window or quit an app") == "Закрытие окна и выход из приложения")
        #expect(BasaltRussian.translate("Thinking") == "Думаю")
        #expect(BasaltRussian.translate("I opened Calculator.") == "Открыл Калькулятор.")
        #expect(BasaltRussian.translate("I opened Notepad.") == "Открыл Блокнот.")
        #expect(BasaltRussian.translate("Готово.") == "Готово.")
        #expect(BasaltRussian.translate("example.invalid") == "example.invalid")
    }

    @Test func directRussianDialogue() {
        #expect(BasaltRussian.conversation("Привет!") == "Здравствуйте.")
        #expect(BasaltRussian.conversation("Ты меня слышишь?") == "Слышу вас.")
        #expect(BasaltRussian.conversation("Привет, открой калькулятор") == nil)
    }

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

    @Test func russianShortcutsStayBounded() {
        #expect(BasaltUtterance.routed("Открой, пожалуйста, Google Chrome") == "open Google Chrome")
        #expect(BasaltUtterance.routed("Пожалуйста, сделай громче") == "volume up")
        #expect(BasaltUtterance.routed("прокрути вниз") == "scroll down")
        #expect(BasaltUtterance.command("Джарби, открой блокнот") == "открой блокнот")
        #expect(BasaltUtterance.command("Джарби, отправь сообщение") == nil)
        #expect(BasaltUtterance.command("Джарби, не открой блокнот") == nil)
        #expect(BasaltUtterance.command("Джарви, сделай громче") == "сделай громче")
        #expect(BasaltUtterance.command("Джарви, отправь сообщение") == nil)
        #expect(BasaltUtterance.routed("открой проводнику") == "open File Explorer")
        #expect(BasaltUtterance.padded([0.25]).count == 3201)
    }

    @Test func pausedNameAuthorizesOnlyOneShortCommand() {
        var gate = BasaltUtterance()
        let start = ContinuousClock.now
        #expect(gate.accept("Джарвис.", at: start) == nil)
        #expect(gate.accept("Потише.", at: start.advanced(by: .seconds(1))) == "Потише")
        #expect(gate.accept("Громче.", at: start.advanced(by: .seconds(2))) == nil)
        #expect(gate.accept("Джарвис.", at: start) == nil)
        #expect(gate.accept("Отправь письмо.", at: start.advanced(by: .seconds(1))) == nil)
        #expect(gate.accept("Джарвис.", at: start) == nil)
        #expect(gate.accept("Потише.", at: start.advanced(by: .seconds(4))) == nil)
        #expect(gate.accept("Джавис, отправь письмо.", at: start) == nil)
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
        for _ in 0..<7 { #expect(gate.feed(quiet) == nil) }
        #expect(gate.feed(quiet)?.count == 4800 + 20 * 640)
        #expect(!gate.speaking)
        for i in 0..<510 { #expect(gate.feed(i % 4 == 0 ? quiet : speech) == nil) }
        for _ in 0..<7 { #expect(gate.feed(quiet) == nil) }
        #expect(gate.feed(quiet) == [])
    }
}

// Optional integration check. The PCM fixtures contain synthetic speech only.
extension BasaltHandsFreeTests {
    @Test func voiceModelCatalog() {
        let model = #"{"id":"blue","title":"Blue TTS V3","hint":"","voices":[{"id":"blue:maya","title":"Майя"}]}"#
        let catalog = RussianVoice.catalog("[\(model),\(model)]")
        #expect(catalog.map(\.id) == ["silero", "blue"])
        #expect(catalog.last?.voices.first?.id == "blue:maya")
        #expect(RussianVoice.catalog("bad").map(\.id) == ["silero"])
        #expect(RussianVoice.catalog("[\(model.replacingOccurrences(of: "blue:maya", with: "baya"))]").count == 1)
    }

    @Test func localVoiceSelection() throws {
        let bench = try Bench(languages: ["ru"])
        defer { bench.end() }
        let prefs = bench.defaults
        #expect(RussianVoice.selected(in: prefs) == "baya")
        prefs.set("aidar", forKey: RussianVoice.key)
        #expect(RussianVoice.selected(in: prefs) == "aidar")
        prefs.set("unknown", forKey: RussianVoice.key)
        #expect(RussianVoice.selected(in: prefs) == "baya")
    }

    @Test func syntheticRussianVoices() async throws {
        guard let path = ProcessInfo.processInfo.environment["VERSAILLES_FIXTURES"] else { return }
        let folder = try #require(ProcessInfo.processInfo.environment["VERSAILLES_TINY_FOLDER"])
        let engine = try #require(TinyRussianASR(folder: URL(fileURLWithPath: folder)))
        let empty = try await engine.transcribe([Float](repeating: 0, count: 16_000))
        #expect(empty.text.isEmpty)
        let targets = ["open Notepad", "unmute", "scroll down", "open Calculator", "volume down",
                       "open File Explorer", "new tab", "volume up", "open Notepad", "open Telegram"]
        var hits = 0
        for index in targets.indices {
            let data = try Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("hold\(index).pcm"))
            var gate = BasaltUtterance()
            let audio = data.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
            let base = ContinuousClock.now
            let stream = audio + [Float](repeating: 0, count: 16000)
            for i in stride(from: 0, to: stream.count - 639, by: 640) {
                if let clip = gate.feed(Array(stream[i..<(i+640)])) {
                    let start = ContinuousClock.now
                    let decoded = try await engine.transcribe(BasaltUtterance.padded(clip))
                    let when = base.advanced(by: .milliseconds(i / 16))
                    let request = gate.accept(decoded.text, at: when)
                    if request == nil, gate.calledUntil != nil { continue }
                    let hit = request.map(BasaltUtterance.routed) == targets[index]
                    if hit { hits += 1 }
                    print("Synthetic", index, "address", request != nil, "hit", hit, start.duration(to: .now))
                    break
                }
            }
        }
        print("Synthetic matches", hits, "of", targets.count)
        #expect(hits >= 8)
    }
}
