import Foundation
import VersaillesRuntime

/// What the rule of the updates asks of the desktop.
@MainActor
enum UpdateHost {
    static func leave() { kill(getpid(), SIGTERM) }
    static func open(_ page: URL) { Task { try? await WindowsApplicationController().open(url: page) } }
    static func whenTheSystemLeaves(_ tell: @escaping @MainActor () -> Void) -> AnyObject? { nil }
}

/// The shared page has words for them. Here a new version comes in a package, and the app downloads none.
enum UpdateTransferError: Error, Equatable { case foreignAddress, refusedByServer, wrongSize, wrongDigest, brokenSignature, networkNotForThis }
