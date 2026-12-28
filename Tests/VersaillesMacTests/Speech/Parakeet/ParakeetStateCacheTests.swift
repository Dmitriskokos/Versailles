import CryptoKit
import Foundation
import Testing
@testable import VersaillesMac
import VersaillesCore

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var hashes = 0
    private var failWithCancellation = false
    var count: Int { lock.lock(); defer { lock.unlock() }; return hashes }
    func cancelNextReads() { lock.lock(); failWithCancellation = true; lock.unlock() }
    func record() throws {
        lock.lock(); defer { lock.unlock() }
        hashes += 1
        if failWithCancellation { throw CancellationError() }
    }
}

@Suite("Parakeet state caching (A2/N6)", .serialized)
struct ParakeetStateCacheTests {
    private struct Fixture {
        let root: URL
        let file: URL
        let calls: Calls
        let manager: ParakeetModelManager
        let content: Data
    }

    private func makeFixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = root.appendingPathComponent("model")
        try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
        let content = Data((0..<1_024).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        let file = model.appendingPathComponent("a.bin")
        try content.write(to: file)
        let digest = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
        let calls = Calls()
        let manager = ParakeetModelManager(
            modelDirectory: model, files: [ParakeetModelFile(path: "a.bin", size: Int64(content.count), sha256: digest)]
        ) { file, url, manager in
            try calls.record()
            try ParakeetIntegrity.verify(file: file, at: url, fileManager: manager)
        }
        return Fixture(root: root, file: file, calls: calls, manager: manager, content: content)
    }

    /// What makes a repeated read cheap, shown without timing it: it neither hashes the file nor opens it.
    @Test func repeatedReadsHashOnlyOnceAndNeverOpenTheFile() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        #expect(await f.manager.state == .ready)
        // Size, modification time and inode stay as they were; only reading the content would fail now.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: f.file.path)
        for _ in 0..<200 { #expect(await f.manager.state == .ready) }
        #expect(f.calls.count == 1)
    }

    @Test func modifiedContentWithNewMtimeIsRehashedAndRejected() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        #expect(await f.manager.state == .ready)
        var tampered = f.content
        tampered[10] ^= 0xFF
        try tampered.write(to: f.file)  // same size, new inode/mtime
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: f.file.path)
        #expect(await f.manager.state == .notDownloaded)
        #expect(f.calls.count == 2)
    }

    @Test func touchOnlyRehashesOnceAndStaysReady() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        #expect(await f.manager.state == .ready)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: f.file.path)
        #expect(await f.manager.state == .ready)
        #expect(await f.manager.state == .ready)
        #expect(f.calls.count == 2)
    }

    @Test func truncationAndDeletionAreDetectedWithoutHashing() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        #expect(await f.manager.state == .ready)
        try f.content.prefix(100).write(to: f.file)
        #expect(await f.manager.state == .notDownloaded)
        try FileManager.default.removeItem(at: f.file)
        #expect(await f.manager.state == .notDownloaded)
    }

    @Test func removeInvalidatesTheCache() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        #expect(await f.manager.state == .ready)
        try await f.manager.remove()
        #expect(await f.manager.state == .notDownloaded)
        try FileManager.default.createDirectory(at: f.manager.modelDirectory, withIntermediateDirectories: true)
        try f.content.write(to: f.file)
        #expect(await f.manager.state == .ready)
        #expect(f.calls.count == 2)
    }

    @Test func cancelledReadNeverWritesNotDownloaded() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        #expect(await f.manager.state == .ready)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: f.file.path)
        f.calls.cancelNextReads()
        // The plain getter keeps the last known state...
        #expect(await f.manager.state == .ready)
        // ...and the throwing reader surfaces the cancellation, without touching the stored state.
        await #expect(throws: CancellationError.self) { _ = try await f.manager.refreshedState() }
        #expect(await f.manager.state == .ready)
    }
}
