import Foundation
import VersaillesCore

/// "abre a calculadora e faz várias contas o mais rápido que puder", "open the calculator and do a bunch of calculations": which sums
/// they are is for the model to say, and all of them are asked for at once, with no screen, while the calculator opens. They are typed
/// there one after the other, each once the display shows the result of the one before. Nothing the model writes that is not a sum is used.
struct SeveralSums: Equatable {
    /// The name the person used, as in `CalculatorRequest`.
    let appName: String
    let count: Int

    /// On the steps that open the calculator and empty it.
    static let rationale = "several sums on the calculator"
    static let unseenNote = "The sums asked for were being typed on the calculator one after the other, and its display does not show the result of the last one typed. Look at what it shows now, and only then finish what was asked."
    static func stopped() -> String {
        appText("Outro app veio para a frente, então parei as contas.", "Another app came to the front, so I stopped the calculations.")
    }
    /// How long the display may take to show a result, and how often it is looked at.
    static let displayWait = Duration.seconds(1), pollInterval = Duration.milliseconds(30)

    /// With no number said.
    static let usual = 8
    /// More than these stay with the model: they would keep the keyboard busy for long.
    static let most = 12

    private static let verb = "(?:faz|faca|fazer|calcula|calcule|calcular|do|make|calculate)"
    private static let several = #"(varias|algumas|umas|muitas|diversas|um monte de|um bocado de|uma porcao de|several|some|many|a few|a bunch of|a lot of|lots of|[a-z]+|\d{1,2})"#
    private static let sums = "(?:(?:contas|calculos)(?: (?:diferentes|aleatorias|aleatorios|quaisquer))?|(?:different |random |quick )?(?:calculations|sums))"
    /// How fast. It asks for nothing else.
    private static let pace = "(?:,? (?:(?:bem |muito )?(?:rapido|rapidamente|depressa)|o mais (?:rapido|rapidamente|depressa) (?:possivel|que (?:puder|der|conseguir|voce puder|voce conseguir))"
        + "|(?:really |very )?(?:fast|quickly|rapidly)|as (?:fast|quickly|quick|rapidly) as (?:possible|you can|you possibly can)))?"
    private static let calculator = "(calculadora|calculator)"
    private static let opening = "^(?:abre|abra|abrir|open)(?: a| o| the)? " + calculator
        + "[,.]?(?: e| and)?(?: depois| entao| then)? " + verb + " (?:umas |uns )?" + several + " " + sums + pace + "$"
    private static let placing = "^" + verb + " (?:umas |uns )?" + several + " " + sums + pace + " (?:na|no|in the|on the) " + calculator + pace + "$"

    static func read(_ request: String) -> SeveralSums? {
        let text = CalculatorRequest.plain(request)
        let name: String, said: String
        if let found = CalculatorRequest.groups(opening, in: text) {
            (name, said) = (found[0], found[1])
        } else if let found = CalculatorRequest.groups(placing, in: text) {
            (said, name) = (found[0], found[1])
        } else {
            return nil
        }
        guard let count = count(said), (2...most).contains(count) else { return nil }
        return SeveralSums(appName: name.capitalized, count: count)
    }

    private static let vague: Set<String> = [
        "varias", "algumas", "umas", "muitas", "diversas", "um monte de", "um bocado de", "uma porcao de",
        "several", "some", "many", "a few", "a bunch of", "a lot of", "lots of",
    ]

    /// Nil for a word that is no number ("as contas", "minhas contas"): those are sums somebody has already.
    private static func count(_ said: String) -> Int? {
        if vague.contains(said) { return usual }
        guard let amount = SpokenAmount.read(said, number: { Decimal(string: $0) }), amount.unit == nil else { return nil }
        return NSDecimalNumber(decimal: amount.value).intValue
    }

    /// The calculator is opened and emptied as for one sum.
    var actions: [Action] { CalculatorRequest(appName: appName, keys: "", results: nil).actions.dropLast() }

    // MARK: What the model is asked, and what of its answer is used

    /// Nothing of the person or of the screen goes in it.
    func instruction(locale: String) -> String {
        locale.lowercased().hasPrefix("pt")
            ? "\(count) contas diferentes para fazer numa calculadora, uma por linha, só com números inteiros e um destes sinais: + - * /. "
                + "Cada conta tem dois números, um resultado inteiro e maior que zero, e nenhum resultado se repete. Só a conta, sem o resultado. Exemplo: 47*12"
            : "\(count) different sums to do on a calculator, one per line, with whole numbers only and one of these signs: + - * /. "
                + "Each has two numbers, a result that is whole and more than zero, and no result comes twice. Only the sum, without its result. Example: 47*12"
    }

    struct Sum: Equatable {
        let keys: String
        let results: Set<String>
    }

    /// A line that is a sum and nothing else, with a result the display shows whole. The longest line of one has a dozen signs or so.
    static func sum(_ line: String) -> Sum? {
        var line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasSuffix("=") { line = String(line.dropLast()) }
        guard line.count <= 24, line.contains(where: { "+-−*×/÷".contains($0) }), line.allSatisfy({ "0123456789 +-−*×/÷".contains($0) }),
              let answer = SpokenArithmetic.answer("calcula " + line, locale: "pt-BR"), answer.value.unit == nil,
              let keys = answer.keys, let results = SeenDone.written(answer.value.value) else { return nil }
        return Sum(keys: keys, results: results)
    }

    /// The sums of an answer of the model, as its lines come. They end with the answer, or where it fails: what came is good.
    final class Asked: Sendable {
        let sums: AsyncStream<Sum>
        private let continuation: AsyncStream<Sum>.Continuation

        init(_ text: AsyncThrowingStream<String, Error>) {
            let (sums, continuation) = AsyncStream.makeStream(of: Sum.self)
            (self.sums, self.continuation) = (sums, continuation)
            let task = Task {
                var line = ""
                func end() {
                    if let sum = sum(line) { continuation.yield(sum) }
                    line = ""
                }
                do {
                    for try await piece in text {
                        for character in piece {
                            if character.isNewline { end() } else { line.append(character) }
                        }
                    }
                    end()
                } catch {}
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }

        /// Nobody waits for more: the call ends with it.
        func giveUp() { continuation.finish() }
        deinit { continuation.finish() }
    }
}
