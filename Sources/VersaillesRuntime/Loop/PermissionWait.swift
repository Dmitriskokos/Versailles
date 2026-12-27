import Foundation
import VersaillesCore
import VersaillesPlatform

/// macOS asks before an application first touches Desktop, Documents or Downloads, and the call that opens something there
/// does not come back until the person answers. Nothing of ours reads the folder first: the system's opener does.
enum PermissionWait {
    /// Far longer than opening takes.
    static let patience: Duration = .seconds(2)

    /// The protected folder `action` opens something in, by the name the system shows; nil for any other action, and off the Mac.
    static func folder(of action: Action, on system: HostSystem, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        guard system == .mac, case let .openURL(url) = action, url.isFileURL else { return nil }
        // The words of the path only: asking the file system about it would be the very thing that is waited for.
        let path = url.standardized.pathComponents, base = home.standardized.pathComponents
        guard path.count > base.count, path.starts(with: base) else { return nil }
        switch path[base.count].lowercased() {
        case "desktop": return appText("Mesa", "Desktop")
        case "documents": return appText("Documentos", "Documents")
        case "downloads": return "Downloads"
        default: return nil
        }
    }

    static func notice(folder: String) -> String {
        appText("Parece que o macOS está pedindo permissão para a pasta \(folder). Responda para eu continuar.",
                "macOS seems to be asking for permission to the \(folder) folder. Answer it and I will go on.")
    }
}
