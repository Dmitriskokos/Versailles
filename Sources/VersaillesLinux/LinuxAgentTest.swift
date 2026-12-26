import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

// The tests of the voice that Settings and the welcome offer.
extension WindowsSessionAssembly {
    /// For the test in Settings: five seconds of the microphone, kept only until they are read.
    func hearMicrophone(with microphone: any AudioInput = WindowsAudioInput()) async -> (level: Float, words: String?)? {
        guard voiceSession.testBegins(with: microphone) else { return nil }
        let end = Task {
            try? await Task.sleep(for: .seconds(5))
            await microphone.stop()
        }
        defer { end.cancel() }
        var heard: [AudioChunk] = []
        do {
            let sound = try await microphone.start(AudioInputConfiguration(voiceProcessing: false))
            // The screen may lock while it opens.
            if voiceSession.isAway { await microphone.stop() }
            for try await chunk in sound { heard.append(chunk) }
        } catch {
            _ = voiceSession.testEnded()
            return nil
        }
        guard voiceSession.testEnded(), let loudest = heard.map({ ChunkRMSLevel.level(of: $0) }).max() else { return nil }
        let words = try? await parakeetInUse()?.words(in: heard)
        return (loudest, words.flatMap { $0.isEmpty ? nil : $0 })
    }
}
