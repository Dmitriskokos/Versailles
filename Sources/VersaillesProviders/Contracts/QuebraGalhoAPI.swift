import Foundation
import VersaillesCore

package enum QuebraGalhoAPI {
    package static let host = "api.quebragalho.dev"
    package static let userAgent = "versailles/" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
    fileprivate static let rejection = "QuebraGalho: reconnect"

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
