import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// "ativa o modo escuro" by the app's own session, over settings kept in a file of its own. It runs in a process of its own, set up
/// before anything reads a setting: the appearance of this computer is never touched.
@Suite(.timeLimit(.minutes(1)))
struct DarkModeOnASettingsFileTests {
    @Test func theAppearanceSaidIsWrittenOnlyWhenItDiffers() async {
        await #expect(processExitsWith: .success) {
            let folder = FileManager.default.temporaryDirectory.appending(path: "versailles-dark-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            setenv("GSETTINGS_BACKEND", "keyfile", 1)
            setenv("XDG_CONFIG_HOME", folder.path, 1)
            // The one key the app touches, so that it runs on a computer with no GNOME installed.
            setenv("GSETTINGS_SCHEMA_DIR", folder.path, 1)
            try DarkModeOnASettingsFileTests.writeSchema(in: folder)
            try await DarkModeOnASettingsFileTests.say()
        }
    }

    private static func writeSchema(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let schema = """
            <schemalist>
              <enum id="org.gnome.desktop.GDesktopColorScheme">
                <value nick="default" value="0"/><value nick="prefer-dark" value="1"/><value nick="prefer-light" value="2"/>
              </enum>
              <schema id="org.gnome.desktop.interface" path="/org/gnome/desktop/interface/">
                <key name="color-scheme" enum="org.gnome.desktop.GDesktopColorScheme"><default>'default'</default></key>
              </schema>
            </schemalist>
            """
        try schema.write(to: folder.appending(path: "org.gnome.desktop.interface.gschema.xml"), atomically: true, encoding: .utf8)
        _ = try run("/usr/bin/glib-compile-schemas", [folder.path])
    }

    private static func say() async throws {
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

    private static func scheme() throws -> String { try gsettings("get", "org.gnome.desktop.interface", "color-scheme") }

    private static func gsettings(_ arguments: String...) throws -> String { try run("/usr/bin/gsettings", arguments) }

    private static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let program = Process(), output = Pipe()
        program.executableURL = URL(fileURLWithPath: tool)
        program.arguments = arguments
        program.standardOutput = output
        try program.run()
        let said = output.fileHandleForReading.readDataToEndOfFile()
        program.waitUntilExit()
        guard program.terminationStatus == 0 else { throw VersaillesError.system(operation: "gsettings", code: program.terminationStatus) }
        return String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
