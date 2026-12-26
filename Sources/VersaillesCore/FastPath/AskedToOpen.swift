import Foundation

/// "Abre a nota Compras", "open the Contract document": one thing of a list, by what it is and by its name, and nothing else asked with it.
///
/// Only the words are read here. Whether something in sight is called so is for whoever reads the screen (`ItemOpening`).
public enum AskedToOpen {
    private static let portuguese: Set<String> = ["abre", "abra", "abrir"], english: Set<String> = ["open"]
    /// One of them, whichever: "abre uma nota sobre a viagem" may ask for a new one.
    private static let anyOne: Set<String> = ["um", "uma", "algum", "alguma", "an", "some", "any"]

    /// Nil for a question, for an order that is quoted whole, for what is only pointed at ("essa nota"), and for one told by its place or by when it was made ("a última nota").
    public static func thing(in request: String, config: FastPathConfig = .default) -> AskedDeletion.Thing? {
        guard !request.contains("?") else { return nil }
        let said = Addressing.stripWake(normalized: TextNormalizer.normalize(request), original: request, config: config)
        guard let words = said.originalRemainder?.split(whereSeparator: \.isWhitespace), words.first?.first?.isLetter == true,
              let verb = words.first.map({ TextNormalizer.normalize(String($0)) }),
              portuguese.contains(verb) || english.contains(verb) else { return nil }
        let rest = words.dropFirst().joined(separator: " ")
        let isAnyOne = TextNormalizer.words(TextNormalizer.normalize(rest)).first.map { anyOne.contains($0) || $0 == "a" && english.contains(verb) } == true
        // What tells which one is told the same way, whatever is to be done with it.
        guard !isAnyOne, let thing = AskedDeletion.thing(in: (english.contains(verb) ? "delete " : "apaga ") + rest),
              let kind = thing.kind, [.note, .file, .folder].contains(kind), !thing.name.isEmpty, !thing.points else { return nil }
        return thing
    }
}
