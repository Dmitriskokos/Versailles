import CWinNative
import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
@testable import VersaillesLinux

/// Who said the words, by the capture as the app has it, over a sound server with a room made here: the microphone hears what
/// is in "air", where "box" and "other" sound and "phones" does not. Only `scripts/linux-sound-test.sh` turns it on.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VERSAILLES_SOUND_SERVER_TEST"] != nil), .serialized, .timeLimit(.minutes(2)))
struct OwnSoundOnASoundServerTests {
    /// `usual` plays for some seconds, and then a voice comes from `voice`: "air" is somebody in the room. `isProof`: the
    /// sound shows that somebody there said it. `changes`: the usual output becomes another one for the ears, muted, after it.
    @Test(arguments: [(usual: "box", voice: "air", phonesSound: false, changes: false, isProof: true),
                      (usual: "box", voice: "other", phonesSound: false, changes: false, isProof: false),
                      (usual: "phones", voice: "air", phonesSound: false, changes: false, isProof: true),
                      (usual: "phones", voice: "air", phonesSound: false, changes: true, isProof: false),
                      (usual: "phones", voice: "phones", phonesSound: true, changes: false, isProof: false)])
    func whoSaidIt(usual: String, voice: String, phonesSound: Bool, changes: Bool, isProof: Bool) async throws {
        // What goes from an output to the air is the room, and not one more sound of the computer.
        func reaches(_ output: String) throws -> String {
            try pactl("load-module", "module-loopback", "source=\(output).monitor", "sink=air", "latency_msec=30", "source_dont_move=true",
                      "sink_dont_move=true", "sink_input_properties=media.role=event")
        }
        var modules = [try load("air", "speaker"), try load("box", "speaker"), try load("other", "speaker"), try load("phones", "headphone")]
        modules.append(try pactl("load-module", "module-remap-source", "master=air.monitor", "source_name=mic"))
        modules += try (["box", "other"] + (phonesSound ? ["phones"] : [])).map(reaches)
        var players: [Process] = []
        defer {
            for player in players where player.isRunning { kill(player.processIdentifier, SIGKILL) }
            for id in modules.reversed() { _ = try? pactl("unload-module", id) }
        }
        _ = try pactl("set-default-sink", usual)
        _ = try pactl("set-default-source", "mic")
        let music = try file("music", seconds: 30) { FakeMusicMac.music($0) }
        let spoken = try file("voice", seconds: 1.5) { FakeMusicMac.music($0 + 9_000_000) * abs(sin(Float($0) / 2_000)) }
        defer { for file in [music, spoken] { try? FileManager.default.removeItem(atPath: file) } }
        func play(_ file: String, on output: String, role: String? = nil) throws {
            let player = Process()
            player.executableURL = URL(fileURLWithPath: "/usr/bin/pacat")
            player.arguments = ["--playback", "--raw", "--format=s16le", "--rate=16000", "--channels=1", "--device=\(output)"]
                + (role.map { ["--property=media.role=\($0)"] } ?? []) + [file]
            (player.standardOutput, player.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
            try player.run()
            players.append(player)
        }

        let input = WindowsAudioInput()
        let stream = try await input.start(AudioInputConfiguration(voiceProcessing: false))
        let reading = Task { for try await _ in stream {} }
        defer { reading.cancel() }
        try play(music, on: usual)
        try await Task.sleep(for: .seconds(5))
        let start = WindowsAudioInput.hostTimeNanos()
        // Somebody in the room is no sound of the computer.
        // The word begins as the voice does: what was heard before it is what tells.
        try play(spoken, on: voice, role: voice == "air" ? "event" : nil)
        try await Task.sleep(for: .seconds(2))
        if changes {
            modules.append(try load("ears", "headphone"))
            _ = try pactl("set-sink-mute", "ears", "1")
            _ = try pactl("set-sink-mute", usual, "1")
            _ = try pactl("set-default-sink", "ears")
            try await Task.sleep(for: .seconds(1))
        }
        // Over a loudspeaker the reader writes nothing, as of some pieces of a film: one word read as another would leave it in doubt
        // whenever the canceller does not tell by itself, as on a busy computer.
        let text = usual == "box" && voice == "air" ? "" : "abre janela"
        let read: ParakeetHearing = { _ in ParakeetReading(text: text, wordMarks: text.isEmpty ? [] : [48_000, 52_000, 56_000]) }
        let who = await RoomMicrophone.shared.whoSaid("sim", at: [start + 150_000_000, start + 650_000_000], read: read)
        await input.stop()
        #expect(isProof ? who == .room : who != .room && who != .silence, "\(String(describing: who))")
    }

    private func load(_ name: String, _ shape: String) throws -> String {
        try pactl("load-module", "module-null-sink", "sink_name=\(name)", "sink_properties=device.api=alsa device.form_factor=\(shape)")
    }

    private func file(_ name: String, seconds: Double, _ sample: (Int) -> Float) throws -> String {
        let path = NSTemporaryDirectory() + "versailles-\(name)-\(ProcessInfo.processInfo.processIdentifier).raw"
        let samples = (0..<Int(seconds * 16_000)).map { Int16(sample($0) * 32_767) }
        try samples.withUnsafeBytes { Data($0) }.write(to: URL(fileURLWithPath: path))
        return path
    }
}

private func pactl(_ arguments: String...) throws -> String {
    let program = Process(), output = Pipe()
    program.executableURL = URL(fileURLWithPath: "/usr/bin/pactl")
    program.arguments = arguments
    program.standardOutput = output
    try program.run()
    let said = output.fileHandleForReading.readDataToEndOfFile()
    program.waitUntilExit()
    guard program.terminationStatus == 0 else { throw VersaillesError.system(operation: "pactl", code: program.terminationStatus) }
    return String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
