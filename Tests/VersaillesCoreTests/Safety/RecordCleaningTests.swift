import Foundation
import Testing
@testable import VersaillesCore

/// What the journal and the reports write: the same in both languages and in an address, and the rest of the line stays.
@Suite("The cleaning of the journal and of the reports")
struct RecordCleaningTests {
    private static func written(_ address: String) throws -> String {
        let url = try #require(URL(string: address))
        return try #require(ActionJournal.sanitizedActionLine(for: .openURL(url)))
    }

    @Test(arguments: [
        "senha: hunter2", "Senha = hunter2", "password: hunter2", "a senha hunter2 não abriu", "password hunter2", "no app called \"senha hunter2\"",
    ])
    func aPasswordIsNotWritten(text: String) { #expect(!PrivacyRedactor.recorded(text).contains("hunter2")) }

    @Test(arguments: [
        "https://example.com/?senha=hunter2", "https://example.com/?password=hunter2&page=2", "https://example.com/?q=password+hunter2",
        "https://example.com/?q=senha%20hunter2", "https://example.com/?q=senha%3A+hunter2", "https://example.com/?u=%253Fsenha%253Dhunter2",
        "https://example.com/?u=pass%2577ord%253Dhunter2", "https://example.com/?u=https%253A%252F%252Fa.com%252F%253Fapi%255Fkey%253Dhunter2",
    ])
    func norInAnAddress(address: String) throws { #expect(try !Self.written(address).contains("hunter2")) }

    @Test(arguments: ["senha do wifi", "esqueci a senha", "password manager", "https://example.com/?q=senha+do+wifi", "trocar a senha em 2026"])
    func theWordAloneStays(text: String) { #expect(PrivacyRedactor.recorded(text) == text) }

    /// The value goes, and not what comes after it.
    @Test(arguments: ["sid", "password", "senha", "secret", "api_key"])
    func theRestOfTheAddressStays(key: String) throws {
        let line = try Self.written("https://example.com/a?x=1&\(key)=42ab&q=notas&page=2")
        #expect(line.hasPrefix("open-url https://example.com/a?x=1&") && line.hasSuffix("&q=notas&page=2") && !line.contains("42ab"), "\(line)")
    }

    /// On a screen, four numbers one under the other are cells of a table, and a sentence may go on after "senha:".
    @Test(arguments: ["4111\n1111\n1111\n1111", "4111\t1111\t1111\t1111", "Para trocar a senha: abra os Ajustes.", "tel:11987654321"])
    func aScreenIsReadAsItIs(text: String) { #expect(PrivacyRedactor().redactText(text).text == text) }

    @Test(arguments: ["4111  1111  1111  1111", "4111 – 1111 – 1111 – 1111", "senha: hunter2", "https://example.com/?senha=abacate&q=notas"])
    func whatIsSecretOnAScreenIsCovered(text: String) {
        let clean = PrivacyRedactor().redactText(text).text
        #expect(["4111", "hunter2", "abacate"].allSatisfy { !clean.contains($0) }, "\(clean)")
    }

    private static let cards = [["4111", "1111", "1111", "1111"], ["5555", "5555", "5555", "4444"], ["3782", "822463", "10005"]]

    @Test(arguments: cards, ["  ", " - ", "\u{A0}", "–", " — ", "/", "_", "\t", "\n", "\r\n", "+", " / "])
    func aCardIsCoveredHoweverItIsWritten(card: [String], separator: String) {
        let clean = PrivacyRedactor.recorded("no app called 15 \(card.joined(separator: separator)), sorry")
        #expect(clean == "no app called 15 <redacted:credit-card>, sorry")
    }

    @Test(arguments: cards, ["+", "%20", "%2B", "%2520", "%252B", "%0A", "%09", "%C2%A0", "%E2%80%93", "/", "_", "-"])
    func andInAnAddress(card: [String], separator: String) throws {
        let line = try Self.written("https://example.com/?q=\(card.joined(separator: separator))")
        #expect(line.contains("<redacted:credit-card>") && !line.contains(card[1]), "\(line)")
    }

    @Test(arguments: ["529.982.247-25", "529 982 247 25", "529+982+247+25", "52998224725", "529 982 247-25", "123.456.789-00", "078-05-1120"])
    func aDocumentIsCovered(number: String) { #expect(PrivacyRedactor.recorded("busca \(number) aqui") == "busca <redacted:government-id> aqui") }

    @Test(arguments: ["tel:11987654321", "Fatura 11987654321.pdf", "https://example.com/order/12345678903", "11 987 654 321", "pedido 10020030040"])
    func elevenDigitsOfSomethingElseStay(text: String) { #expect(PrivacyRedactor.recorded(text) == text) }

    /// "De novo" opens the same page; what is written of it is cleaned.
    @Test func theAddressToGoOnWithIsWholeAndOnlyInMemory() async throws {
        let journal = ActionJournal(), address = "https://example.com/?senha=hunter2&q=notas"
        let step = ActionStep(id: UUID(), action: .openURL(try #require(URL(string: address))), origin: .fastPath)
        await journal.record(step: step, outcome: .success, duration: .zero)
        let entry = try #require(await journal.entries().last)
        #expect(entry.lineToGoOnWith == "open-url \(address)")
        let said = Transcript(id: UUID(), text: "de novo", isFinal: true, locale: "pt-BR", startedAt: .now, updatedAt: .now, providerID: "test")
        let again = FastPathEngine().evaluate(
            transcript: said, sessionOpen: true, snapshot: nil, lastActionLine: entry.lineToGoOnWith)
        #expect(again.actions == [step.action])
        var printed = ""
        dump(entry, to: &printed)
        let stored = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
        for text in [printed, stored, entry.description, entry.redactedLine ?? ""] { #expect(!text.contains("hunter2"), "\(text)") }
    }
}
