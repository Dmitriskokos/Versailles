import CWinNative
import Foundation
import Testing
@testable import VersaillesWindows

@Suite(.timeLimit(.minutes(1))) struct VoiceArchiveTests {
    // Tiny ustar archives compressed with bzip2. Each DLL holds its own name. Only the third entry varies.
    private let good = "QlpoOTFBWSZTWbE/E+IAAOV/gcuAIIBAA/+AAAIUAH7n38AAQQgIMADYBgAaNDRhGTQaNNAYYAGjQ0YRk0GjTQGCKk0I9TT0ptRkHqepkeptT0TJ6nIwm6EGJGKUgJw4VxyeDIaq/ObrdYBAGA8W94nYteKTcmlm5Pu4POUIY5sDBud8FfFgK4YVUq7P15PxayaN1ZU+TEdv1UcqGje7XVZCz5HFqeiROr0fR9WkobgxPZ6mTFzZJIrAsK3PSZ3aQm1OQSTFdz2O5zEimrbEuTJNZBsS88GLJlL+76Td7abGTaaNA0pBgXo/4u5IpwoSFififEA="
    private let escape = "QlpoOTFBWSZTWRPJzCYAAMv/gcuAIIBAA/+AAAIVBH7n38AAQQgIMADRgwBpoaNGIyAaADQwSSmUNGnpBk0DRtIGgaASknpT0NTyTQAaaA0BkxLTjBfhk4c5DwEPpa5UqUT6qoLEpUAwJkRNxEvJyIQLh5AuPlZwK7pmbydjiqFbrkSWpMJKyzo9JPvIEc48ko0M2AqTkQeWyEk9RlU0s3ILDJBiWg0uS03G8aSEkodLKi49CnweEzhIDiTGJgNCJaRCcLBKS/A8gKEsFv0B7QnYQCopFHj334uimlKBRZiJilCg4GDDggn8XckU4UJATycwmA=="
    private let oversized = "QlpoOTFBWSZTWb4JDfIAAOV/gcuAIIBAA/+AAAIUAH7n38AAQQgIMADYBgAaNDRhGTQaNNAYYAGjQ0YRk0GjTQGCKkyKe0TRpMIaep6jJtTEyep8mFzmQYkYpIBNm2qOTuZpbvruZVtYBAGA4vBxO5qcUucmTe5Pu4POcIcujAwdbugr5sBXDCmQF8Bt/X5cdTY0a6ilrYtcHRxlUUMNjU2U2fQ8ml6pE7PV3voyKG8OR6vYyYvRmkyoC0qemdx4ZBc0vMJpxW97ng+xIp5aImtOaVkG1OBqYs2c/7xnc7XSWM3SZtAySDA4I/4u5IpwoSF8Ehvk"

    @Test func onlyTheTwoLibrariesAreUnpackedAndTheWholeArchiveMustBeSound() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("Voz São \(UUID())", isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let folder = root.appendingPathComponent("out", isDirectory: true)
        let part = root.appendingPathComponent("engine.tar.bz2.part")
        let archive = try #require(Data(base64Encoded: good))
        var corrupt = archive
        corrupt[10] ^= 1
        let invalid = [Data(archive.dropLast()), corrupt, Data("other".utf8),
                       try #require(Data(base64Encoded: escape)), try #require(Data(base64Encoded: oversized))]
        for data in invalid + [archive] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: part)
            let ok = versailles_win_unpack_voice(part.path, folder.path, WindowsVoiceModel.engineFolder)
            #expect(ok == (data == archive ? 1 : 0))
            #expect(!files.fileExists(atPath: root.appendingPathComponent("outside").path))
            if data == archive {
                #expect(try files.contentsOfDirectory(atPath: folder.path).sorted() == WindowsVoiceModel.engineParts.keys.sorted())
                for name in WindowsVoiceModel.engineParts.keys {
                    #expect(try Data(contentsOf: folder.appendingPathComponent(name)) == Data(name.utf8))
                }
            }
            try files.removeItem(at: folder)
        }
    }

    @Test func librariesWithTheRightNamesButWrongHashesAreNeverInstalled() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let part = root.appendingPathComponent("engine.tar.bz2.part")
        try #require(Data(base64Encoded: good)).write(to: part)
        await #expect(throws: WindowsVoiceModels.Failure.engine) {
            try await WindowsVoiceModels.installEngine(part, in: root)
        }
        #expect(try files.contentsOfDirectory(atPath: root.path) == [part.lastPathComponent])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"
                   || ProcessInfo.processInfo.environment["VERSAILLES_VOICE_DOWNLOAD_TEST"] != nil))
    func installsThePinnedEngineFromAnInterruptedDownload() async throws {
        let files = FileManager.default
        let name = "voz-\(UUID())"
        let root = files.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        defer {
            try? files.removeItem(at: root)
            UserDefaults.standard.removePersistentDomain(forName: name)
        }
        let model = WindowsVoiceModel(id: "engine", name: "Engine", folderName: "São Paulo", files: [])
        let models = WindowsVoiceModels(root: root, settings: name, models: [model])
        let folder = try #require(models.folder(of: model))
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appendingPathComponent(WindowsVoiceModel.engine.name + ".part")
        try Data("BZh9".utf8).write(to: part)
        await models.perform(.download(model.id))
        await models.job?.value
        #expect(await models.phase == .idle)
        #expect(WindowsVoiceModels.hasValidFiles(of: model, in: folder))
        #expect(try files.contentsOfDirectory(atPath: folder.path).sorted() == WindowsVoiceModel.engineParts.keys.sorted())
    }
}
