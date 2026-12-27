/// Why a new version does not get in.
public enum UpdateRefusal: Error, Equatable {
    case unreadable
    case brokenSignature
    case otherApp
    case otherTeam
    /// Not signed for distribution, or not approved by Apple.
    case notApproved
    /// macOS would take it for another app and ask for every permission again.
    case losesPermissions
    case wrongVersion
    case needsNewerSystem
    /// The name is not the one of this version, or the version is not newer.
    case wrongName
    /// The file that came is not the size that was promised.
    case wrongSize
    /// The file that came is not the digest that was promised.
    case wrongDigest
    /// The folder of the update was swapped for a shortcut.
    case swappedFolder
    /// The installer could not be started.
    case installerDidNotStart
    /// The old copy could not be put back.
    case swapFailed
    /// Another program is putting something in: it may be asked for again.
    case busy
    /// The system did not put it in, and nothing changed: it may be asked for again.
    case notInstalled
    /// It was put in and did not start, and the old one is back.
    case putBack

    /// The version that was brought is as good as before.
    public var mayBeTriedAgain: Bool { self == .busy || self == .notInstalled }
}
