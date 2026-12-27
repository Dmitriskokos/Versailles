import Foundation

/// Local, deterministic matchers for credential and payment-card shapes.
///
/// These matchers are intentionally conservative helper rules. They never prove that a string is safe;
/// they only recognize shapes that must not become agent payloads or provider evidence.
///
/// All patterns are compiled once into immutable `NSRegularExpression` values shared
/// by every caller. `NSRegularExpression` instances are immutable after creation and
/// safe to use concurrently from multiple threads, so the static lets satisfy strict
/// Swift 6 concurrency without any mutable global state. The few call sites that build
/// a pattern dynamically still go through a small bounded cache (see `PatternCache`)
/// instead of recompiling on every call; behavior for an invalid pattern (no match)
/// is unchanged.
public enum SecretPatternMatcher {
    // MARK: - Precompiled patterns (compiled once, reused everywhere)

    static let paymentCardRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?<!\d)(?:\d[ .-]?){11,18}\d(?!\d)"#
    )
    static let privateKeyRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?is)-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----"#
    )
    static let credentialedURLRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b([a-z][a-z0-9+.\-]*)://[^\s:/@]+:[^\s@]+@[^\s]+"#
    )
    static let jwtRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\b"#
    )
    static let bearerTokenRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b(?:Bearer|Token)\s+[A-Za-z0-9._~+/=\-]{8,}"#
    )
    static let basicAuthRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\bBasic\s+[A-Za-z0-9._~+/=\-]{8,}"#
    )
    static let sessionCookieRegex: NSRegularExpression? = try? NSRegularExpression(
        // In an address the value ends where the next one starts.
        pattern: #"(?i)(?<=[?&])(?:session[_-]?token|sessionid|sid|cookie)=[^\s&#]+|\b(?:session[_-]?token|sessionid|sid|cookie)\b\s*[:=]\s*[^\s,;]+"#
    )
    static let apiKeyRegex: NSRegularExpression? = try? NSRegularExpression(
        // "Para trocar a senha: abra os Ajustes" is a sentence: on a screen, what comes after the colon has a number in it to be one.
        pattern: #"(?i)(qg-sk-[A-Za-z0-9_\-]+|sk-ant-[A-Za-z0-9_\-]{8,}|sk-or-[A-Za-z0-9_\-]{8,}|sk-proj-[A-Za-z0-9_\-]{8,}|sk-live-[A-Za-z0-9_\-]{8,}|sk_live_[A-Za-z0-9]{8,}|rk_live_[A-Za-z0-9]{8,}|sk-[A-Za-z0-9_\-]{8,}|github_pat_[A-Za-z0-9_]{8,}|gh[opusra]_[A-Za-z0-9_]{8,}|glpat-[A-Za-z0-9_\-]{8,}|hf_[A-Za-z0-9]{8,}|npm_[A-Za-z0-9]{8,}|pypi-[A-Za-z0-9_\-]{8,}|AIza[0-9A-Za-z_\-]{8,}|(?:AKIA|ASIA)[0-9A-Z]{8,}|xox[baprs]-[A-Za-z0-9\-]{8,}|gsk_[A-Za-z0-9_\-]{8,}|xai-[A-Za-z0-9_\-]{8,})|(?i)(?<=[?&])(?:api[_-]?key|access[_-]?token|auth[_-]?token|secret|password|passwd|senha)=[^\s&#]+|(?i)\b(?:api[_-]?key|access[_-]?token|auth[_-]?token|secret|password|passwd)\b\s*[:=]\s*[^\s,;]+|(?i)\bsenha\b\s*(?:=\s*|:\s*(?=[^\s,;]*\d))[^\s,;]+"#
    )
    /// "Password hunter2", as somebody says it or searches for it: a word with a number in it right after. "Senha do wifi" and "password manager" are none.
    static let saidPasswordRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b((?:password|passwd|senha)(?:[\s+]|%20)+)(?=[^\s+&#"]*\d)[^\s+&#"]{4,}"#
    )
    /// Said in words, only as anything written down reads it: "a senha do wifi é 12345678", "my password is hunter2".
    /// Up to five words and a copula or a mark between the name of the secret and its value; the value need not carry a digit.
    static let saidPasswordWordsRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b((?:password|passwd|senha)(?:(?:[\s+]|%20)+\p{L}+){0,5}(?:[\s+]|%20)*(?:é|is|:=|:|=|%3A|%3D)(?:[\s+]|%20|[:=])*)(?![\s+&#"]*(?:manager|gerenciador))[^\s+&#"]{3,}"#
    )
    /// A short code with its word beside it, only as anything written down reads it: "pin 4821", "?pin=4821".
    /// "Página 4821" and "código postal 01310" carry no word for a code, and stay.
    static let writtenCodeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b(pin|c(?:ó|o)digo(?:\s+(?:de\s+)?(?:verifica(?:ç|c)(?:ã|a)o|seguran(?:ç|c)a|acesso|confirma(?:ç|c)(?:ã|a)o))?|verification\s+code|security\s+code|code|otp|2fa)\b(?!(?:[ \t]+(?:postal|cep)\b|[ \t]+do[ \t]+produto\b))((?:[ \t]+(?:(?:is|é)[ \t]*)?|[:=][ \t]*))(\d{4,8})\b"#
    )
    static let writtenCodeParamRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)(?<=[?&])(pin|code|c(?:ó|o)digo|otp|2fa)=([^\s&#?]*?)(\d{4,8})(?![0-9])"#
    )
    /// A Pix copy-and-paste, only as anything written down reads it: it opens with its fixed beginning and carries its address.
    static let pixKeyRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)000201(?:(?!000201)[^\n])*?br\.gov\.bcb\.pix[^\n]*"#
    )
    static let otpRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b(?:otp|2fa|verification code|security code|código(?: de verificação)?|codigo(?: de verificacao)?)\s*(?:is|é|:)?\s*\d{6,8}\b"#
    )
    static let governmentIDRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?<!\d)(?:\d{3}[.+ \u00A0]?\d{3}[.+ \u00A0]?\d{3}[-+. \u00A0]?\d{2}|\d{3}-\d{2}-\d{4})(?!\d)"#
    )

    /// Written with its marks it is a document whatever its digits. With none, eleven digits are as often a telephone or an order: the last two tell.
    static func governmentIDRanges(in text: String) -> [NSRange] {
        guard let regex = governmentIDRegex else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)).map(\.range).filter { range in
            guard let found = Range(range, in: text).map({ text[$0] }) else { return false }
            return found.contains("-") || PaymentAndIdentityData.isValidCPF(found.filter(\.isNumber))
        }
    }
    static let emailRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}\b"#
    )
    static let phoneNumberRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?<!\d)(?:\+?\d[ .()-]?){8,14}\d(?!\d)"#
    )
    static let postalAddressRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b\d{1,6}\s+[A-Za-z0-9 .'\-]{2,80}\s(?:street|st|avenue|ave|road|rd|rua|avenida|av|estrada|alameda)\b[^\n,;]{0,80}"#
    )
    static let personNameRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\b[A-ZÁÀÂÃÉÈÊÍÏÓÔÕÖÚÇ][a-záàâãéèêíïóôõöúç]+(?:\s+[A-ZÁÀÂÃÉÈÊÍÏÓÔÕÖÚÇ][a-záàâãéèêíïóôõöúç]+){1,3}\b"#
    )
    static let monetaryAmountRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)(?:\b(?:R|US)\$|[$€£])\s?\d+(?:[.,]\d{2})?\b|\b\d+(?:[.,]\d{2})\s?(?:reais|usd|dollars|euros)\b"#
    )

    // Variants used only by `containsSecret`. These pattern strings differ from the
    // redactor patterns above, so they are compiled separately, still exactly once.
    private static let containsBearerBasicTokenRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b(Bearer|Basic|Token)\s+[A-Za-z0-9._~+/=\-]{8,}"#
    )
    private static let containsCredentialedURLRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b([a-z][a-z0-9+.\-]*)://[^\s:/@]+:[^\s@]+@"#
    )
    private static let containsKeyValueRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)\b(?:api[_-]?key|access[_-]?token|auth[_-]?token|session[_-]?token|secret|password|passwd|cookie)\b\s*[:=]\s*[^\s,;]+"#
    )
    private static let containsAPIKeyShapesRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)(qg-sk-[A-Za-z0-9_\-]+|sk-ant-[A-Za-z0-9_\-]{8,}|sk-or-[A-Za-z0-9_\-]{8,}|sk-proj-[A-Za-z0-9_\-]{8,}|sk-live-[A-Za-z0-9_\-]{8,}|sk_live_[A-Za-z0-9]{8,}|rk_live_[A-Za-z0-9]{8,}|sk-[A-Za-z0-9_\-]{8,}|github_pat_[A-Za-z0-9_]{8,}|gh[opusra]_[A-Za-z0-9_]{8,}|glpat-[A-Za-z0-9_\-]{8,}|hf_[A-Za-z0-9]{8,}|npm_[A-Za-z0-9]{8,}|pypi-[A-Za-z0-9_\-]{8,}|AIza[0-9A-Za-z_\-]{8,}|(?:AKIA|ASIA)[0-9A-Z]{8,}|xox[baprs]-[A-Za-z0-9\-]{8,}|gsk_[A-Za-z0-9_\-]{8,}|xai-[A-Za-z0-9_\-]{8,})"#
    )

    /// Bounded cache for patterns built dynamically by callers. All access is locked;
    /// the compiled values themselves are immutable and thread-safe. The bound keeps a
    /// stream of distinct dynamic patterns from growing memory without limit: when the
    /// cache fills up it is cleared wholesale (a cleared entry is simply recompiled
    /// on its next use, so results are unchanged).
    private final class PatternCache: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String: NSRegularExpression] = [:]
        private let capacity = 256

        func compiled(_ pattern: String) -> NSRegularExpression? {
            lock.lock()
            defer { lock.unlock() }
            if let cached = storage[pattern] { return cached }
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            if storage.count >= capacity {
                storage.removeAll(keepingCapacity: true)
            }
            storage[pattern] = regex
            return regex
        }
    }

    private static let patternCache = PatternCache()

    // MARK: - Known secrets

    /// Replaces exact occurrences of known secrets without exposing their values in the report.
    public static func redactKnownSecrets(in text: String, secrets: [Secret]) -> RedactedText {
        var redacted = text
        var replacements = 0
        var categories = Set<RedactionCategory>()

        for secret in secrets {
            let value = secret.reveal()
            guard !value.isEmpty else { continue }
            let count = redacted.components(separatedBy: value).count - 1
            guard count > 0 else { continue }
            redacted = redacted.replacingOccurrences(of: value, with: "<redacted:known-secret>")
            replacements += count
            categories.insert(.apiKey)
        }

        return RedactedText(text: redacted, report: RedactionReport(replacements: replacements, categories: categories))
    }

    /// Returns whether text contains a common credential, token, key, cookie or credentialed URL shape.
    public static func containsSecret(_ text: String) -> Bool {
        if containsMatch(regex: privateKeyRegex, in: text) { return true }
        if containsMatch(regex: jwtRegex, in: text) { return true }
        if containsMatch(regex: containsBearerBasicTokenRegex, in: text) { return true }
        if containsMatch(regex: containsCredentialedURLRegex, in: text) { return true }
        if containsMatch(regex: containsKeyValueRegex, in: text) { return true }
        if containsMatch(regex: containsAPIKeyShapesRegex, in: text) { return true }
        return false
    }

    /// Returns whether a digit sequence has the length and Luhn checksum of a payment card.
    public static func isLikelyPaymentCardNumber(_ digits: String) -> Bool {
        let onlyDigits = digits.filter(\.isNumber)
        return (12...19).contains(onlyDigits.count) && passesLuhn(onlyDigits)
    }

    /// Runs the Luhn checksum over a digit sequence.
    public static func passesLuhn(_ digits: String) -> Bool {
        let values = digits.compactMap { $0.wholeNumberValue }
        guard values.count == digits.count, !values.isEmpty else { return false }
        var sum = 0
        for (offset, digit) in values.reversed().enumerated() {
            var value = digit
            if offset % 2 == 1 {
                value *= 2
                if value > 9 { value -= 9 }
            }
            sum += value
        }
        return sum % 10 == 0
    }

    /// Finds payment-card-like digit sequences in free text, including spaces and common separators.
    static func paymentCardMatches(in text: String) -> [NSTextCheckingResult] {
        guard let regex = paymentCardRegex else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).filter { match in
            guard let swiftRange = Range(match.range, in: text) else { return false }
            return isLikelyPaymentCardNumber(String(text[swiftRange]))
        }
    }

    /// `paymentCardMatches`, and the numbers written as a card is that have other numbers beside them ("15 4111 1111 1111 1111"),
    /// from left to right. Beside another number only the usual groups count, and only whole ones: a coordinate, a telephone, a date
    /// or a piece of a longer number is none. `acrossLines`: also one with a line break or a tab in it, which on a screen are the cells of
    /// a table.
    static func paymentCardRanges(in text: String, acrossLines: Bool = false) -> [NSRange] {
        let whole = NSRange(text.startIndex..<text.endIndex, in: text)
        let grouped = groupedNumbers(in: text, acrossLines: acrossLines)
        var cards = paymentCardMatches(in: text).map(\.range)
        // The key of an invoice goes whole or stays whole, never a piece of it. What is written down covers it for any card found in it;
        // a screen only where a part of one line would be covered anyway.
        let reached = Set((acrossLines ? cards + grouped.cards : cards).compactMap { firstIndex(of: grouped.codes, sharingWith: $0) })
        cards += grouped.cards.filter { firstIndex(of: grouped.codes, sharingWith: $0) == nil }
        cards += reached.map { grouped.codes[$0] }.filter { Range($0, in: text) != nil && (acrossLines || !crossesLines($0, in: text)) }
        guard !cards.isEmpty else { return [] }
        // A card is covered before the numbers of documents are looked for: one it reaches into goes with it whole, or its end would stay.
        let merged = merge(cards)
        let cut = (governmentIDRegex?.matches(in: text, range: whole).map(\.range) ?? []).filter { firstIndex(of: merged, sharingWith: $0) != nil }
        return merge(merged + cut)
    }

    /// Two that share digits are one place to cover.
    private static func merge(_ ranges: [NSRange]) -> [NSRange] {
        ranges.sorted { $0.location < $1.location }.reduce(into: []) { ranges, next in
            if let last = ranges.last, next.location < NSMaxRange(last) { ranges[ranges.count - 1] = NSUnionRange(last, next) } else { ranges.append(next) }
        }
    }

    static func containsMatch(pattern: String, in text: String) -> Bool {
        containsMatch(regex: patternCache.compiled(pattern), in: text)
    }

    static func containsMatch(regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    static func replacingMatches(
        pattern: String,
        in text: String,
        template: String
    ) -> (text: String, count: Int) {
        replacingMatches(regex: patternCache.compiled(pattern), in: text, template: template)
    }

    static func replacingMatches(
        regex: NSRegularExpression?,
        in text: String,
        template: String
    ) -> (text: String, count: Int) {
        guard let regex else { return (text, 0) }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let count = regex.numberOfMatches(in: text, range: range)
        guard count > 0 else { return (text, 0) }
        return (regex.stringByReplacingMatches(in: text, range: range, withTemplate: template), count)
    }
}
