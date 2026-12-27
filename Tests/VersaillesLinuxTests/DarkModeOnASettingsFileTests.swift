import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// "ativa o modo escuro" by the app's own session, over settings kept in a file. It changes the appearance, so it runs only with them
/// there: `GSETTINGS_BACKEND=keyfile XDG_CONFIG_HOME=$(mktemp -d) swift test --filter DarkModeOnASettingsFileTests`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GSETTINGS_BACKEND"] == "keyfile"), .timeLimit(.minutes(1)))
struct DarkModeOnASettingsFileTests {
    @Test func theAppearanceSaidIsWrittenOnlyWhenItDiffers() async throws {
        let bench = try Bench()
        defer { bench.end() }
        let overlay = FakeOverlay()
        let assembly = WindowsSessionAssembly(overlay: overlay, secrets: bench.secrets, transport: MockHTTPTransport(), configurationStore: bench.store)
        assembly.voiceModels = bench.voice
        assembly.test = .init(observer: EditorInFront())
        await assembly.setSilentMode(true)
        await assembly.start()
        func alreadySo() -> Int { overlay.recordedStates().compactMap(\.detail).filter { $0 == SpokenMessages.alreadySo() }.count }

        func ask(_ said: String, from before: String? = nil, expecting after: String, isAlready: Bool = false) async throws {
            if let before { _ = try gsettings("set", "org.gnome.desktop.interface", "color-scheme", before) }
            let was = try scheme(), saidSo = alreadySo()
            await assembly.submitText(said)
            let now = try scheme()
            print("\(said): \(was) -> \(now)")
            #expect(now == "'\(after)'", "\(said)")
            #expect(alreadySo() - saidSo == (isAlready ? 1 : 0), "\(said)")
        }
        try await ask("ativa o modo escuro", from: "default", expecting: "prefer-dark")
        try await ask("ativa o modo escuro do Ubuntu", expecting: "prefer-dark", isAlready: true)
        try await ask("desativa o modo escuro do Linux", expecting: "default")
        try await ask("turn off dark mode", from: "prefer-light", expecting: "prefer-light", isAlready: true)
        try await ask("turn on dark mode", expecting: "prefer-dark")
        await assembly.stop()
    }

    private func scheme() throws -> String { try gsettings("get", "org.gnome.desktop.interface", "color-scheme") }

    private func gsettings(_ arguments: String...) throws -> String {
        let program = Process(), output = Pipe()
        program.executableURL = URL(fileURLWithPath: "/usr/bin/gsettings")
        program.arguments = arguments
        program.standardOutput = output
        try program.run()
        let said = output.fileHandleForReading.readDataToEndOfFile()
        program.waitUntilExit()
        guard program.terminationStatus == 0 else { throw VersaillesError.system(operation: "gsettings", code: program.terminationStatus) }
        return String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
