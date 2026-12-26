import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

// The tests of the voice that Settings and the welcome offer.
extension WindowsSessionAssembly {
    /// For the test in Settings: how loud the microphone hears, for a minute at most. Nothing of it is kept.
    func beginMicrophoneTest(
        with microphone: any AudioInput & AnyObject = WindowsAudioInput(), onLevel: @escaping @Sendable (Int) -> Void,
        onEnded: @escaping @Sendable (Bool) -> Void
    ) async -> MicrophoneTestStartResult {
        guard voiceSession.testBegins(with: microphone) else { return .failed }
        let capture = MicrophoneTestCapture(input: microphone)
        do {
            // Whoever locks the screen, or gives the test up, closes the microphone, and that ends the capture: until then nobody
            // but this closure holds it.
            try await capture.start(onLevel: onLevel) { [voiceSession, capture] failed in
                withExtendedLifetime(capture) { voiceSession.testEnded(microphone) }
                onEnded(failed)
            }
        } catch {
            voiceSession.testEnded(microphone)
            return .failed
        }
        // It may have been closed before it opened.
        guard voiceSession.isTest(microphone) else {
            await capture.stop()
            return .failed
        }
        return .started
    }

    /// Without a voice on this computer nobody waits for the name.
    func wakeTestSnapshot() -> WindowsWakeTestSnapshot { .init(unavailability: voiceModels.inUse == nil ? .speechModelNotInstalled : nil) }

    func stopMicrophoneTest() async { await voiceSession.takeTest()?.stop() }
}
