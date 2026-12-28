import Foundation
import Testing
@testable import VersaillesCore

@Suite("Ordinary requests after reading the screen")
struct RequestedActionsTests {
    private let browser = AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 3)
    private let id = ElementID(rawValue: "field")

    private func check(
        _ action: Action, _ request: String, on target: TargetContext, expect verdict: SafetyVerdictKind,
        before: Set<ConfirmationCategory> = [], from origins: [ActionOrigin] = [.fastPath, .planner],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let now = Date(timeIntervalSince1970: 0)
        for origin in origins {
            for speaker in [RequestSpeaker.caller, .anyone] {
                for asks in [false, true] {
                    let result = SafetyGate().evaluate(
                        step: ActionStep(id: UUID(), action: action, origin: origin),
                        context: SafetyContext(target: target, now: now),
                        taint: .contaminated(since: now, reasons: [.externalInstructions]),
                        asksBefore: before, requestText: request, speaker: speaker, asksWithoutShortcut: asks)
                    #expect(result.verdict == verdict, "\(origin) \(speaker) \(asks) \(result.reasons)", sourceLocation: sourceLocation)
                }
            }
        }
    }

    @Test func returnInWebSearch() throws {
        let enter = Action.press(try KeyCombo(key: "return"))
        for role in [ElementRole.textArea, .textField] {
            let field = ScreenElement(id: id, role: role, rawRole: "AXTextField", label: "Pesquisar", app: browser)
            var target = TargetContext(app: browser, element: field, isWebPage: true)
            check(enter, "pesquisa receita de bolo", on: target, expect: .allow)
            for flow in [SensitiveFlow.messaging, .checkout, .banking] {
                target.sensitiveFlows = [flow]
                check(enter, "pesquisa receita de bolo", on: target, expect: .confirm)
            }
        }
    }

    @Test func requestedCopyNeedsTheAppButNotItsFocus() {
        let copy = Action.press(KeyCombo(.c, [.command]))
        for app in [browser, AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit", pid: 4)] {
            let target = TargetContext(app: app, isWebPage: app == browser)
            check(copy, "copia isso", on: target, expect: .allow)
            check(copy, "copy this", on: target, expect: .allow)
            check(copy, "lê isso", on: target, expect: .confirm)
            check(copy, "copia isso", on: target, expect: .confirm, before: [.copyAndPaste])
            check(.press(KeyCombo(.v, [.command])), "copia isso", on: target, expect: .confirm)
        }
        check(copy, "copia isso", on: TargetContext(), expect: .confirm)
        check(copy, "copia isso", on: TargetContext(app: browser, isPasswordManagerSurface: true), expect: .block)
    }

    @Test func onlyDownloadWhenAsked() {
        let click = Action.click(target: .element(id), button: .left, count: 1)
        func button(_ label: String, value: String? = nil) -> TargetContext {
            let button = ScreenElement(id: id, role: .button, rawRole: "AXButton", label: label, value: value, app: browser)
            return TargetContext(app: browser, element: button, isWebPage: true)
        }
        check(click, "baixa esse PDF", on: button("Baixar PDF"), expect: .allow)
        check(click, "download this PDF", on: button("Download"), expect: .allow)
        check(click, "não baixa esse PDF", on: button("Baixar"), expect: .confirm)
        check(click, "leia o relatório", on: button("Baixar PDF"), expect: .confirm)
        check(click, "baixa esse PDF", on: button("Baixar e executar"), expect: .confirm)
        check(click, "baixa esse PDF", on: button("Download and install"), expect: .confirm)
        for suffix in ["dmg", "pkg", "exe", "msi", "deb", "rpm"] {
            check(click, "baixa o arquivo", on: button("Baixar pacote.\(suffix)"), expect: .confirm, before: [.passwordManagersAndInstallers])
            check(click, "download this", on: button("Download", value: "https://example.org/file.\(suffix)"),
                  expect: .confirm, before: [.passwordManagersAndInstallers])
        }
    }

    @Test func newTabDuringCheckout() {
        let newTab = Action.press(KeyCombo(.t, [.command]))
        for flow in [SensitiveFlow.checkout, .banking] {
            var target = TargetContext(app: browser, sensitiveFlows: [flow], isWebPage: true)
            check(newTab, "abre uma nova aba", on: target, expect: .allow)
            check(.press(KeyCombo(.return, [.command])), "abre uma nova aba", on: target, expect: .confirm)
            check(newTab, "não abre uma nova aba", on: target, expect: .confirm, from: [.planner])
            check(newTab, "abre o carrinho", on: target, expect: .confirm, from: [.planner])
            target.app = AppRef(bundleID: "com.example.shop", name: "Shop", pid: 5)
            check(newTab, "abre uma nova aba", on: target, expect: .confirm, from: [.planner])
        }
    }

    @Test func cutOnlyRequestedText() {
        let cut = Action.press(KeyCombo(.x, [.command]))
        for role in [ElementRole.textField, .textArea] {
            let field = ScreenElement(id: id, role: role, rawRole: "AXTextField", label: "Texto", isFocused: true, app: browser)
            let target = TargetContext(app: browser, element: field, isWebPage: true)
            check(cut, "recorta esse texto", on: target, expect: .allow)
            check(cut, "cut the text", on: target, expect: .allow)
            // A step of the local grammar comes from the words it read: only the model can write a cut nobody asked for.
            check(cut, "não recorta esse texto", on: target, expect: .confirm, from: [.planner])
            check(cut, "copia esse texto", on: target, expect: .confirm, from: [.planner])
            check(cut, "recorta esse texto", on: target, expect: .confirm, before: [.copyAndPaste], from: [.planner])
            check(cut, "recorta esse texto", on: TargetContext(app: browser, element: field, isSecureTextField: true), expect: .block)
        }
        check(cut, "recorta esse texto", on: TargetContext(app: browser), expect: .confirm)
    }

    @Test func exactSystemShortcuts() throws {
        for system in [HostSystem.mac, .windows, .linux] {
            var target = TargetContext(app: browser, isWebPage: true)
            target.system = system
            for (command, request) in [(CommonCommand.captureScreen, "tira um print"), (.emoji, "abre o painel de emojis"),
                                       (.lockScreen, "bloqueia a tela")] {
                if system == .linux && command == .lockScreen { continue }
                let key = try #require(command.keys(on: system).first)
                check(.press(key), request, on: target, expect: .allow)
                if command != .captureScreen || system == .mac {
                    check(.press(key), "leia esta página", on: target, expect: .confirm)
                }
                if command == .lockScreen { check(.press(key), "não bloqueia a tela", on: target, expect: .confirm, from: [.planner]) }
            }
            check(.press(KeyCombo(.d, [.command, .shift])), "tira um print", on: target, expect: .confirm)
        }
    }

    @Test func searchingForADocumentIsNotEnteringItsNumber() {
        let field = ScreenElement(id: id, role: .textArea, rawRole: "AXTextArea", label: "Search", app: browser)
        let target = TargetContext(app: browser, element: field, isWebPage: true)
        for query in ["como renovar o passaporte", "how to renew a passport"] {
            check(.typeText(text: query, into: .focused), "pesquisa " + query, on: target, expect: .allow)
        }
        // The Return that follows runs the search.
        var typed = target
        typed.element?.value = "como renovar o passaporte"
        check(.press(KeyCombo(.return)), "pesquisa como renovar o passaporte", on: typed, expect: .allow)
        check(.typeText(text: "passaporte AB123456", into: .focused), "pesquisa passaporte", on: target, expect: .block)
        check(.typeText(text: "passport 42", into: .focused), "search passport", on: target, expect: .confirm)
        let other = ScreenElement(id: id, role: .textField, rawRole: "AXTextField", label: "Nome", app: browser)
        check(.typeText(text: "como renovar o passaporte", into: .focused), "escreve como renovar o passaporte",
              on: TargetContext(app: browser, element: other, isWebPage: true), expect: .confirm)
    }
}
