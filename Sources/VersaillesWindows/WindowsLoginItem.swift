import Foundation
import VersaillesRuntime
import WinSDK

struct WindowsLoginItem: LoginItemSystem {
    private let command: String
    private let run: [WCHAR]
    private let approval: [WCHAR]
    private let name = wideString("Versailles")

    static var installed: WindowsLoginItem? {
        guard let program = Bundle.main.executableURL, let folder = WindowsUpdateInstall.installedApp(),
              WindowsUpdateInstall.isSamePlace(folder, program.deletingLastPathComponent()) else { return nil }
        return WindowsLoginItem(program: program.path.replacingOccurrences(of: "/", with: "\\"))
    }

    init(program: String, root: String = #"Software\Microsoft\Windows\CurrentVersion"#) {
        command = "\"\(program)\" --quiet"
        run = wideString(root + "\\Run")
        approval = wideString(root + "\\Explorer\\StartupApproved\\Run")
    }

    func status() throws -> LoginItem.Status {
        var value = [WCHAR](repeating: 0, count: command.utf16.count + 1)
        var size = DWORD(value.count * MemoryLayout<WCHAR>.size)
        let read = RegGetValueW(HKEY_CURRENT_USER, run, name, DWORD(RRF_RT_REG_SZ), nil, &value, &size)
        if read == ERROR_FILE_NOT_FOUND || read == ERROR_MORE_DATA { return .off }
        guard read == ERROR_SUCCESS else { throw CocoaError(.fileReadUnknown) }
        guard String(decoding: value.prefix { $0 != 0 }, as: UTF16.self).caseInsensitiveCompare(command) == .orderedSame else { return .off }

        var flags = [BYTE](repeating: 0, count: 12)
        size = DWORD(flags.count)
        let result = RegGetValueW(HKEY_CURRENT_USER, approval, name, DWORD(RRF_RT_REG_BINARY), nil, &flags, &size)
        if result == ERROR_FILE_NOT_FOUND { return .on }
        guard result == ERROR_SUCCESS, size > 0 else { throw CocoaError(.fileReadUnknown) }
        return flags[0] == 2 || flags[0] == 6 ? .on : .off
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            let value = wideString(command)
            let result = RegSetKeyValueW(HKEY_CURRENT_USER, run, name, DWORD(REG_SZ), value, DWORD(value.count * MemoryLayout<WCHAR>.size))
            guard result == ERROR_SUCCESS else { throw CocoaError(.fileWriteNoPermission) }
        }
        // Task Manager keeps its veto even after Run is rewritten. Only an explicit enable may clear it.
        let result = RegDeleteKeyValueW(HKEY_CURRENT_USER, enabled ? approval : run, name)
        guard result == ERROR_SUCCESS || result == ERROR_FILE_NOT_FOUND else { throw CocoaError(.fileWriteNoPermission) }
    }
}
