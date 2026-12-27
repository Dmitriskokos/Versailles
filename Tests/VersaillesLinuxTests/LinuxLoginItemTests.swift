import Foundation
import Testing
import VersaillesRuntime
@testable import VersaillesLinux

struct LinuxLoginItemTests {
    let config = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var file: URL { config.appendingPathComponent("autostart/dev.versailles.Versailles.desktop") }

    @Test func usesTheDesktopEntryAndHonorsExternalChanges() throws {
        defer { try? FileManager.default.removeItem(at: config) }
        let system = LinuxLoginItem(config: config)
        var item = LoginItem(system: system)
        #expect(item.status == .off)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        item.setEnabled(true)
        let entry = try String(contentsOf: file, encoding: .utf8)
        #expect(entry.contains("TryExec=/usr/lib/versailles/VersaillesLinuxApp\n"))
        #expect(entry.contains("Exec=/usr/lib/versailles/VersaillesLinuxApp --quiet\n"))
        #expect(item.status == .on)
        for flag in ["Hidden=true", "X-GNOME-Autostart-enabled=false"] {
            try (entry + "\n" + flag + "\n").write(to: file, atomically: true, encoding: .utf8)
            item.refresh()
            #expect(item.status == .off)
            item.setEnabled(true)
            #expect(item.status == .on)
        }
        item.setEnabled(false)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(item.status == .off)
    }

    @Test func generalReadsAgainWhenReopenedAndWritesOnlyOnClick() async throws {
        defer { try? FileManager.default.removeItem(at: config) }
        let system = LinuxLoginItem(config: config)
        let bench = try Bench {
            $0.version = "0.3.0"
            $0.loginItem = system
        }
        defer { bench.end() }
        await bench.settings.show()
        let id = "general.login"
        #expect(await bench.settings.generalPage.contains(.toggle(id, false, side: .left)))
        await bench.take("general.login\t1")
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(await bench.settings.generalPage.contains(.toggle(id, true, side: .left)))
        try FileManager.default.removeItem(at: file)
        await bench.take("window.section\tgeneral")
        #expect(await bench.settings.generalPage.contains(.toggle(id, false, side: .left)))
        await bench.take("general.login\t1", "general.login\t0")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let dev = try Bench()
        defer { dev.end() }
        #expect(await !dev.settings.generalPage.contains { $0.id == id })
    }

    /// Root writes in a read-only folder, as in CI: whoever gets to write has the entry, whoever does not is told why.
    @Test func aReadOnlyFolderNeverPromisesWhatWasNotWritten() throws {
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o500])
        defer { try? FileManager.default.removeItem(at: config) }
        var item = LoginItem(system: LinuxLoginItem(config: config), preferredLanguages: ["pt"])
        item.setEnabled(true)
        let isWritten = FileManager.default.fileExists(atPath: file.path)
        #expect(item.status == (isWritten ? .on : .off))
        #expect(isWritten || item.detail.contains("permissão"))
    }

    /// A file where the folder should be stops the write for anyone, root too.
    @Test func aPathThatIsNotAFolderDoesNotPromiseStartup() throws {
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: config) }
        try Data().write(to: file.deletingLastPathComponent())
        var item = LoginItem(system: LinuxLoginItem(config: config), preferredLanguages: ["pt"])
        let promise = item.detail
        item.setEnabled(true)
        #expect(item.status == .off)
        #expect(item.detail != promise)
    }
}
