import Foundation
import Testing
import VersaillesRuntime
@testable import VersaillesWindows
import WinSDK

struct WindowsLoginItemTests {
    @Test func generalFollowsTaskManagerAndReenablesTheInstalledCommand() async throws {
        let root = "Software\\Versailles-Test-\(UUID().uuidString)"
        defer { RegDeleteTreeW(HKEY_CURRENT_USER, wideString(root)) }
        let system = WindowsLoginItem(program: #"C:\Apps With Spaces\Versailles.exe"#, root: root)
        let bench = try Bench {
            $0.version = "0.3.0"
            $0.loginItem = system
        }
        defer { bench.end() }
        await bench.settings.show()
        let id = "general.login"
        #expect(await bench.settings.generalPage.contains(.toggle(id, false, side: .left)))
        await bench.take("general.login\t1")
        let name = wideString("Versailles")
        var size = DWORD(512), buffer = [WCHAR](repeating: 0, count: 256)
        try #require(RegGetValueW(HKEY_CURRENT_USER, wideString(root + "\\Run"), name, DWORD(RRF_RT_REG_SZ),
                                  nil, &buffer, &size) == ERROR_SUCCESS)
        #expect(String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self) == #""C:\Apps With Spaces\Versailles.exe" --quiet"#)
        let disabled: [BYTE] = [3] + Array(repeating: 0, count: 11)
        let key = wideString(root + "\\Explorer\\StartupApproved\\Run")
        try #require(RegSetKeyValueW(HKEY_CURRENT_USER, key, name, DWORD(REG_BINARY), disabled, 12) == ERROR_SUCCESS)
        await bench.take("window.section\tgeneral")
        #expect(await bench.settings.generalPage.contains(.toggle(id, false, side: .left)))
        await bench.take("general.login\t1")
        #expect(await bench.settings.generalPage.contains(.toggle(id, true, side: .left)))
        #expect(RegGetValueW(HKEY_CURRENT_USER, key, name, DWORD(RRF_RT_REG_BINARY), nil, nil, &size) == ERROR_FILE_NOT_FOUND)
        await bench.take("general.login\t0")
        #expect(try system.status() == .off)
    }
}
