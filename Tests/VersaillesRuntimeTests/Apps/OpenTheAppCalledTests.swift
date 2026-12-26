import Foundation
import Testing
@testable import VersaillesRuntime
import VersaillesCore

/// "Abre o aplicativo X": the word that says it is an app is no part of its name, unless it is (an "App Azul").
@Suite("OpenTheAppCalled")
struct OpenTheAppCalledTests {
    private let catalog = InstalledAppsCatalog(initialApps: [
        InstalledApp(displayName: "Bloco Azul (Nightly)", bundleID: "dev.test.blocoazul", path: "/Applications/Bloco Azul (Nightly).app"),
        InstalledApp(displayName: "Calculadora", bundleID: "com.apple.calculator", path: "/System/Applications/Calculator.app",
                     alternateNames: ["Calculator"]),
        InstalledApp(displayName: "App Azul", bundleID: "dev.test.appazul", path: "/Applications/App Azul.app"),
        InstalledApp(displayName: "Pomar Verde", bundleID: "dev.test.pomarverde", path: "/Applications/Pomar Verde.app"),
        InstalledApp(displayName: "Pomar Roxo", bundleID: "dev.test.pomarroxo", path: "/Applications/Pomar Roxo.app"),
        InstalledApp(displayName: "Lousa", bundleID: "dev.test.lousa", path: "/Applications/Lousa.app"),
    ])

    private func decide(
        _ text: String, origin: RequestOrigin = .shortcut, typed: Bool = false, in installed: InstalledAppsCatalog? = nil
    ) -> FastPathDecision {
        let now = Date()
        let transcript = Transcript(id: UUID(), text: text, isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                    providerID: typed ? FastPathEngine.typedProviderID : "apple-speech", origin: origin)
        return FastPathEngine(appResolver: installed ?? catalog, system: .mac)
            .evaluate(transcript: transcript, sessionOpen: true, snapshot: nil, lastActionLine: nil)
    }

    @Test(arguments: [
        ("abre o app Bloco Azul", "Bloco Azul (Nightly)"),
        ("abra o aplicativo Bloco Azul", "Bloco Azul (Nightly)"),
        ("abre o programa Bloco Azul", "Bloco Azul (Nightly)"),
        ("Tá agora abra o aplicativo Bloco Azul.", "Bloco Azul (Nightly)"),
        ("tá, agora abre o app Bloco Azul", "Bloco Azul (Nightly)"),
        ("abre o aplicativo Bloco Azul por favor", "Bloco Azul (Nightly)"),
        ("open the Bloco Azul app", "Bloco Azul (Nightly)"),
        ("open the app Bloco Azul", "Bloco Azul (Nightly)"),
        ("okay now open the Bloco Azul application", "Bloco Azul (Nightly)"),
        ("open the calculator app", "Calculadora"),
        ("open the calculator program", "Calculadora"),
        ("abre o aplicativo Lousa", "Lousa"),
        ("abre o App Azul", "App Azul"),
        ("abre o app App Azul", "App Azul"),
        ("abre o aplicativo Azul", "App Azul"),
    ])
    func theNameOpensWithNoModel(_ text: String, _ app: String) {
        for typed in [true, false] {
            let decision = decide(text, typed: typed)
            #expect(decision.route == .local, "\(text) typed=\(typed)")
            #expect(decision.actions == [.openApplication(name: app)], "\(text) typed=\(typed)")
            #expect(decision.clarification == nil, "\(text) typed=\(typed)")
        }
    }

    @Test(arguments: ["abre o app Pomar", "abra o aplicativo Pomar", "open the Pomar app"])
    func severalAppsAreAskedAbout(_ text: String) {
        guard case let .chooseApplication(heard, apps) = decide(text).clarification else {
            Issue.record("\(text): \(decide(text))")
            return
        }
        #expect(heard == "pomar")
        #expect(apps.map(\.displayName) == ["Pomar Roxo", "Pomar Verde"])
    }

    @Test(arguments: [
        ("abre o app Zimbro", "Zimbro"), ("abre o programa Zimbro", "Zimbro"), ("open the Zimbro app", "Zimbro"),
        ("open Zimbro app", "Zimbro"), ("Open the Zimbro app, please.", "Zimbro"),
        // "Net" is also how an address ends.
        ("abre o app Net", "Net"), ("open the Net app", "Net"),
    ])
    func anUnknownAppIsSaidNotFoundAndIsNoWebAddress(_ text: String, _ name: String) {
        let decision = decide(text)
        #expect(decision.actions.isEmpty, "\(text): \(decision.actions)")
        #expect(decision.clarification == .applicationNotFound(name: name), "\(text): \(decision)")
    }

    @Test(arguments: [
        "abre o aplicativo que eu uso para editar vídeo", "abre um app", "abre o aplicativo", "open the YouTube app",
    ])
    func whatIsNoNameIsStillTheModels(_ text: String) {
        let decision = decide(text)
        #expect(decision.route != .local, "\(text): \(decision)")
        #expect(decision.actions.isEmpty, "\(text)")
    }

    /// A recognizer writes "WhatsApp" as "whats app": one name, installed or not, and never the address whats.app.
    @Test(arguments: [
        ("abre o WhatsApp", "abre o Whats App"), ("open WhatsApp", "open whats app"),
        ("abre o aplicativo WhatsApp", "abre o aplicativo Whats App"),
    ])
    func bothSpellingsOfWhatsAppDoTheSame(_ one: String, _ two: String) {
        let with = InstalledAppsCatalog(initialApps: [
            InstalledApp(displayName: "WhatsApp", bundleID: "net.whatsapp.WhatsApp", path: "/Applications/WhatsApp.app"),
        ])
        for text in [one, two] {
            #expect(decide(text, in: with).actions == [.openApplication(name: "WhatsApp")], "\(text): \(decide(text, in: with))")
            let without = decide(text)
            #expect(without.actions.isEmpty, "\(text): \(without.actions)")
            #expect(without.clarification == .applicationNotFound(name: "WhatsApp"), "\(text): \(without)")
        }
    }

    @Test func aSpokenDomainIsStillAnAddress() {
        #expect(decide("abre example.app", typed: true).actions == [.openURL(URL(string: "https://example.app")!)])
    }

    /// Said in the room with no call, only a whole name opens, with or without the word.
    @Test func heardInTheRoomTheWholeNameOpens() {
        #expect(decide("abre o aplicativo Lousa", origin: .openMicrophone).actions == [.openApplication(name: "Lousa")])
        #expect(decide("tá, agora abre o app Lousa", origin: .openMicrophone).actions == [.openApplication(name: "Lousa")])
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

    @Test(arguments: [
        "abre o aplicativo Lousa", "abra o programa Lousa", "Tá agora abra o aplicativo Lousa", "open the Lousa app",
    ])
    func whileItIsSaidItOpensAtThePause(_ sentence: String) {
        #expect(openedWhileSaying(sentence) == ["Lousa"])
    }

    /// A name that another goes on from waits for the release, with the word as without it.
    @Test(arguments: ["abre o app Bloco", "abre o aplicativo Bloco", "abre o programa Bloco"])
    func aNameStillBeingSaidWaitsAsWithoutTheWord(_ sentence: String) {
        #expect(openedWhileSaying(sentence) == openedWhileSaying("abre o Bloco"), "\(sentence)")
    }
}
