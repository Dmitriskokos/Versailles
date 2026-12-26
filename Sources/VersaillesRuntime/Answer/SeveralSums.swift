import Foundation
import VersaillesCore

/// "abre a calculadora e faz várias contas o mais rápido que puder", "faz um monte de contas" with the calculator there: which sums they are
/// is for this app to draw, with no model. They are typed there one after the other, each once the display shows the result of the one before.
/// "Contas" are bills and accounts too: only the request said whole, with no other word in it, is one of these.
struct SeveralSums: Equatable {
    /// The name the person used, as in `CalculatorRequest`; nil when they named no calculator.
    let appName: String?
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
    private static let calculator = "(?:app |aplicativo )?(calculadora|calculator)(?: app)?"
    private static let asked = verb + " (?:umas |uns )?" + several + " " + sums + pace
    private static let opening = "^(?:abre|abra|abrir|open)(?: a| o| the)? " + calculator
        + "[,.]?(?: e| and)?(?: depois| entao| then)? " + asked + "$"
    private static let placing = "^" + asked + " (?:na|no|in the|on the) " + calculator + pace + "$"
    /// What is left of a request whose beginning already ran: "e faz várias contas", "and, do several sums".
    private static let alone = "^((?:(?:e|and),? )?(?:(?:depois|entao|agora|then|now),? )?)" + asked + "$"

    static func read(_ request: String) -> SeveralSums? {
        let text = CalculatorRequest.plain(request)
        let name: String?, said: String
        if let found = CalculatorRequest.groups(opening, in: text) {
            (name, said) = (found[0], found[1])
        } else if let found = CalculatorRequest.groups(placing, in: text) {
            (said, name) = (found[0], found[1])
        } else if let found = CalculatorRequest.groups(alone, in: text) {
            (name, said) = (nil, found[1])
        } else {
            return nil
        }
        guard let count = count(said), (2...most).contains(count) else { return nil }
        return SeveralSums(appName: name?.capitalized, count: count)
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

    /// The steps before the first sum: the calculator is opened and emptied as for one sum, or only emptied when it is in front. Nil when
    /// none was named and none is there: the one this same speech opened last, or, with nothing opened, the one in front.
    func actions(front: AppRef?, opened: AppRef?) -> [Action]? {
        func opening(_ name: String) -> [Action] { CalculatorRequest(appName: name, keys: "", results: nil).actions.dropLast() }
        if let appName { return opening(appName) }
        guard let there = opened ?? front, TurnRouterEngine.isCalculator(there) else { return nil }
        let steps = opening(there.name)
        return there.bundleID == front?.bundleID ? Array(steps.dropFirst()) : steps
    }

    // MARK: The sums

    struct Sum: Equatable {
        let keys: String
        let results: Set<String>
    }

    /// `count` sums of two whole numbers, each with a whole result above zero that no other of them has and that `isShown` does not find on
    /// the display. The four signs take turns, in an order drawn first. Fewer only with a display that shows nearly every result.
    static func draw(_ count: Int, using random: inout some RandomNumberGenerator, isShown: (Set<String>) -> Bool = { _ in false }) -> [Sum] {
        let signs = ["+", "-", "*", "/"].shuffled(using: &random)
        var sums: [Sum] = [], taken: Set<Int> = []
        for _ in 0..<count * 20 where sums.count < count {
            let sign = signs[sums.count % signs.count]
            var first = Int.random(in: 12...99, using: &random)
            let second: Int, result: Int
            switch sign {
            case "+":
                second = Int.random(in: 12...99, using: &random)
                result = first + second
            case "-":
                second = Int.random(in: 2..<first, using: &random)
                result = first - second
            case "*":
                second = Int.random(in: 2...9, using: &random)
                result = first * second
            default:
                // Made from its result, so that it comes out whole.
                second = Int.random(in: 2...9, using: &random)
                result = first
                first *= second
            }
            guard !taken.contains(result), let results = SeenDone.written(Decimal(result)), !isShown(results) else { continue }
            taken.insert(result)
            sums.append(Sum(keys: "\(first)\(sign)\(second)=", results: results))
        }
        return sums
    }
}
