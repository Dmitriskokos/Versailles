import Foundation
import Testing
@testable import VersaillesCore

/// A point of the media said as two numbers or with an hour, and the words that go on with what is stopped, said alone.
@Suite("Resume alone and spoken times")
struct ResumeAndSpokenTimeTests {
    let engine = FastPathEngine()

    private func transcript(_ text: String, locale: String = "pt-BR") -> Transcript {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        return Transcript(id: UUID(), text: text, isFinal: true, locale: locale, startedAt: now, updatedAt: now, providerID: "parakeet-local")
    }

    private func intent(_ text: String) -> ScreenIntent? {
        engine.evaluate(transcript: transcript(text), sessionOpen: true, snapshot: nil, lastActionLine: nil).intent
    }

    @Test(arguments: [("volta para dois e quinze", 135), ("volta pra 2 e 15", 135), ("vai para dois e quinze", 135), ("vai para 1 hora e 5", 3_900),
                      ("vai para uma hora e cinco", 3_900), ("go back to two fifteen", 135)])
    func aPointOfTheMedia(text: String, second: Int) {
        #expect(intent(text) == .seekTo(seconds: second))
    }

    @Test func anHourAndSomeMinutesIsALength() {
        #expect(intent("avança 1 hora e 5") == .skip(seconds: 3_900))
    }

    @Test(arguments: ["avança duas músicas", "volta um episódio", "pula o anúncio", "volta para 2 e 15 minutos atrás"])
    func isNoTimeOfTheMedia(text: String) {
        switch intent(text) {
        case .seekTo?, .skip?: Issue.record("\(text) moved the media")
        default: break
        }
    }

    @Test(arguments: ["continua", "continue", "toca", "continua por favor"])
    func goesOnAlone(text: String) {
        #expect(engine.saysResumeAlone(transcript(text)))
    }

    @Test func resumeIsAskedForInEnglishOnly() {
        #expect(engine.saysResumeAlone(transcript("resume", locale: "en-US")))
        #expect(!engine.saysResumeAlone(transcript("resume", locale: "pt-BR")))
    }

    @Test(arguments: ["continua o texto", "toca Queen", "continue reading", "continua rolando"])
    func withSomethingElseItIsAnotherRequest(text: String) {
        #expect(!engine.saysResumeAlone(transcript(text)))
    }
}
