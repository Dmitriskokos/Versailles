import Foundation
import Testing
@testable import VersaillesCore

/// A value named beside its word goes whole, the first one after the word, however long the text is. All data is invented.
@Suite("Numbers and words beside the name of a value")
struct NumbersAndWordsBesideNamesTests {
    private static func screen(_ text: String) -> String { PrivacyRedactor().redactText(text).text }

    @Test(arguments: [
        "senha: 4111 1111 1111 1111", "Senha = 4111 1111 1111 1111", "senha: 3782 822463 10005", "cartao e senha: 4111 1111 1111 1111",
        "Cartão / senha: 4111 1111 1111 1111", "?senha=4111 1111 1111 1111", "password: 4111 1111 1111 1111", "secret: 4111 1111 1111 1111",
        "token: 4111 1111 1111 1111", "key: 4111 1111 1111 1111", "cookie: 4111 1111 1111 1111", "senha: nº4111 1111 1111 1111",
        "senha: 529 982 247 25", "password=529 982 247 25",
    ])
    func aCardOrDocumentAfterANameGoesWhole(text: String) {
        #expect(!PrivacyRedactor.recorded(text).contains { $0.isNumber && $0 != "º" }, "\(PrivacyRedactor.recorded(text))")
        #expect(!Self.screen(text).contains { $0.isNumber && $0 != "º" }, "\(Self.screen(text))")
    }

    /// Digits inside a longer key belong to it: none of it is left.
    @Test(arguments: ["chave: xoxb-4111111111111111-abcdefghij", "token: ghp_4111111111111111abcdefghij", "senha: ab-4111111111111111-abcdefghij"])
    func aKeyWithTheDigitsOfACardGoesWhole(text: String) {
        #expect(!PrivacyRedactor.recorded(text).contains("abcdefghij"))
        #expect(!Self.screen(text).contains("abcdefghij"))
    }

    @Test(arguments: [
        "2021 2022 2023 2024 2025 2026\n2027 2028 4111 1111 1111 1111 2029",
        "2021 2022 2023 2024 2025 2026 2027\n2028 4111 1111 1111 1111",
        "1001 1002 1003 1004 1005 1006 1007\t2028 4111 1111 1111 1111",
        "2021 2022 2023 2024 2025 2026  2027 2028 4111 1111 1111 1111",
        "2021 2022 2023 2024 2025 2026 2027-2028 4111 1111 1111 1111",
    ])
    func aCardNearAColumnOfNumbersIsCovered(text: String) {
        #expect(!Self.screen(text).contains("1111"), "\(Self.screen(text))")
        #expect(!PrivacyRedactor.recorded(text).contains("1111"))
    }

    @Test(arguments: [
        ("a senha é girassol e o usuário é joao", ["girassol"]), ("a senha é girassol e o pin é 4821", ["girassol", "4821"]),
        ("my password is correcthorse and the pin is 4821", ["correcthorse", "4821"]), ("a senha do banco é girassol: não conte", ["girassol"]),
        ("a senha é . senha é girassol e a senha é lua7", ["girassol", "lua7"]),
        ("a senha do wi-fi é casa2024x e o nome é rede", ["casa2024x"]), ("a senha da conta 2 é girassol", ["girassol"]),
        ("a senha e\u{301} girassol", ["girassol"]), ("a senha vai ser girassol", ["girassol"]), ("a senha ficou girassol", ["girassol"]),
        ("troca a senha para casa2024", ["casa2024"]), ("a senha é abc#123&xyz", ["123", "xyz"]), ("a senha é managerX9", ["managerX9"]),
    ])
    func theFirstPasswordSaidIsTheOneCovered(text: String, gone: [String]) {
        let written = PrivacyRedactor.recorded(text)
        #expect(gone.allSatisfy { !written.contains($0) }, "\(written)")
    }

    @Test func soIsOneSearchedForInAnAddress() throws {
        let url = try #require(URL(string: "https://example.com/?q=a+senha+%C3%A9+girassol+e+o+usuario+%C3%A9+joao"))
        let line = try #require(ActionJournal.sanitizedActionLine(for: .openURL(url)))
        #expect(!line.contains("girassol"), "\(line)")
    }

    @Test(arguments: [
        "código\n482913", "código:\n482913", "código  482913", "código - 482913", "código: 482-913", "código 482 913", "co\u{301}digo 482913",
        "seu código Nubank é 482913", "pin do cartão é 482913", "482913 é seu código de verificação", "482913 is your verification code",
        #"{"pin": "482913"}"#, #"{"code": 482913}"#, "https://example.com/?verification_code=482913",
    ])
    func aCodeBesideItsWordInOtherShapesIsNotWritten(text: String) {
        let written = PrivacyRedactor.recorded(text)
        #expect(!written.contains("913"), "\(written)")
    }

    @Test(arguments: [
        ("https://example.com/?pass=girassol7", "girassol7"), ("-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBg", "MIIEvQIBADANBg"),
        ("cpf 529\u{2009}982\u{2009}247\u{2009}25", "982"), ("cpf 529\u{202F}982\u{202F}247-25", "982"),
        (#"{"body":"{\"senha\":\"girassol\"}"}"#, "girassol"),
    ])
    func otherShapesAreNotWritten(text: String, secret: String) {
        let written = PrivacyRedactor.recorded(text)
        #expect(!written.contains(secret), "\(written)")
    }

    @Test(arguments: [
        "Zip code 90210", "Error code 1009", "VS Code 2026", "A senha é obrigatória", "Sua senha é muito fraca", "Your password is incorrect",
        "A senha é pessoal e intransferível",
    ])
    func anOrdinarySentenceStays(text: String) {
        #expect(PrivacyRedactor.recorded(text) == text)
        #expect(Self.screen(text) == text)
    }

    /// A pattern that starts over at every blank gives up on a long run of them, and what comes after is left as it was.
    @Test(.timeLimit(.minutes(1)), arguments: [("senha é", " "), ("password is", " "), ("senha é", "\n")])
    func aLongRunOfBlanksDoesNotHideWhatFollows(head: String, blank: String) {
        let text = head + String(repeating: blank, count: 100_000) + "girassol fim"
        #expect(!PrivacyRedactor.recorded(text).contains("girassol"))
    }

    /// Text that makes a pattern read to the end from every place it may start at.
    @Test(.timeLimit(.minutes(1)), arguments: [
        (" ", "senha"), ("'", "senha"), ("\"", "key"), ("", "senha:"), ("", "a."), ("", "a://"), ("000201", "br.gov.bcb.pi"),
        ("", "-----BEGIN PRIVATE KEY-----"), ("otp", " "), ("senha", " :"), ("card", ":"), ("", "cpf "),
    ])
    func aLongWordIsReadOnce(head: String, piece: String) {
        let marker = "sk-ant-api03-abcdefghijklmnopqrstuvwx"
        let text = marker + "\n" + head + String(repeating: piece, count: 400_000 / piece.count)
        let recorded = PrivacyRedactor.recorded(text)
        let screen = Self.screen(text)
        #expect(!recorded.contains(marker), "recorded: \(recorded.prefix(80))")
        #expect(!screen.contains(marker), "screen: \(screen.prefix(80))")
    }

    /// With its name beside, a number goes whatever its digits, on a screen and in what is written down.
    @Test(arguments: [
        ("CNH: 12045678901", "678901"), ("NIS 120.45678.90-1", "45678"), ("PIS/PASEP: 12045678901", "678901"), ("meu cpf é 111 222 333 44", "333"),
        ("CPF do titular\n111.222.333-44", "333"), ("cartão 4111 1111 1111 1112", "1112"), ("card number: 4111,1111,1111,1112", "1112"),
        ("a senha é girassol", "girassol"), ("Senha de atendimento: 0042", "0042"), ("o pin é 4821", "4821"),
        ("código de segurança 123", "123"), ("cvv: 123", "123"), ("senha é é casa2024", "casa2024"), ("cartão 4111:1111:1111:1112", "1112"),
        ("cartão\n    4111\n    1111\n    1111\n    1112", "1112"), ("https://example.com/?cpf=529%20982%20247%2025", "982"),
        ("cartão: 4111 1111 1111 1111\u{301}", "1111"), ("529.743.069-00\u{301}", "743"), ("52998224725\u{301}", "224"),
        ("senha- 3231824466914a-+9177 9728 7228 9325", "9728"),
    ])
    func whatIsNamedGoesOnAScreenToo(text: String, gone: String) {
        #expect(!PrivacyRedactor().redactText(text).text.contains(gone), "\(PrivacyRedactor().redactText(text).text)")
        #expect(!PrivacyRedactor.recorded(text).contains(gone), "\(PrivacyRedactor.recorded(text))")
    }

    /// Alone, eleven digits are covered only with the check digits of a CPF or of a CNH.
    @Test(arguments: ["52998224725", "98765432109", "52736481900"])
    func aBareDocumentNumberIsCovered(number: String) {
        #expect(!PrivacyRedactor().redactText("fica \(number) aqui").text.contains(number))
        #expect(!PrivacyRedactor.recorded("fica \(number) aqui").contains(number))
    }

    /// What says something of a password is none, and its full stop stays where it was.
    @Test(arguments: ["Trocar a senha é fácil.", "Senha: campo obrigatório.", "Um gerenciador de senhas é útil.", "A senha é compartilhada pela equipe."])
    func whatIsSaidOfAPasswordStays(text: String) {
        #expect(PrivacyRedactor().redactText(text).text == text)
    }

    @Test func theFullStopStays() {
        #expect(PrivacyRedactor().redactText("A senha é abacate. O usuário é Marina.").text == "A senha é <redacted:api-key>. O usuário é Marina.")
    }

    @Test(arguments: ["12045678901", "11987654321", "10000000001", "PIS/COFINS 1.234.567,89"])
    func anotherBareNumberStays(text: String) {
        #expect(PrivacyRedactor().redactText(text).text == text)
        #expect(PrivacyRedactor.recorded(text) == text)
    }

    /// In an address a number is written "4111+1111": the one beside a name goes whole from the line of the journal.
    @Test(arguments: [
        "senha%3A+4111+1111+1111+1111", "senha+4111+1111+1111+1111", "a+senha+%C3%A9+4111+1111+1111+1111", "pin%3A+4111+1111+1111+1111",
        "senha%3A+3782+822463+10005", "senha%253A%2B4111%2B1111%2B1111%2B1111", "senha%3A%204111%201111%201111%201111",
        "pin%3A%204111%201111%201111%201111", "password%3A+4111+1111+1111+1111",
    ])
    func aCardAfterANameInAnAddressGoesWhole(query: String) throws {
        let url = try #require(URL(string: "https://example.com/?q=" + query))
        let line = try #require(ActionJournal.sanitizedActionLine(for: .openURL(url)))
        for group in ["1111", "822463", "10005"] { #expect(!line.contains(group), "\(line)") }
    }

    /// Beside "cartão" only a number written as a card is one: a date, a time, an amount, a telephone or a protocol is none.
    @Test(arguments: [
        "Cartão de débito 1.234,56 12/12/2026", "Cartão\n12/12/2026 14:35", "Fatura do cartão 10/01/2027 - 10/02/2027",
        "Pague no cartão 10/01/2027 12:30", "Limite do cartão 15.000,00 12.345,67", "Cartão\n1.234,56\n2.345,67\n3.456,78",
        "Card balance 1,234.56 5,678.90 9,012.34", "Cartão - protocolo 2026.1227.1950.0001", "Cartão, ramal 3456-7890, 0800 123 4567",
        "Card support +55 11 91234-5678", "card order 702-1234567-1234567", "Cartão 100 200 300 400",
        "Compras no cartão 27/12 26/12 25/12 24/12", "Cartão 2026.1227.1950.0001", "Card +5511912345678",
        "CPF emitido em 10/01/2027 12:30", "CPF ou telefone: +55 11 91234-5678", "CPF emitido em 10/01/2027 - 10/02/2027",
        "PIS ou telefone: +55 (11) 91234-5678", "CPF na nota: 10/01/2027 10:00 - 12/01/2027 18:00", "PIS 10/01/2027 08:30:15 - 17:00",
        "PIS ou telefones: +55 11 3456-7890 +55 11 3456-7891",
    ])
    func whatIsNoCardStaysBesideTheWord(text: String) {
        #expect(PrivacyRedactor().redactText(text).text == text)
        #expect(PrivacyRedactor.recorded(text) == text)
    }

    /// A date or a telephone between the name and its number is passed over, and the number still goes.
    @Test(arguments: [
        "PIS 12/2026 12045678900", "NIS 10/01/2027 12045678900", "PIS (admissão 03/02/20) 12045678900", "PIS 10/01 12045678900",
        "PIS cadastrado em 10/01/2015: 120.45678.90-0", "PIS +55 11 91234-5678 12045678900", "NIS: +12045678900", "PIS:+12045678900",
        "https://example.com/?q=PIS:+12045678900", "CPF 10/01/1990 123 456 789 00", "PIS +55 11 3456-7890 120.45678.90-0",
        "NIS +1 555 0100 120.45678.90-0", "PIS 10:30 120.45678.90-0",
    ])
    func aNumberAfterADateOrATelephoneStillGoes(text: String) {
        for written in [PrivacyRedactor().redactText(text).text, PrivacyRedactor.recorded(text)] {
            #expect(!written.contains("678900") && !written.contains("45678.90") && !written.contains("789 00"), "\(written)")
        }
    }

    @Test(arguments: [
        "cartão 4111 1111 1111 1112", "cartão 4111 - 1111 - 1111 - 1112", "cartão 4111 1111 1111\n1112", "cartão 3782 822463 10006",
        "cartão 4111111111111112", "cartão final 15 4111 1111 1111 1112", "Cartão: 5500-0000-0000-0005 12/29", "card 4111 1111 1111 1111 123",
    ])
    func whatIsWrittenAsACardStillGoes(text: String) {
        for written in [PrivacyRedactor().redactText(text).text, PrivacyRedactor.recorded(text)] {
            #expect(!written.contains("1112") && !written.contains("10006") && !written.contains("0005") && !written.contains("1111"), "\(written)")
        }
    }
}
