import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime
@testable import VersaillesLinux

/// Report a problem, where the window itself asks for the folder and writes the file.
@Suite struct LinuxReportSettingsTests {
    /// A log apart from the person's, turned on, with one failure in it.
    private func bench(_ language: String = "pt-BR", save: @escaping @Sendable (Data) -> Bool? = { _ in nil }) async throws -> (Bench, FailureLogStore, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("relato-\(UUID().uuidString)", isDirectory: true)
        let log = FailureLogStore(directoryURL: folder, appVersion: "0.3.0")
        let bench = try Bench(languages: [language]) {
            $0.failureLog = log
            $0.saveReportFile = save
            $0.reportEnvironment = {
                FailureReportEnvironment(appVersion: "0.3.0", systemName: "Linux", systemVersion: "Exemplo 26.04", localeIdentifier: language, macModel: nil)
            }
        }
        try await log.setEnabled(true)
        bench.defaults.set(true, forKey: FailureLogStore.defaultsKey)
        try await log.record(area: .planner, code: "exemplo", message: "Exemplo")
        return (bench, log, folder)
    }

    private func said(_ bench: Bench) async -> [String] {
        await bench.settings.lines.compactMap { if case let .status(_, text) = $0 { text } else { nil } }
    }

    @Test(arguments: [("pt-BR", "1", "Arquivo salvo."), ("en-US", "1", "File saved."),
                      ("pt-BR", "0", "Não foi possível salvar o arquivo. Tente em outra pasta."),
                      ("en-US", "0", "The file could not be saved. Try another folder.")])
    func thePageSaysHowTheSavingEnded(_ language: String, _ result: String, _ text: String) async throws {
        let written = Asked()
        let (bench, _, folder) = try await bench(language) { written.note(String(decoding: $0, as: UTF8.self)); return nil }
        defer { bench.end(); try? FileManager.default.removeItem(at: folder) }
        await bench.settings.showReport()
        await bench.take("report.save\t")
        #expect(written.take().first?.contains("Exemplo_26.04") == true)
        #expect(await !said(bench).contains(text), "the person is still choosing the folder")
        await bench.take("saved.report\t\(result)")
        #expect(await said(bench).contains(text))
    }

    @Test(arguments: ["/home/ana maria/Documentos/contrato.pdf", "/home/ana maria/snap/firefox/common/perfil", "/run/user/1000/doc/a1b2/contrato.pdf",
                      "/home/ana maria/.var/app/org.exemplo.App/config/contrato.json", "file:///home/ana%20maria/contrato.pdf"])
    func noFolderOfThePersonIsInTheReport(_ place: String) {
        let kept = FailureReportRedaction.message("open failed at \(place) code 13", homeDirectories: ["/home/ana maria"])
        #expect(!kept.contains("ana") && !kept.contains("maria") && !kept.contains("contrato") && !kept.contains("firefox") && !kept.contains("a1b2"))
        #expect(kept.hasPrefix("open failed at"))
    }

    /// The window may take its time: the person has left the page.
    @Test func aFileSavedAfterThePageWasLeftSaysNothingElsewhere() async throws {
        let (bench, _, folder) = try await bench()
        defer { bench.end(); try? FileManager.default.removeItem(at: folder) }
        await bench.settings.showReport()
        await bench.take("report.save\t", "report.back\t", "saved.report\t1")
        #expect(await !said(bench).contains("Arquivo salvo."))
    }

    @Test func theLogIsOnTheComputerOnlyWhileItIsWanted() async throws {
        let (bench, log, folder) = try await bench()
        defer { bench.end(); try? FileManager.default.removeItem(at: folder) }
        let kept = try #require(await log.existingLogFileURLs().first)
        let mode = try #require(FileManager.default.attributesOfItem(atPath: kept.path)[.posixPermissions] as? Int)
        #expect(mode == 0o600, "nobody else of this computer reads it")
        await bench.settings.show()
        await bench.take("privacy.log\t0")
        #expect(await log.existingLogFileURLs().isEmpty)
    }
}
