import Foundation
import Testing
@testable import VersaillesCore

private struct Installed: FastPathApplicationResolving {
    var apps: [String: FastPathApplication] = [
        "safari": FastPathApplication(displayName: "Safari", bundleID: "com.apple.Safari"),
        "notas": FastPathApplication(displayName: "Notas", bundleID: "com.apple.Notes"),
    ]

    func resolveApplication(named name: String) -> FastPathApplication? { apps[TextNormalizer.normalize(name)] }
    func resolveExactApplication(named name: String) -> FastPathApplication? { resolveApplication(named: name) }
}

/// "abre o YouTube" names a site of the table that is no installed app: its home page opens in the default browser,
/// locally. It never waits for the window in front to be read (field test, 21/12/2026: with an app whose window
/// could not be read in front, the request ended in "Não consegui ler a janela em frente").
@Suite("Opening a site of the table by its name")
struct OpenKnownSiteTests {
    private func evaluate(_ text: String, apps: Installed = Installed(), typed: Bool = true, system: HostSystem = .current) -> FastPathDecision {
        let now = Date()
        return FastPathEngine(appResolver: apps, system: system).evaluate(
            transcript: Transcript(id: UUID(), text: text, isFinal: true, locale: "pt-BR", startedAt: now,
                                   updatedAt: now, providerID: typed ? FastPathEngine.typedProviderID : "apple"),
            sessionOpen: true, snapshot: nil, lastActionLine: nil
        )
    }

    @Test(arguments: [
        ("abre o YouTube", "https://www.youtube.com"), ("Abre o YouTube.", "https://www.youtube.com"),
        ("open YouTube", "https://www.youtube.com"), ("abre a Wikipédia", "https://pt.wikipedia.org"),
        ("abre o GitHub, por favor", "https://github.com"),
    ])
    func aSiteOfTheTableOpensItsHomePageLocally(text: String, home: String) {
        for typed in [true, false] {
            let decision = evaluate(text, typed: typed)
            #expect(decision.route == .local, "\(text) typed=\(typed): \(decision.route)")
            #expect(decision.actions.count == 1, "\(text)")
            guard case let .openURL(url)? = decision.actions.first else {
                Issue.record("\(text): expected open-url, got \(decision.actions)")
                continue
            }
            #expect(url.absoluteString.hasPrefix(home), "\(text): \(url)")
            #expect(decision.clarification == nil)
        }
    }

    @Test func anInstalledAppOfThatNameStillWins() {
        var apps = Installed()
        apps.apps["youtube"] = FastPathApplication(displayName: "YouTube", bundleID: "dev.test.youtube")
        #expect(evaluate("abre o YouTube", apps: apps).actions == [.openApplication(name: "YouTube")])
    }

    @Test(arguments: [
        ("abre o site do banco", FastPathRoute.planner, nil as FastPathClarification?, HostSystem.mac),
        ("abre o bloco de notas", .local, .applicationNotFound(name: "bloco de notas"), .mac),
        ("abre o bloco de notas", .local, .applicationNotFound(name: "Notepad"), .windows),
        ("abre o primeiro e-mail", .planner, nil, .mac),
        ("abre a conversa com a Maria", .decision, nil, .mac),
    ] as [(String, FastPathRoute, FastPathClarification?, HostSystem)])
    func otherObjectsGoOnAsBefore(text: String, route: FastPathRoute, clarification: FastPathClarification?, system: HostSystem) {
        let decision = evaluate(text, system: system)
        #expect(decision.route == route, "\(text): \(decision.route)")
        #expect(decision.actions.isEmpty, "\(text): \(decision.actions)")
        #expect(decision.clarification == clarification, "\(text): \(String(describing: decision.clarification))")
    }
}
