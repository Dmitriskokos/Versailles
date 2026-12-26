import Foundation
import Testing
@testable import VersaillesRuntime
@testable import VersaillesCore

private func installed(_ names: [String]) -> InstalledAppsCatalog {
    InstalledAppsCatalog(initialApps: names.map {
        InstalledApp(displayName: $0, bundleID: "dev.test." + $0.replacingOccurrences(of: " ", with: ""), path: "/Applications/\($0).app")
    })
}

/// "Abre o app do X", "o programa de X": the preposition is no part of the name, unless an app is called so in whole.
@Suite("OpenTheAppOf")
struct OpenTheAppOfTests {
    private let catalog = installed(["Lousa", "Bloco Azul (Nightly)", "Notas", "Música", "Pomar Verde", "Pomar Roxo"])

    private func decide(
        _ text: String, origin: RequestOrigin = .shortcut, with resolver: (any FastPathApplicationResolving)? = nil
    ) -> FastPathDecision {
        let now = Date()
        let transcript = Transcript(id: UUID(), text: text, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                    providerID: "apple-speech", origin: origin)
        return FastPathEngine(appResolver: resolver ?? catalog, system: .mac)
            .evaluate(transcript: transcript, sessionOpen: true, snapshot: nil, lastActionLine: nil)
    }

    @Test(arguments: [
        ("abre o app da Lousa", "Lousa"), ("abre o aplicativo da Lousa", "Lousa"), ("abre o programa de Lousa", "Lousa"),
        ("abre o app das Lousa", "Lousa"), ("abra o aplicativo do Bloco Azul", "Bloco Azul (Nightly)"),
        ("Tá agora abra o app do Bloco Azul por favor.", "Bloco Azul (Nightly)"), ("abre o programa de notas", "Notas"),
        ("abre o app de música", "Música"),
    ])
    func theNameAfterThePrepositionOpens(_ text: String, _ app: String) {
        for origin in [RequestOrigin.shortcut, .openMicrophone] {
            let decision = decide(text, origin: origin)
            #expect(decision.actions == [.openApplication(name: app)], "\(text) \(origin): \(decision)")
        }
    }

    @Test(arguments: [
        ("abre o App da Lousa", "App da Lousa"), ("abre o app Da Praça", "Da Praça"), ("abre o app Jogo da Pipa", "Jogo da Pipa"),
    ])
    func anAppCalledSoInWholeKeepsItsName(_ text: String, _ name: String) {
        let both = installed(["Lousa", "Praça", name])
        #expect(decide(text, with: both).actions == [.openApplication(name: name)])
        #expect(decide(text, origin: .openMicrophone, with: both).actions == [.openApplication(name: name)])
    }

    @Test func severalAppsAreAskedAbout() {
        guard case let .chooseApplication(heard, apps) = decide("abre o app do Pomar").clarification else {
            Issue.record("\(decide("abre o app do Pomar"))")
            return
        }
        #expect(heard == "pomar")
        #expect(apps.map(\.displayName) == ["Pomar Roxo", "Pomar Verde"])
    }

    /// What is left is what "abre X" would be given, common words too, with no rule of its own.
    @Test(arguments: [
        ("abre o app do banco", "abre o banco"), ("abre o programa de notas", "abre as notas"),
        ("abre o app de música", "abre a música"), ("abre o app do YouTube", "abre o YouTube"),
        ("abre o app do Itaú", "abre o Itaú"), ("abre o app de um jogo", "abre um jogo"),
    ])
    func itIsDecidedAsTheNameAlone(_ said: String, _ alone: String) {
        for resolver in [catalog, installed(["Terminal"])] {
            let one = decide(said, with: resolver), two = decide(alone, with: resolver)
            #expect(one.route == two.route, "\(said): \(one)")
            #expect(one.actions == two.actions, "\(said): \(one.actions)")
            #expect(one.clarification == two.clarification, "\(said): \(one)")
        }
    }

    @Test func anUnknownOneIsSaidNotFoundByItsNameAlone() {
        #expect(decide("abre o app do Itaú").clarification == .applicationNotFound(name: "Itaú"))
        // The word app was said: a name that ends like an address is still a name.
        let net = decide("abre o app do Zimbro Net")
        #expect(net.actions.isEmpty && net.clarification == .applicationNotFound(name: "Zimbro Net"), "\(net)")
    }

    @Test func aSiteTheHistoryKnowsOpensAsForTheNameAlone() {
        let site = URL(string: "https://itau.com.br")!
        let history = DefaultBrowserApplicationResolver(base: catalog, defaultBrowser: { nil }, knownSite: { $0 == "itau" ? site : nil })
        #expect(decide("abre o app do Itaú", with: history).actions == [.openURL(site)])
    }

    /// The applications that open while `sentence` is being said, word by word, with a pause at its end.
    private func openedWhileSaying(_ sentence: String) -> [String] {
        final class TestClock: @unchecked Sendable { var instant = ContinuousClock.now }
        let clock = TestClock()
        var live = LiveSpeechCoordinator(
            fastPath: FastPathEngine(appResolver: catalog, system: .mac),
            applicationNames: { [catalog] in catalog.snapshot().map(\.displayName) },
            now: { clock.instant })
        let words = sentence.split(separator: " ")
        var requests: [LiveSpeechRequest] = []
        for count in 1...words.count {
            let now = Date()
            requests += live.ingest(Transcript(id: UUID(), text: words.prefix(count).joined(separator: " "), isFinal: false,
                                               locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "parakeet-local"))
            clock.instant += .milliseconds(50)
            requests += live.poll()
        }
        clock.instant += .milliseconds(900)
        requests += live.poll()
        return requests.compactMap(\.application).map(\.displayName)
    }

    /// As the name alone: one that another goes on from ("Bloco Azul (Nightly)") waits for the release either way.
    @Test(arguments: [("abre o app da Lousa", "abre a Lousa"), ("abre o aplicativo do Bloco Azul", "abre o Bloco Azul")])
    func whileItIsSaidItOpensAsTheNameAlone(_ said: String, _ alone: String) {
        #expect(openedWhileSaying(said) == openedWhileSaying(alone), "\(said)")
        if alone == "abre a Lousa" { #expect(openedWhileSaying(said) == ["Lousa"]) }
    }

    /// An app opens at a pause, before the sentence is over: the one named, and nothing that only resembles a part of it.
    @Test func atAPauseOnlyTheAppNamedOpens() {
        let apps = installed(["Spotify", "App Store", "Apple TV", "Meu Bloco", "Meet", "Dock"])
        let pause = RequestAtAPause(
            fastPath: FastPathEngine(appResolver: apps, system: .mac), applicationNames: { apps.snapshot().map(\.displayName) },
            locale: "pt-BR")
        func opened(_ sentence: String) -> [String] {
            var live = LiveSpeechCoordinator(
                fastPath: FastPathEngine(appResolver: apps, system: .mac), applicationNames: { apps.snapshot().map(\.displayName) })
            let now = Date()
            return live.atThePause(Transcript(id: UUID(), text: sentence, isFinal: false, locale: "pt-BR", startedAt: now,
                                              updatedAt: now, providerID: "parakeet-local")).compactMap(\.application).map(\.displayName)
        }
        #expect(opened("abre o app do Spotify") == ["Spotify"])
        #expect(pause.mayRun("abre o app do Spotify"))
        let words = "abre o app do meu banco".split(separator: " ")
        for count in 1...words.count {
            let said = words.prefix(count).joined(separator: " ")
            #expect(opened(said) == [], "\(said)")
            #expect(!pause.mayRun(said), "\(said)")
        }
        #expect(decide("abre o app do meu banco", with: apps).clarification == .applicationNotFound(name: "meu banco"))
        // The name a model sends, by the same rule.
        #expect(FastPathEngine(appResolver: apps, system: .mac).applications(named: "app do meu banco").isEmpty)
    }

    /// "Meu", "sua": only an app really called so opens, with the word or without it.
    @Test(arguments: [("abre o app do meu banco", "Meu Banco"), ("abre o app do meu calendário", "Calendário")])
    func whatIsSomebodysOpensByItsWholeName(_ text: String, _ app: String) {
        #expect(decide(text, with: installed([app])).actions == [.openApplication(name: app)])
    }
}
