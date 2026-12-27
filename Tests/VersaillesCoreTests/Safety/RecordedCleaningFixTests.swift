import Foundation
import Testing
@testable import VersaillesCore

/// The cleaning of what is written down: the same shapes in both languages and in an address, and the rest of the line stays.
@Suite("The cleaning of what is written down")
struct RecordedCleaningFixTests {
    private static func written(_ address: String) throws -> String {
        let url = try #require(URL(string: address))
        return try #require(ActionJournal.sanitizedActionLine(for: .openURL(url)))
    }

    @Test(arguments: [
        "minha senha é abc123", "a senha do wifi é 12345678", "my password is hunter2", "the wifi password is swordfish42",
        "a senha é abc", "a senha do banco é 42ab", "digite a senha agora: hunter2 agora", "senha do wifi: 12345678",
    ])
    func aPasswordSaidInWordsIsNotWritten(text: String) {
        let clean = PrivacyRedactor.recorded(text)
        #expect(!clean.contains("abc123") && !clean.contains("12345678") && !clean.contains("hunter2")
                && !clean.contains("swordfish42") && !clean.contains("42ab") && clean != text, "\(text) -> \(clean)")
    }

    @Test(arguments: ["gerenciador de senhas", "senha do wifi", "esqueci a senha", "password manager"])
    func theWordAloneStaysWrittenOrOnScreen(text: String) {
        #expect(PrivacyRedactor.recorded(text) == text)
        #expect(PrivacyRedactor().redactText(text).text == text)
    }

    @Test(arguments: [
        "pin 4821", "PIN: 4821", "código de verificação 4821", "codigo de verificacao: 4821",
        "verification code 4821", "security code is 4821", "OTP 4821", "otp: 4821", "2fa code 4821",
        "código 4821", "code 4821", "pin é 4821", "pin is 4821", "seu pin: 4821",
    ])
    func aShortCodeIsNotWritten(text: String) {
        let clean = PrivacyRedactor.recorded(text)
        #expect(!clean.contains("4821"), "\(text) -> \(clean)")
    }

    @Test(arguments: ["https://example.com/?pin=4821&next=home", "https://example.com/?code=4821", "https://example.com/?codigo=4821"])
    func aShortCodeInAnAddressIsNotWritten(address: String) throws {
        #expect(try !Self.written(address).contains("4821"))
    }

    @Test(arguments: ["abre a página 4821", "página 4821", "código postal 01310", "cep 01310", "código do produto 4821"])
    func aNumberWithoutItsWordStays(text: String) {
        #expect(PrivacyRedactor.recorded(text) == text)
    }

    @Test(arguments: ["529.982.247.25", "111.444.777.35"])
    func aDocumentWrittenWithDotsIsCovered(number: String) {
        #expect(PrivacyRedactor.recorded("busca \(number) aqui") == "busca <redacted:government-id> aqui")
        #expect(PrivacyRedactor().redactText("busca \(number) aqui").text == "busca <redacted:government-id> aqui")
    }

    @Test func aPixCopyPasteIsNotWritten() {
        let pix = "00020126580014br.gov.bcb.pix0136a1b2c3d4e5f6-7890-ab12-cdef-1234567890ab5204000053039865802BR5913FULANO DE TAL6009SAO PAULO62290525TXID12345678906304A1B2"
        #expect(!PrivacyRedactor.recorded(pix).contains("br.gov.bcb.pix"))
        #expect(!PrivacyRedactor.recorded(pix).contains("FULANO"))
        #expect(PrivacyRedactor().redactText(pix).text == pix)
    }
}
