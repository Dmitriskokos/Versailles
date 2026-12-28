import Foundation
import Testing
@testable import VersaillesCore

/// "Abre o Finder. Escreve bom dia": what the recognizer writes between two orders parts them, as "e" does, and is
/// never read as the rest of an application's name.
@Suite("An order after punctuation")
struct OrderAfterPunctuationTests {
    private struct Apps: FastPathApplicationResolving {
        private static let installed = [("Finder", "com.apple.finder"), ("Notas", "com.apple.Notes"), ("Notes", "com.apple.Notes"),
                                        ("Safari", "com.apple.Safari"), ("Node.js", "dev.test.node"),
                                        ("Dr. Play Studio", "dev.test.play")]
        func resolveApplication(named name: String) -> FastPathApplication? { resolveExactApplication(named: name) }
        func resolveExactApplication(named name: String) -> FastPathApplication? {
            Self.installed.first { TextNormalizer.normalize($0.0) == TextNormalizer.normalize(name) }
                .map { FastPathApplication(displayName: $0.0, bundleID: $0.1) }
        }
    }

    private func evaluate(_ text: String) -> FastPathDecision {
        let now = Date(timeIntervalSince1970: 0)
        return FastPathEngine(appResolver: Apps(), system: .mac).evaluate(
            transcript: Transcript(id: UUID(), text: text, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                   providerID: "test", origin: .shortcut, soundWhileSaid: false),
            sessionOpen: true, snapshot: nil, lastActionLine: nil)
    }

    @Test(arguments: [
        ("Abre o Finder. Escreve bom dia", "Abre o Finder e escreve bom dia"),
        ("Abre o Finder, escreve bom dia", "Abre o Finder e escreve bom dia"),
        ("Abre o Finder. Depois escreve bom dia", "Abre o Finder e depois escreve bom dia"),
        ("Open Finder. Write good morning.", "Open Finder and write good morning."),
        ("Open Finder, type buy bread", "Open Finder and type buy bread"),
        ("Open Finder then type buy bread", "Open Finder and then type buy bread"),
        ("Abre o Safari. Clica em enviar", "Abre o Safari e clica em enviar"),
        ("Fecha o Finder. Abre o Notas", "Fecha o Finder e abre o Notas"),
        ("Close Finder, open Notes", "Close Finder and open Notes"),
    ])
    func isReadAsTheSameRequestJoinedWithAnd(_ punctuated: String, _ joined: String) {
        let (read, wanted) = (evaluate(punctuated), evaluate(joined))
        #expect(read.clarification == nil)
        #expect(read.route == wanted.route)
        #expect(read.actions == wanted.actions)
        #expect(read.remainder.map(TextNormalizer.normalize) == wanted.remainder.map(TextNormalizer.normalize))
    }

    /// An application that is not installed: nothing is opened by guess, and no sentence becomes its name.
    @Test(arguments: ["Abre o Figmento. Escreve bom dia", "Open Figmento, type buy bread", "Abre o Finder. Salva", "Abre o Finder escreve bom dia"])
    func theSecondOrderIsNeverPartOfAName(_ text: String) {
        if case let .applicationNotFound(name)? = evaluate(text).clarification { Issue.record("read as the name \(name)") }
    }

    /// Courtesy, a lone "vai" and the dot inside a name start no second order.
    @Test(arguments: [
        ("Abre o Notas.", "Notas"), ("Abre o Notas, por favor.", "Notas"), ("Open Notes, please.", "Notes"), ("Abre o Node.js", "Node.js"), ("Abre o Notas, faz favor.", "Notas"),
    ])
    func oneOrderStaysLocal(_ text: String, _ app: String) {
        let decision = evaluate(text)
        #expect(decision.route == .local)
        #expect(decision.actions == [.openApplication(name: app)])
        #expect(decision.remainder == nil)
    }

    /// A dot that belongs to the name stays in it: the request is read as before, and nothing of it is cut off.
    @Test(arguments: [("abre o St. Regis", "St. Regis"), ("open Mr. Robot", "Mr. Robot")])
    func theDotOfANameEndsNoSentence(_ text: String, _ name: String) {
        #expect(evaluate(text).clarification == .applicationNotFound(name: name))
    }

    @Test(arguments: ["abre o arquivo v2.3", "open version 2.3 of the file"])
    func theDotOfANumberEndsNoSentence(_ text: String) {
        let decision = evaluate(text)
        #expect(decision.actions.isEmpty)
        #expect(decision.remainder == nil)
    }

    /// Even a name whose dot is followed by what an order opens with, when that application is installed.
    @Test(arguments: ["abre o Dr. Play Studio", "open Dr. Play Studio"])
    func anInstalledNameIsNeverCut(_ text: String) {
        #expect(evaluate(text).actions == [.openApplication(name: "Dr. Play Studio")])
    }

    /// Taken back and replaced is one order, the last, and needs no model.
    @Test(arguments: ["abre o Notas, deixa pra lá, abre o Safari", "abre o Notas, não, deixa pra lá"])
    func aTakeBackIsNoSecondOrder(_ text: String) {
        #expect(evaluate(text).route != .planner)
    }

    /// What is typed is typed as it was said, punctuation and verbs included.
    @Test func dictationIsNotCut() {
        #expect(evaluate("digita Oi mãe, manda um beijo").actions == [.typeText(text: "Oi mãe, manda um beijo", into: nil)])
    }
}
