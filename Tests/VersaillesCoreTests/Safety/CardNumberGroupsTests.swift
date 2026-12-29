import Foundation
import Testing
@testable import VersaillesCore

/// The single pass over the digit runs finds what these patterns find, and nothing else.
@Suite("Numbers written in groups")
struct CardNumberGroupsTests {
    private static let blanks = #"[\s\u00A0\u2007\u2009\u202F]{1,3}"#
    private static let mark = #"([\s\u00A0]?[.+/_\-\u2010-\u2015\u2212][\s\u00A0]?)"#
    private static func card(_ groups: String) throws -> NSRegularExpression {
        try NSRegularExpression(pattern: #"(?<![\p{L}\d_])(?<![\p{L}_][.-])(?=[3-6]|2[2-7])"# + groups + #"(?![\p{L}\d_])(?![.-][\p{L}_]))"#)
    }
    private static func cardPatterns() throws -> [NSRegularExpression] {
        var patterns = [try card(#"(?<!\d[.,])(?=(\d{13,19})"#)]
        for separator in ["()" + blanks, mark] {
            let again = separator == mark ? #"\2"# : blanks
            patterns.append(try card(#"(?=(\d{4}\#(separator)\d{4}\#(again)\d{4}\#(again)\d{4})"#))
            patterns.append(try card(#"(?=(\d{4}\#(separator)\d{4}\#(again)\d{4}\#(again)\d{4}\#(again)\d{3})"#))
            patterns.append(try card(#"(?=(\d{4}\#(separator)\d{6}\#(again)\d{4,5})"#))
        }
        return patterns
    }

    /// The same texts in every run.
    private struct Drawn: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let separators = [
        " ", " ", " ", "-", "-", ".", "/", "_", "+", "  ", "   ", "    ", " - ", "- ", " -", " . ", "  - ", "--", "\n", "\t", "\r\n", " \n",
        "\u{0B}", "\u{0C}", "\u{85}", "\u{A0}", "\u{2007}", "\u{2009}", "\u{202F}", "\u{3000}", "\u{1680}", "\u{2028}", "\u{2029}", "\u{180E}", "\u{200B}",
        "\u{2010}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2015}", "\u{2212}", "\u{A0}-\u{A0}", ",", ":", "\u{301}", " \u{301}",
    ]
    private static let around = [
        "a", "Z", "é", "BR", "_", ".", "-", ",", "@", "=", "#", "e\u{301}", "\u{301}", "漢", "ª", "½", "²", "😀", "𝐀", "x.", "a-", "_.", "7.", "7,",
        " ", " ", " ", "\n",
    ]

    private static func digits(_ count: Int, with generator: inout Drawn) -> String {
        var text = count > 1 && Bool.random(using: &generator) ? ["3", "4", "5", "6", "22", "27", "41"].randomElement(using: &generator)! : ""
        while text.count < count { text.append(Character(UnicodeScalar(UInt8.random(in: 48...57, using: &generator)))) }
        return String(text.prefix(count))
    }

    /// The last digit that makes the whole a number with the right one.
    private static func withItsLastDigit(_ digits: String) -> String {
        let head = String(digits.dropLast())
        return head + String((0...9).first { SecretPatternMatcher.passesLuhn(head + String($0)) } ?? 0)
    }

    /// Now and then digits of another writing, which are digits too.
    private static func rewritten(_ group: String, with generator: inout Drawn) -> String {
        guard UInt8.random(in: 0...19, using: &generator) == 0 else { return group }
        let zero: UInt32 = [0xFF10, 0x0660, 0x1D7CE].randomElement(using: &generator)!
        let kept = Int.random(in: 0..<group.count, using: &generator)
        return String(String.UnicodeScalarView(group.unicodeScalars.enumerated().map { offset, scalar in
            offset < kept ? scalar : UnicodeScalar(zero + scalar.value - 48)!
        }))
    }

    private static func drawnText(with generator: inout Drawn) -> String {
        var text = Bool.random(using: &generator) ? around.randomElement(using: &generator)! : ""
        for _ in 0..<Int.random(in: 1...4, using: &generator) {
            var shape: [Int]
            switch Int.random(in: 0...9, using: &generator) {
            case 0, 1: shape = [4, 4, 4, 4]
            case 2: shape = [4, 4, 4, 4, 3]
            case 3: shape = [4, 6, [4, 5].randomElement(using: &generator)!]
            case 4: shape = [(12...20).randomElement(using: &generator)!]
            case 5: shape = Array(repeating: 4, count: Int.random(in: 9...13, using: &generator))
            default:
                shape = (0..<Int.random(in: 1...6, using: &generator)).map { _ in [1, 2, 3, 4, 4, 4, 5, 6, 16].randomElement(using: &generator)! }
            }
            var number = digits(shape.reduce(0, +), with: &generator)
            if Int.random(in: 0...3, using: &generator) > 0 { number = withItsLastDigit(number) }
            // A long code is one only with a single blank or mark: most are drawn with one.
            let single = shape.count > 8 && Bool.random(using: &generator)
            let separator = (single ? [" ", ".", "-", "/", "\u{A0}"] : separators).randomElement(using: &generator)!
            var rest = Substring(number)
            for (offset, size) in shape.enumerated() {
                if offset > 0 { text += Int.random(in: 0...11, using: &generator) == 0 ? separators.randomElement(using: &generator)! : separator }
                text += rewritten(String(rest.prefix(size)), with: &generator)
                rest = rest.dropFirst(size)
            }
            text += Bool.random(using: &generator) ? separators.randomElement(using: &generator)! : around.randomElement(using: &generator)!
        }
        return text
    }

    private static func places(_ ranges: [NSRange]) -> [[Int]] {
        Set(ranges.map { [$0.location, $0.length] }).sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }
    }

    @Test(.timeLimit(.minutes(5))) func onePassFindsWhatThePatternsFind() throws {
        let patterns = try Self.cardPatterns()
        let longCode = try NSRegularExpression(pattern: #"(?<!\d)\d{4}([\p{Zs}.+/_\-\u2010-\u2015\u2212])\d{4}(?:\1\d{4}){9,}(?!\d)"#)
        var generator = Drawn(state: 1004)
        var found = 0, foundCodes = 0, different: [String] = []
        for _ in 0..<6_000 {
            let text = Self.drawnText(with: &generator)
            let whole = NSRange(text.startIndex..<text.endIndex, in: text)
            for acrossLines in [false, true] {
                let cards = patterns.flatMap { $0.matches(in: text, range: whole) }.map { $0.range(at: 1) }.filter { card in
                    let written = SecretPatternMatcher.written(card, in: Array(text.utf16))
                    guard SecretPatternMatcher.isLikelyPaymentCardNumber(written) else { return false }
                    return acrossLines || !written.unicodeScalars.contains { [9, 10, 11, 12, 13, 0x85, 0x2028, 0x2029].contains($0.value) }
                }
                let codes = longCode.matches(in: text, range: whole).map(\.range)
                let pass = SecretPatternMatcher.groupedNumbers(in: text, acrossLines: acrossLines)
                if Self.places(cards) != Self.places(pass.cards) || Self.places(codes) != Self.places(pass.codes) {
                    different.append("\(text.unicodeScalars.map { $0.escaped(asASCII: true) }.joined()) \(acrossLines) \(Self.places(cards)) \(Self.places(pass.cards)) \(Self.places(codes)) \(Self.places(pass.codes))")
                }
                found += cards.count
                foundCodes += codes.count
            }
        }
        #expect(different.isEmpty, "\(different.count): \(different.prefix(10).joined(separator: "\n"))")
        // Texts with nothing to find would agree on anything.
        #expect(found > 3_000 && foundCodes > 600, "\(found) \(foundCodes)")
    }

    private static let mark16 = "<redacted:credit-card>"

    /// Its first sixteen digits have the right last one, as one in ten such pieces of any key do.
    @Test func theKeyOfAnInvoiceIsNeverCoveredByHalf() {
        let key = "4111 1111 1111 1111 2222 3333 4444 5555 6666 7777 8888"
        #expect(PrivacyRedactor().redactText("chave \(key) fim").text == "chave \(Self.mark16) fim")
        #expect(PrivacyRedactor.recorded("chave \(key) fim") == "chave \(Self.mark16) fim")
    }

    /// Cards one under the other are one long run of groups of four: what is written down keeps none of them.
    @Test func cardsOneUnderTheOtherAreNotWritten() {
        let cards = "4111/1111/1111/1111\n5555/5555/5555/4444\n2223/0031/2200/3222"
        let written = PrivacyRedactor.recorded(cards)
        #expect(!written.contains { $0.isNumber }, "\(written)")
        // On a screen each is a card on its own line.
        #expect(PrivacyRedactor().redactText(cards).text == Array(repeating: Self.mark16, count: 3).joined(separator: "\n"))
    }

    /// Text that makes a pattern start over at every place, each time reading to the end.
    @Test(.timeLimit(.minutes(1)), arguments: ["000201", "?pin=", "4111 "])
    func aLongTextIsReadOnce(piece: String) {
        let marker = "sk-ant-api03-abcdefghijklmnopqrstuvwx"
        let text = marker + "\n" + String(repeating: piece, count: 100_000)
        let recorded = PrivacyRedactor.recorded(text)
        let screen = PrivacyRedactor().redactText(text).text
        #expect(!recorded.contains(marker), "recorded: \(recorded.prefix(80))")
        #expect(!screen.contains(marker), "screen: \(screen.prefix(80))")
    }
}
