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
        let text = head + String(repeating: piece, count: 400_000 / piece.count)
        _ = PrivacyRedactor.recorded(text)
        _ = Self.screen(text)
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
}
