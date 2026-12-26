import Foundation
import Testing
@testable import VersaillesRuntime

@Suite("Input failure text")
struct InputFailureTextTests {
    @Test func everyReasonIsReadInPortugueseAndEnglish() {
        let reasons = [
            InputFailureText.administratorWindow(preferredLanguages: ["pt-BR"]),
            InputFailureText.textDidNotAppear(preferredLanguages: ["pt-BR"]),
        ]
        #expect(reasons[0] == "Esse programa foi aberto como administrador, e o Versailles não alcança ele.")
        #expect(reasons[1] == "O texto foi enviado, mas o campo não mostrou ele.")

        let english = [
            InputFailureText.administratorWindow(preferredLanguages: ["en-US"]),
            InputFailureText.textDidNotAppear(preferredLanguages: ["en-US"]),
        ]
        #expect(english[0] == "That program was opened as administrator, and Versailles cannot reach it.")
        #expect(english[1] == "The text was sent but the field did not show it.")
    }
}
