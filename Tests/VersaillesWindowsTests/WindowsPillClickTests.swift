import Testing
import WinSDK
@testable import VersaillesWindows

extension WindowsPillTests {
    /// The line under a question can widen the pill, and "Cancel" then lands where "Confirm" was. The pill is drawn by
    /// the clock of the computer, so this one waits on it.
    @Test(.timeLimit(.minutes(1))) @MainActor func neitherButtonAnswersWhileTheyMove() async throws {
        let host = WindowsUIHost(languages: ["pt-BR"])
        defer { host.stop() }
        let pill = try #require(ownWindow("VersaillesPill"))
        /// The buttons of the question that a press reaches anywhere on the window of the pill: 2 is yes, 3 is no.
        func reached() -> Set<Int32> {
            var area = RECT()
            GetClientRect(pill, &area)
            var found: Set<Int32> = []
            for y in stride(from: Int32(0), to: area.bottom, by: 8) {
                for x in stride(from: Int32(0), to: area.right, by: 8) { found.insert(host.pillButton(atX: x, y: y)) }
            }
            return found.subtracting([0])
        }
        func after(_ milliseconds: Int) async throws -> Set<Int32> {
            try await Task.sleep(for: .milliseconds(milliseconds))
            return reached()
        }
        let hint = "Ouvi. Para confirmar, diga “sim” ou aperte o atalho e diga de novo"

        host.overlayConfirm(requestID: "1", summary: "Enviar?", risk: "", timeoutSeconds: 30)
        #expect(try await after(1500) == [2, 3], "both, once they could be read")
        host.overlayConfirmHint(hint)
        #expect(try await after(300) == [], "the pill got wider under the pointer")
        #expect(try await after(1200) == [2, 3], "both again, where they stopped")
        host.overlayConfirmHint(hint)
        #expect(try await after(300) == [2, 3], "nothing moved, so nothing waits")
    }
}
