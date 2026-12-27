import Foundation
import VersaillesCore

package enum QuebraGalhoAPI {
    package static let host = "api.quebragalho.dev"
    package static let userAgent = "versailles/" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? version(beside: Bundle.main.executableURL) ?? "dev")
    fileprivate static let rejection = "QuebraGalho: reconnect"

    /// Where the app has no Info.plist, its version is in a file beside the program.
    package static func version(beside program: URL?) -> String? {
        guard let file = program?.deletingLastPathComponent().appendingPathComponent("version.txt"),
              let text = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-+".contains($0)) }) else { return nil }
        return text
    }

    package static func rejected(_ error: any Error) -> Bool {
        guard case .http(401, rejection)? = error as? VersaillesError else { return false }
        return true
    }
}

enum ProviderRefusal {
    static func explaining(_ error: any Error, from url: URL) -> any Error {
        if url.host?.lowercased() == QuebraGalhoAPI.host, case .http(401, _)? = error as? VersaillesError {
            return VersaillesError.http(status: 401, bodyPreview: QuebraGalhoAPI.rejection)
        }
        return OpenCodeRefusal.explaining(error, from: url)
    }
}
