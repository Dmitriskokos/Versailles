import AppKit
import Testing
import VersaillesCore
import VersaillesRuntime
@testable import VersaillesMac

/// An error says at its end where to go ("Settings › Providers"): the pill grows before those words are cut.
@Suite("Width of a pill with a message") @MainActor
struct PillMessageWidthTests {
    private nonisolated static let languages = [["pt-BR"], ["en-US"]]

    private static func fits(_ message: String, width: CGFloat, controls: PillControls) -> Bool {
        let font = NSFont.systemFont(ofSize: 15 * 0.85, weight: .semibold)
        // The face: 14 before the mark, 32 of it, 12 after it, and at most 18 before the buttons.
        let room = CGSize(width: width - 76 - controls.width, height: .greatestFiniteMagnitude)
        let height = (message as NSString).boundingRect(
            with: room, options: .usesLineFragmentOrigin, attributes: [.font: font]).height
        // Two lines: three of them come out a hair under three times the glyph height.
        return height <= 2 * ceil(font.ascender - font.descender + font.leading) + 1
    }

    @Test(arguments: languages)
    func theWholeMessageIsShown(_ language: [String]) {
        for message in [
            SpokenMessages.needsDecisionKey(preferredLanguages: language), SpokenMessages.localModeOnly(preferredLanguages: language),
            SpokenMessages.needsTextModel(preferredLanguages: language), SpokenMessages.plannerGaveNoAction(preferredLanguages: language),
            SpokenMessages.decisionUnavailable(.failed, preferredLanguages: language),
            SpokenMessages.textModelFailure(VersaillesError.http(status: 429, bodyPreview: ""), preferredLanguages: language) ?? "",
        ] {
            #expect(!message.isEmpty)
            for controls in [PillControls.dismiss, .retry] {
                let width = DobraLayout.messageWidth(message, controls: controls, least: 396 + controls.width)
                #expect(width <= 640 && Self.fits(message, width: width, controls: controls), "\(message)")
            }
        }
    }

    /// What was asked, however long, and the longest name of an application that is likely: where to connect is still read.
    @Test(arguments: languages)
    func theRestNeedingAModelIsShownWhole(_ language: [String]) {
        for application in ["Notas", "Editor de Texto", "Microsoft Remote Desktop"] {
            for rest in [nil, "write good morning.", "escreve uma mensagem bem comprida para a equipe inteira sobre a reunião"] {
                for missing in [nil, SpokenMessages.DecisionProblem.notConfigured] {
                    let message = SpokenMessages.restNeedsTextModel(firstStep: .openApplication(name: application), remainder: rest,
                                                                    missingDecision: missing, preferredLanguages: language)
                    for controls in [PillControls.dismiss, .retry] {
                        let width = DobraLayout.messageWidth(message, controls: controls, least: 396 + controls.width)
                        #expect(width <= 640 && Self.fits(message, width: width, controls: controls), "\(message)")
                    }
                }
            }
        }
    }

    @Test(arguments: languages)
    func theFirstOnesFitThePanelToo(_ language: [String]) {
        for message in [SpokenMessages.needsDecisionKey(preferredLanguages: language), SpokenMessages.localModeOnly(preferredLanguages: language)] {
            let width = DobraLayout.messageWidth(message, controls: .none, least: 350, most: InvocationPanel.width)
            #expect(Self.fits(message, width: width, controls: .none), "\(message)")
        }
    }

    @Test func aShortMessageKeepsTheUsualWidth() {
        #expect(DobraLayout.messageWidth("Não entendi.", controls: .dismiss, least: 432) == 432)
    }
}
