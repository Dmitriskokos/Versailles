import Foundation
import Testing
@testable import VersaillesCore

private struct Installed: FastPathApplicationResolving {
    static let names = ["Notas", "Mail", "Safari", "Calculadora", "Música", "GitHub"]
    func resolveApplication(named name: String) -> FastPathApplication? { resolveExactApplication(named: name) }
    func resolveExactApplication(named name: String) -> FastPathApplication? {
        Self.names.first { TextNormalizer.normalize($0) == TextNormalizer.normalize(name) }
            .map { FastPathApplication(displayName: $0, bundleID: "com.example.\($0)") }
    }
}

@Suite("An opening that ran and was taken back")
struct OpeningTakenBackTests {
    private func taken(_ text: String, locale: String = "pt-BR") -> OpeningTakenBack? {
        OpeningTakenBack(text, opened: AppRef(bundleID: "com.example.Notas", name: "Notas", pid: 1), locale: locale,
                         fastPath: FastPathEngine(appResolver: Installed()))
    }

    @Test("the site of the last app, once, without a guessed address", arguments: [
        ("pt-BR", "abre o GitHub", "não o app, o site", "abre o site do GitHub"),
        ("pt-BR", "abre o GitHub", "não, o site", "abre o site do GitHub"),
        ("en-US", "open GitHub", "not the app, the website", "open the website of GitHub"),
    ])
    func site(locale: String, first: String, change: String, expected: String) throws {
        let engine = FastPathEngine(appResolver: Installed())
        let rules = RequestAtAPause(fastPath: engine, applicationNames: { Installed.names }, locale: locale)
        let app = AppRef(bundleID: "com.example.GitHub", name: "GitHub", pid: 1)
        let whole = first + ", " + change
        for text in [change, whole] {
            #expect(OpeningTakenBack(text, opened: app, locale: locale, fastPath: engine) == .replaced(by: expected))
        }
        #expect(rules.mayRunAlready(in: whole, after: [first]) == change)
        #expect(rules.mayRunAlready(in: whole, after: [first, change]) == nil)
        #expect(rules.rest(of: first + ", " + change, in: whole) == .nothing)
        #expect(rules.mayRunAlready(in: whole + " do banco", after: [first]) == nil)
        #expect(rules.mayRunAlready(in: whole, after: []) == nil)
        var live = LiveSpeechCoordinator(fastPath: engine, applicationNames: { Installed.names })
        let now = Date()
        var speech = Transcript(id: UUID(), text: first, isFinal: false, locale: locale, startedAt: now, updatedAt: now, providerID: "test", origin: .shortcut)
        #expect(live.atRest(speech).count == 1)
        speech.text = whole
        let sent = try #require(live.atRest(speech).first)
        guard case let .immediate(order) = sent.kind else { Issue.record("expected site correction"); return }
        #expect(order.text == change)
        #expect(live.atRest(speech).isEmpty)
        speech.isFinal = true
        guard case .finalHandled? = live.ingest(speech).last?.kind else { Issue.record("repeated at release"); return }
    }

    @Test func unknownSite() {
        #expect(taken("não o app, o site") == nil)
        #expect(taken("não, o site") == nil)
    }

    @Test("another app in its place", arguments: [
        ("não, o Safari", "abre o Safari"), ("não o Safari", "abre o Safari"), ("Não, abre o Safari.", "abre o Safari."), ("e não, o Safari", "abre o Safari"),
        ("aliás, o Safari", "abre o Safari"), ("quer dizer, o Safari", "abre o Safari"), ("ou melhor, abre o Safari", "abre o Safari"),
        ("na verdade, a Calculadora", "abre a Calculadora"), ("abre o Notas, não, o Safari", "abre o Safari"), ("abre o Notas e... não, o Safari", "abre o Safari"),
        ("não, não, o Safari", "abre o Safari"), ("não, pera, o Safari", "abre o Safari"), ("não, para, o Safari", "abre o Safari"), ("abre o Notas não o Safari", "abre o Safari"), ("não, espera, abre o Safari", "abre o Safari"), ("não, o Safári, por favor", "abre o Safári, por favor"),
        ("abre um Notas no o Safari.", "abre o Safari."), ("ou melhor ou Safari.", "abre Safari."), ("não, o Safari e escreve bom dia", "abre o Safari e escreve bom dia"),
    ])
    func replaced(said: String, request: String) { #expect(taken(said) == .replaced(by: request)) }

    @Test("the same in English", arguments: [
        ("no, Safari", "open Safari"), ("I mean Safari", "open Safari"), ("open Notas, actually, open Safari", "open Safari"),
        ("or rather Mail and write hello", "open Mail and write hello"),
    ])
    func replacedInEnglish(said: String, request: String) { #expect(taken(said, locale: "en-US") == .replaced(by: request)) }

    @Test("nothing in its place", arguments: ["não", "não, deixa pra lá", "deixa pra lá", "e cancela", "abre o Notas, não", "abre o Notas e esquece", "não, não", "não, deixa pra lá, obrigado", "não precisa",
                                                  "melhor não", "abre o Notas, na verdade não", "não, pode parar", "abre o Notas e... não"])
    func dropped(said: String) { #expect(taken(said) == .dropped) }

    @Test("the same in English", arguments: ["actually, don't", "never mind", "open Notas, no", "no, forget it"])
    func droppedInEnglish(said: String) { #expect(taken(said, locale: "en-US") == .dropped) }

    @Test("and what leaves it open", arguments: ["wait a second", "hold on", "stop", "open Notas and not Safari", "open Notas and no Safari", "open Safari, no, Mail", "no, stop the Mail", "no, thanks", "leave it"])
    func staysInEnglish(said: String) { #expect(taken(said, locale: "en-US") == nil) }

    @Test("what is about something else leaves it open", arguments: [
        "", "e escreve bom dia", "e abre o Safari", "e não fecha o Mail", "e não abre o Safari", "não abre o Safari", "abre o Notas, não abre o Safari", "aliás, cria uma nota", "na verdade, escreve bom dia",
        "não, o Notas", "não, o site do banco", "no Safari", "abre o Notas no Safari", "e escreve que não", "e escreve não, o Safari", "aliás", "abre o Notas", "abre o Notas do trabalho",
        "rola pra baixo, não, o Safari", "abre o Notas e não o Safari", "e não o Safari", "abre o Notas, não o Safari", "e abre o Safari, não, o Mail", "abre o Safari, não", "não, para a Calculadora", "não, para a música", "não, para, a música", "não, obrigado", "não, valeu", "não precisa de mais nada", "não quero mais nada", "espera um pouco", "abre o Notas, espera", "para", "não sei", "não, sim", "não, tá", "não, o meu", "não vai", "depois eu vejo", "não esquece de salvar", "e manda pra Ana, deixa pra lá",
    ])
    func stays(said: String) { #expect(taken(said) == nil) }
}
