import Foundation

/// Named system commands, like WindowsCommand. Only a whole local request may execute one.
package enum SystemSetting: Sendable, Equatable {
    case volume(Int)

    var key: String {
        switch self {
        case let .volume(value): "volume-\(value)"
        }
    }

    init?(key: String) {
        guard key.hasPrefix("volume-"), let value = Int(key.dropFirst(7)), (0...100).contains(value),
              key == "volume-\(value)" else { return nil }
        self = .volume(value)
    }

    static func request(_ words: [String], original: String) -> Self? {
        guard words.contains("volume") || words.contains("som") || words.contains("sound") else { return nil }
        // Normalization removes signs, quotation marks and question marks.
        guard !original.contains(where: "−-?‘’'".contains) else { return nil }
        var rest = words[...]
        if rest.suffix(2) == ["por", "favor"] { rest = rest.dropLast(2) }
        if rest.last == "please" { rest = rest.dropLast() }
        if ["coloca", "coloque", "poe", "ponha", "deixa", "ajusta", "ajuste", "muda", "set", "change"].contains(rest.first) {
            rest = rest.dropFirst()
        }
        if ["o", "the"].contains(rest.first) { rest = rest.dropFirst() }
        guard ["volume", "som", "sound"].contains(rest.first), let value = percentage(rest.dropFirst()) else { return nil }
        return .volume(value)
    }

    private static func percentage(_ words: ArraySlice<String>) -> Int? {
        guard ["em", "no", "na", "para", "pra", "to", "at"].contains(words.first) else { return nil }
        let amount = words.dropFirst()
        guard let first = amount.first else { return nil }
        if amount.count == 1 {
            if ["metade", "half"].contains(first) { return 50 }
            if ["maximo", "maximum", "max"].contains(first) { return 100 }
        }
        let unit = amount.dropFirst()
        guard unit.isEmpty || unit == ["por", "cento"] || unit == ["percent"],
              let value = Int(first), (0...100).contains(value) else { return nil }
        return value
    }
}
