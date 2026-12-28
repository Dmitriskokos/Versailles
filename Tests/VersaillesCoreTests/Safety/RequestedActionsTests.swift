import Foundation
import Testing
@testable import VersaillesCore

@Suite("Ordinary requests after reading the screen")
struct RequestedActionsTests {
    private let browser = AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 3)
    private let id = ElementID(rawValue: "field")

    private func check(
        _ action: Action, _ request: String, on target: TargetContext, expect verdict: SafetyVerdictKind,
        before: Set<ConfirmationCategory> = [], sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let now = Date(timeIntervalSince1970: 0)
        for origin in [ActionOrigin.fastPath, .planner] {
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
}
