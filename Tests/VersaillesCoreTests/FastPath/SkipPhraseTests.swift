import Foundation
import Testing
@testable import VersaillesCore

/// So many seconds forward or back, as it is asked in Portuguese and in English, with the video named or not.
@Suite("Skipping a time, as it is said")
struct SkipPhraseTests {
    private func intent(_ text: String, locale: String) -> ScreenIntent? {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let said = Transcript(id: UUID(), text: text, isFinal: true, locale: locale, startedAt: now, updatedAt: now, providerID: "parakeet-local")
        return FastPathEngine().evaluate(transcript: said, sessionOpen: true, snapshot: nil, lastActionLine: nil).intent
    }

    @Test(arguments: ["avança 10 segundos", "avança 10 segundos no vídeo", "avance 10 segundos do vídeo", "avança o vídeo 10 segundos",
                      "pula 10 segundos", "pula 10 segundos nesse vídeo", "adianta 10 segundos", "adianta o vídeo 10 segundos",
                      "avança 10 segundos para frente", "vai 10 segundos pra frente"])
    func forwardInPortuguese(text: String) {
        #expect(intent(text, locale: "pt-BR") == .skip(seconds: 10))
    }

    @Test(arguments: ["volta 10 segundos", "volta 10 segundos no vídeo", "volta o vídeo 10 segundos", "rebobina 10 segundos",
                      "volta 10 segundos atrás no vídeo"])
    func backInPortuguese(text: String) {
        #expect(intent(text, locale: "pt-BR") == .skip(seconds: -10))
    }

    @Test(arguments: ["skip ahead 10 seconds", "skip ahead 10 seconds in the video", "skip forward 10 seconds", "skip 10 seconds in the video",
                      "go forward 10 seconds", "go forward 10 seconds in the video", "fast forward 10 seconds in this video",
                      "skip ahead 10 seconds on the video", "skip the video ahead 10 seconds", "jump ahead 10 seconds in the movie"])
    func forwardInEnglish(text: String) {
        #expect(intent(text, locale: "en-US") == .skip(seconds: 10))
    }

    @Test(arguments: ["rewind 10 seconds", "rewind 10 seconds in the video", "rewind the video 10 seconds", "go back 10 seconds on the video",
                      "skip back 10 seconds in the video"])
    func backInEnglish(text: String) {
        #expect(intent(text, locale: "en-US") == .skip(seconds: -10))
    }

    /// "In 10 seconds" tells when, and what follows the time may be of something else.
    @Test(arguments: ["go back in 10 seconds", "volta em 10 segundos", "skip ahead 10 seconds in the recipe", "avança 10 segundos no formulário",
                      "go forward 10 seconds in the video call", "skip in 10 seconds"])
    func isNoSkipOfTheMedia(text: String) {
        if case .skip = intent(text, locale: text.hasPrefix("volta") || text.hasPrefix("avan") ? "pt-BR" : "en-US") {
            Issue.record("\(text) was taken for a skip")
        }
    }
}
