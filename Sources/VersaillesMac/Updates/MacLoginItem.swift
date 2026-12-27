import AppKit
import ServiceManagement
import VersaillesRuntime

public struct MacLoginItem: LoginItemSystem {
    static var installed: MacLoginItem? {
        Bundle.main.bundleURL.pathExtension == "app" && !AppLocation.mustMove() ? MacLoginItem() : nil
    }

    public static func launchedAtLogin(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// Before the first registration macOS may answer `.notFound` for this very app: that is `off`, not `unavailable`.
    /// The row only goes away when `installed` is nil (the app is not in an app bundle in its final place).
    static func status(_ raw: SMAppService.Status) -> LoginItem.Status {
        switch raw {
        case .enabled: .on
        case .requiresApproval: .requiresApproval
        case .notRegistered, .notFound: .off
        @unknown default: .unavailable
        }
    }

    public func status() -> LoginItem.Status { Self.status(SMAppService.mainApp.status) }

    public func setEnabled(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
    }

    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
