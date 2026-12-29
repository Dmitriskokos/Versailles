import Foundation
import Testing
@testable import VersaillesCore

private struct SpokenAddressCatalog: FastPathApplicationResolving {
    let apps: [FastPathApplication]
    func resolveApplication(named name: String) -> FastPathApplication? {
        let key = TextNormalizer.normalize(name)
        return apps.first { TextNormalizer.normalize($0.displayName) == key }
    }
    func resolveExactApplication(named name: String) -> FastPathApplication? { resolveApplication(named: name) }
    func application(wholeNamed name: String) -> FastPathApplication? { resolveApplication(named: name) }
    func applicationNameLengths(startingWith word: String) -> Set<Int>? {
        let hits = apps.compactMap { app -> Int? in
            let words = TextNormalizer.words(TextNormalizer.normalize(app.displayName))
            return words.first == word ? words.count : nil
        }
        return Set(hits)
    }
    func defaultBrowser() -> FastPathApplication? { apps.first { KnownApplications.isBrowser($0.bundleID) } }
}

@Suite("Spoken web addresses open directly without a model")
struct SpokenAddressTests {
    private static func apps(for system: HostSystem) -> [FastPathApplication] {
        switch system {
        case .mac:
            [
                FastPathApplication(displayName: "Safari", bundleID: "com.apple.Safari"),
                FastPathApplication(displayName: "X", bundleID: "com.example.x"),
                FastPathApplication(displayName: "Notas", bundleID: "com.apple.Notes"),
            ]
        case .windows:
            [
                FastPathApplication(displayName: "Chrome", bundleID: "chrome.exe"),
                FastPathApplication(displayName: "X", bundleID: "x.exe"),
            ]
        case .linux:
            [
                FastPathApplication(displayName: "Firefox", bundleID: "org.mozilla.firefox"),
                FastPathApplication(displayName: "X", bundleID: "org.example.x"),
            ]
        }
    }

    private static func browserName(for system: HostSystem) -> String {
        switch system {
        case .mac: "Safari"
        case .windows: "Chrome"
        case .linux: "Firefox"
        }
    }

    private func evaluate(_ text: String, on system: HostSystem, sessionOpen: Bool = true) -> FastPathDecision {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let catalog = SpokenAddressCatalog(apps: Self.apps(for: system))
        let engine = FastPathEngine(appResolver: catalog, system: system)
        let transcript = Transcript(
            id: UUID(), text: text, isFinal: true, locale: text.contains("dot") ? "en-US" : "pt-BR",
            startedAt: now, updatedAt: now, providerID: "test", origin: .openMicrophone)
        return engine.evaluate(transcript: transcript, sessionOpen: sessionOpen, snapshot: nil, lastActionLine: nil)
    }

    @Test("All spoken TLDs, verbs, paths, and multi-word domains open https directly on all three systems",
          arguments: [HostSystem.mac, .windows, .linux], [
              ("entra no example ponto com", "https://example.com"),
              ("entra em example ponto com", "https://example.com"),
              ("vai pro example ponto com", "https://example.com"),
              ("vai para example ponto com", "https://example.com"),
              ("acessa example ponto com", "https://example.com"),
              ("abre o site example ponto com", "https://example.com"),
              ("abre o site do banco do brasil ponto com ponto br", "https://bancodobrasil.com.br"),
              ("entra no site da magazine luiza ponto com ponto br", "https://magazineluiza.com.br"),
              ("abre o site das casas bahia ponto com ponto br", "https://casasbahia.com.br"),
              ("entra na página dos correios ponto com ponto br", "https://correios.com.br"),
              ("abre o site de example ponto com", "https://example.com"),
              ("abre o site do example.com", "https://example.com"),
              ("entra no site do example.com", "https://example.com"),
              ("vai pro site da magazine luiza ponto com ponto br", "https://magazineluiza.com.br"),
              ("acessa o site do banco do brasil ponto com ponto br", "https://bancodobrasil.com.br"),
              ("go to the website of example dot com", "https://example.com"),
              ("open the website of example dot com", "https://example.com"),
              ("go to the page of the example dot com", "https://example.com"),
              ("entra no casa e video ponto com ponto br", "https://casaevideo.com.br"),
              ("abre o casa e video ponto com ponto br", "https://casaevideo.com.br"),
              ("abre example ponto com", "https://example.com"),
              ("abre o edample ponto com", "https://edample.com"),
              ("entra no mercado livre ponto com ponto br", "https://mercadolivre.com.br"),
              ("abre o mercado livre ponto com ponto br", "https://mercadolivre.com.br"),
              ("vai pro banco do brasil ponto com ponto br", "https://bancodobrasil.com.br"),
              ("entra no wikipedia ponto org", "https://wikipedia.org"),
              ("entra no example ponto net", "https://example.net"),
              ("entra no uol ponto br", "https://uol.br"),
              ("entra no receita ponto gov ponto br", "https://receita.gov.br"),
              ("entra no example ponto br", "https://example.br"),
              ("entra no example ponto io", "https://example.io"),
              ("entra no example ponto dev", "https://example.dev"),
              ("entra no example ponto app", "https://example.app"),
              ("entra no example ponto ai", "https://example.ai"),
              ("entra no github ponto com barra versailles", "https://github.com/versailles"),
              ("entra no github ponto com barra grasel barra versailles", "https://github.com/grasel/versailles"),
              ("go to example dot com", "https://example.com"),
              ("open example dot com", "https://example.com"),
              ("go to github dot com slash versailles", "https://github.com/versailles"),
              ("entra no example.com", "https://example.com"),
              ("acessa example.com", "https://example.com"),
              ("vai pro example.com", "https://example.com"),
              ("vai pro site example ponto com", "https://example.com"),
              ("go to example.com", "https://example.com"),
              ("acessa example.com barra docs", "https://example.com/docs"),
              ("entra no github.com barra versailles", "https://github.com/versailles"),
              ("abre o x ponto com", "https://x.com"),
          ])
    func spokenAddressOpensDirectly(system: HostSystem, pair: (String, String)) {
        let (text, expected) = pair
        let decision = evaluate(text, on: system)
        #expect(decision.route == .local && decision.remainder == nil, "\(system) \(text): \(decision)")
        let urls = decision.actions.compactMap { if case let .openURL(url) = $0 { url } else { nil } }
        #expect(urls.map(\.absoluteString) == [expected], "\(system) \(text): \(decision.actions)")
        #expect(urls.allSatisfy { $0.scheme == "https" }, "\(system) \(text)")
    }

    @Test("Opening a named browser and entering a spoken address keeps both steps together on all three systems",
          arguments: [HostSystem.mac, .windows, .linux])
    func browserPlusSpokenAddress(system: HostSystem) {
        let browser = Self.browserName(for: system)
        let first = evaluate("Abre o \(browser) e entra no example ponto com", on: system)
        #expect(first.route == .local && first.remainder == nil, "\(system): \(first)")
        #expect(first.actions == [.openApplication(name: browser), .openURL(URL(string: "https://example.com")!)], "\(system): \(first.actions)")
        let second = evaluate("Abre o \(browser) e entra no x ponto com", on: system)
        #expect(second.route == .local && second.remainder == nil, "\(system): \(second)")
        #expect(second.actions == [.openApplication(name: browser), .openURL(URL(string: "https://x.com")!)], "\(system): \(second.actions)")
        let third = evaluate("Abre o \(browser) e vai pro example ponto com", on: system)
        #expect(third.route == .local && third.remainder == nil, "\(system): \(third)")
        #expect(third.actions == [.openApplication(name: browser), .openURL(URL(string: "https://example.com")!)], "\(system): \(third.actions)")
    }

    @Test("LiveSpeech hands the whole browser + spoken-address clause over when the browser already opened", arguments: [
        "Abre o Safari, entra no x ponto com.",
        "Abre o Safari e entra no x ponto com.",
        "Abre o Safari, entra no example.com.",
    ])
    func liveSpeechKeepsBrowserWithSpokenAddress(_ finalText: String) {
        let apps = Self.apps(for: .mac)
        let catalog = SpokenAddressCatalog(apps: apps)
        let clock = TestClock()
        var coordinator = LiveSpeechCoordinator(
            fastPath: FastPathEngine(appResolver: catalog, system: .mac),
            applicationNames: { apps.map(\.displayName) },
            now: { clock.now() }
        )
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func heard(_ text: String, final: Bool = false) -> Transcript {
            Transcript(id: UUID(), text: text, isFinal: final, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "apple-speech")
        }
        let partial = String(finalText.dropLast())
        _ = coordinator.ingest(heard(partial))
        clock.advance(.milliseconds(300))
        let early = coordinator.poll()
        #expect(early.first.map { if case .immediate = $0.kind { true } else { false } } == true, "\(finalText): \(early)")
        let final = coordinator.ingest(heard(finalText, final: true))
        guard case let .finalTurn(whole)? = final.first?.kind else {
            Issue.record("expected finalTurn keeping Safari for \(finalText), got \(final)")
            return
        }
        #expect(whole.text == finalText)
    }

    @Test("An installed app named X still opens when no dot-com follows")
    func bareAppXStillOpens() {
        let decision = evaluate("abre o X", on: .mac)
        #expect(decision.route == .local && decision.actions == [.openApplication(name: "X")])
    }

    @Test("Dictation, email, ports, http, spoken IPs, glued orders, and room talk never open a spoken URL", arguments: [
        HostSystem.mac, .windows, .linux,
    ], [
        "digita ana arroba exemplo ponto com",
        "escreve exemplo ponto com",
        "type example dot com",
        "ana arroba exemplo ponto com",
        "manda pra ana arroba exemplo ponto com",
        "entra no ana arroba exemplo ponto com",
        "abre user@example.com",
        "entra no http://example.com",
        "entra no example ponto com dois pontos 8080",
        "entra no example.com:8080",
        "entra no 192 ponto 168 ponto 1 ponto 1",
        "entra no 127 ponto 0 ponto 0 ponto 1",
        "entra no localhost dois pontos 3000",
        "entra no javascript:alert(1)",
        "entra no meu email e abre example ponto com",
        "abre o meu email e entra no example ponto com",
        "entra no notas depois abre example ponto com",
        "entra no notas agora vai para example ponto com",
        "go to notes then open example dot com",
        "open mail and go to example dot com",
        "eu vi isso num site ponto com ontem",
        "a gente fala disso ponto com calma",
        "that website dot com was down",
    ])
    func nonAddressesNeverOpenURL(system: HostSystem, text: String) {
        let decision = evaluate(text, on: system)
        let openedURLs = decision.actions.filter { if case .openURL = $0 { true } else { false } }
        #expect(openedURLs.isEmpty, "\(system) \(text): \(decision)")
    }

    @Test("LiveSpeech does not open a partial spoken or written address before the utterance finishes",
          arguments: [HostSystem.mac, .windows, .linux], [
              ("abre o mercado livre ponto com", "abre o mercado livre ponto com ponto br.", "https://mercadolivre.com.br"),
              ("entra no example ponto com", "entra no example ponto com barra docs.", "https://example.com/docs"),
              ("abre example.com", "abre example.com.br.", "https://example.com.br"),
              ("abre example.com.", "abre example.com.br.", "https://example.com.br"),
              ("abre o mercado livre ponto com.", "abre o mercado livre ponto com ponto br.", "https://mercadolivre.com.br"),
              ("abre o mercado livre ponto com, ponto br", "abre o mercado livre ponto com ponto br.", "https://mercadolivre.com.br"),
              ("entra no example ponto com, barra docs", "entra no example ponto com barra docs.", "https://example.com/docs"),
          ])
    func liveSpeechWaitsForCompleteAddress(system: HostSystem, pair: (String, String, String)) {
        let (partialText, finalText, expectedURL) = pair
        let apps = Self.apps(for: system)
        let catalog = SpokenAddressCatalog(apps: apps)
        let engine = FastPathEngine(appResolver: catalog, system: system)
        let clock = TestClock()
        var coordinator = LiveSpeechCoordinator(
            fastPath: engine,
            applicationNames: { apps.map(\.displayName) },
            now: { clock.now() }
        )
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func heard(_ text: String, final: Bool = false) -> Transcript {
            Transcript(id: UUID(), text: text, isFinal: final, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "apple-speech")
        }
        let early = coordinator.ingest(heard(partialText)) + {
            clock.advance(.milliseconds(300))
            return coordinator.poll()
        }()
        let ranEarly = early.contains {
            switch $0.kind {
            case .immediate, .clauseTurn, .finalTurn: true
            default: false
            }
        }
        #expect(!ranEarly, "\(system) \(partialText): \(early)")
        let finalRequests = coordinator.ingest(heard(finalText, final: true))
        #expect(finalRequests.count == 1, "\(system) \(finalText): \(finalRequests)")
        guard case let .finalTurn(whole)? = finalRequests.first?.kind else {
            Issue.record("expected finalTurn for \(system) \(finalText), got \(finalRequests)")
            return
        }
        let decision = engine.evaluate(transcript: whole, sessionOpen: true, snapshot: nil, lastActionLine: nil)
        let urls = decision.actions.compactMap { if case let .openURL(url) = $0 { url.absoluteString } else { nil } }
        #expect(urls == [expectedURL], "\(system) \(finalText): \(decision)")
    }

    @Test("The recognizer's sentence-ending dot never reaches a clause's text",
          arguments: [("abre o youtube", "abre o youtube"), ("abre o youtube.", "abre o youtube")])
    func sentenceEndingDotNeverReachesTheClauseText(said: String, clause: String) {
        var segmenter = LiveSpeechSegmenter()
        let first = segmenter.ingest(said)
        #expect(first.ready.isEmpty)
        #expect(first.remaining == clause)
        let split = segmenter.ingest(said + " e rola pra baixo")
        #expect(split.ready.map(\.text) == [clause])
    }

    @Test("A known site still runs while the person speaks, with or without a sentence-ending dot",
          arguments: [HostSystem.mac, .windows, .linux], [
              ("abre o youtube", "abre o youtube e rola pra baixo"),
              ("abre o youtube.", "abre o youtube. rola pra baixo"),
          ])
    func liveSpeechKnownSiteRunsBeforeTheEnd(system: HostSystem, pair: (String, String)) {
        let (partialText, continuedPartial) = pair
        let apps = Self.apps(for: system)
        let catalog = SpokenAddressCatalog(apps: apps)
        let engine = FastPathEngine(appResolver: catalog, system: system)
        let clock = TestClock()
        var coordinator = LiveSpeechCoordinator(
            fastPath: engine,
            applicationNames: { apps.map(\.displayName) },
            now: { clock.now() }
        )
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func heard(_ text: String, final: Bool = false) -> Transcript {
            Transcript(id: UUID(), text: text, isFinal: final, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "apple-speech")
        }
        _ = coordinator.ingest(heard(partialText))
        clock.advance(.milliseconds(300))
        _ = coordinator.poll()
        let early = coordinator.ingest(heard(continuedPartial)) + {
            clock.advance(.milliseconds(300))
            return coordinator.poll()
        }()
        let ranEarly = early.contains {
            switch $0.kind {
            case .immediate, .clauseTurn, .finalTurn: true
            default: false
            }
        }
        #expect(ranEarly, "\(system) \(partialText): \(early)")
        #expect(!early.contains { if case .deferred = $0.kind { true } else { false } }, "\(system) \(partialText): \(early)")
    }

    @Test("Search never carries spoken ponto com / dot com inside")
    func searchRejectsSpokenDomain() {
        for text in ["pesquisa edample ponto com", "pesquisa mercado livre ponto com ponto br", "search example dot com"] {
            let words = TextNormalizer.words(TextNormalizer.normalize(text))
            #expect(SearchSites.webSearchQuery(words: words, original: text) == nil, "\(text)")
        }
        for text in ["pesquisa receita de bolo com chocolate", "pesquisa ponto de ônibus"] {
            let words = TextNormalizer.words(TextNormalizer.normalize(text))
            #expect(SearchSites.webSearchQuery(words: words, original: text) != nil, "\(text)")
        }
    }

    @Test("Conversation containing ponto com stays ignored without the app name")
    func roomTalkWithPontoComStaysOut() {
        for text in ["eu vi isso num site ponto com ontem", "a gente fala disso ponto com calma", "that website dot com was down"] {
            let decision = evaluate(text, on: .mac, sessionOpen: true)
            #expect(decision.route == .ignore || decision.actions.isEmpty, "\(text): \(decision)")
            #expect(!OpenMicrophoneFilter.isForTheAssistant(text, route: decision.route), "\(text)")
        }
    }
}

private final class TestClock: @unchecked Sendable {
    private var current = ContinuousClock.Instant.now
    func now() -> ContinuousClock.Instant { current }
    func advance(_ by: Duration) { current = current.advanced(by: by) }
}
