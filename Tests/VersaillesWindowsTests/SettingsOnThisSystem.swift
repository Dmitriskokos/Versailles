import Foundation
import VersaillesTestSupport
@testable import VersaillesWindows

/// What the tests of Settings that run on Linux too find with another name there. Linux has the same in `LinuxSettingsTestSupport.swift`.
enum Here {
    static let (keyC, keyF9, keyF10) = (67, 120, 121)
    static let notes = (portuguese: "Bloco de Notas", english: "Notepad")
    static let openInTheSystem = "Abrir no Windows"
    /// Where Foundation keeps what `UserDefaults` was told.
    static var preferences: String? { ProcessInfo.processInfo.environment["LOCALAPPDATA"] }

    static func says(_ text: String) -> String { text }
    static func foreignWords(in text: String) -> [String] { MacWords.found(in: text) }
    static func megabytes(_ model: WindowsVoiceModel) -> Int { model.id == WindowsVoiceModel.parakeet.id ? 692 : 822 }
}
