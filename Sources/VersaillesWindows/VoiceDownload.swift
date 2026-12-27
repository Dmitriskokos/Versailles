import CWinNative
import Foundation
import VersaillesProviders

extension WindowsVoiceModels {
    /// The original Windows 10 installer target has neither curl nor tar.
    static func resume(_ file: WindowsVoiceModel.File, at part: URL, tick: @escaping @Sendable () async -> Void) async throws {
        guard let url = URL(string: file.url), url.scheme == "https" else { throw Failure.download }
        if !FileManager.default.fileExists(atPath: part.path) {
            try Data().write(to: part, options: .withoutOverwriting)
        }
        let handle = try FileHandle(forWritingTo: part)
        defer { try? handle.close() }
        let offset = try handle.seekToEnd()
        let headers = offset == 0 ? [:] : ["Range": "bytes=\(offset)-"]
        let request = HTTPRequest(url: url, headers: headers)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await WindowsHTTPSession().download(request, redirects: .validate { _, target in
                    guard target.scheme == "https" else { throw Failure.download }
                }, headers: { response in
                    if response.statusCode == 200 {
                        // The server ignored Range and started over.
                        try handle.truncate(atOffset: 0)
                        try handle.seek(toOffset: 0)
                    } else {
                        let range = response.headers.first { $0.key.lowercased() == "content-range" }?.value
                        guard response.statusCode == 206,
                              range == "bytes \(offset)-\(file.bytes - 1)/\(file.bytes)" else { throw Failure.download }
                    }
                }, chunk: { data in
                    guard try handle.offset() + UInt64(data.count) <= UInt64(file.bytes) else { throw Failure.download }
                    try handle.write(contentsOf: data)
                })
            }
            group.addTask {
                let limit = ContinuousClock.now + .seconds(3600)
                while ContinuousClock.now < limit {
                    try await Task.sleep(for: .milliseconds(300))
                    await tick()
                }
                throw Failure.download
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
    }

    /// Takes out whatever an earlier version left under this name: a file, a
    /// link (the link itself; what it points at is never touched) or a folder.
    /// A file the engine still holds open cannot come out and says so.
    static func replace(at url: URL) throws {
        let files = FileManager.default
        guard (try? files.destinationOfSymbolicLink(atPath: url.path)) != nil
            || files.fileExists(atPath: url.path) else { return }
        do {
            try files.removeItem(at: url)
        } catch {
            throw Failure.inUse
        }
    }

    @concurrent static func installEngine(_ packed: URL, in folder: URL) async throws {
        let files = FileManager.default
        let staging = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let unpacked = versailles_win_unpack_voice(packed.path, staging.path, WindowsVoiceModel.engineFolder)
        try Task.checkCancellation()
        guard unpacked == 1, WindowsVoiceModel.engineParts.allSatisfy({
            sha256(staging.appendingPathComponent($0)) == $1
        }) else { throw Failure.engine }
        for (name, digest) in WindowsVoiceModel.engineParts {
            let final = folder.appendingPathComponent(name)
            if sha256(final) != digest {
                try replace(at: final)
                do {
                    try files.moveItem(at: staging.appendingPathComponent(name), to: final)
                } catch {
                    throw Failure.inUse
                }
            }
        }
    }
}
