import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// "volume em 50" by the app's own session, over a sound server with outputs made here. Only `scripts/linux-sound-test.sh` turns it
/// on, with a server of its own: these change the output the person chose.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VERSAILLES_SOUND_SERVER_TEST"] != nil), .serialized, .timeLimit(.minutes(1)))
struct VolumeOnASoundServerTests {
    @Test func theNumberSaidGoesToHeadphonesAndTakesTheMuteOff() async throws {
        let speakers = try load("speakers"), phones = try load("phones", "sink_properties=device.form_factor=headphone")
        let bench = try Bench()
        defer { bench.end() }
        let overlay = FakeOverlay()
        let assembly = WindowsSessionAssembly(overlay: overlay, secrets: bench.secrets, transport: MockHTTPTransport(), configurationStore: bench.store)
        assembly.voiceModels = bench.voice
        assembly.test = .init(observer: EditorInFront())
        await assembly.setSilentMode(true)
        await assembly.start()
        let sound = SystemSoundOutput()
        let noControl = appText("Essa saída não tem controle de volume.", "This output has no volume control.")

        func ask(_ said: String, on output: String, muted: Bool, expecting percent: Int) async throws {
            try await choose(output)
            _ = try run("set-sink-volume", output, "50%")
            _ = try run("set-sink-mute", output, muted ? "1" : "0")
            let before = try state(of: output)
            await assembly.submitText(said)
            let after = try state(of: output)
            print("\(said) on \(output): \(before) -> \(after)")
            #expect(after.contains(" \(percent)%") && after.hasSuffix("Mute: no"), "\(said) on \(output): \(after)")
        }
        try await ask("volume em 30", on: "speakers", muted: false, expecting: 30)
        try await ask("aumenta o volume para 80", on: "speakers", muted: false, expecting: 80)
        try await ask("volume em 30", on: "speakers", muted: true, expecting: 30)
        #expect(sound.outputToLower() == "speakers")
        try await ask("volume em 40", on: "phones", muted: false, expecting: 40)
        #expect(sound.outputToLower() == nil, "listening leaves headphones alone")
        try await ask("volume em 60", on: "phones", muted: true, expecting: 60)
        _ = try run("set-sink-mute", "phones", "1")
        #expect(sound.currentOutput() == "phones" && sound.isMuted("phones"))
        #expect(sound.outputToLower() == nil)
        #expect(!overlay.recordedStates().compactMap(\.detail).contains(noControl))

        _ = try run("unload-module", phones)
        _ = try run("unload-module", speakers)
        for _ in 0..<50 where sound.outputToLower() != nil && sound.currentOutput() != nil { try await Task.sleep(for: .milliseconds(100)) }
        print("with no output the server says: \((try? run("get-default-sink")) ?? "nothing")")
        #expect(sound.currentOutput() == nil)
        await assembly.submitText("volume em 30")
        #expect(overlay.recordedStates().compactMap(\.detail).contains(noControl))
        await assembly.stop()
    }

    /// A question takes the volume to zero so that a "sim" can count: what goes on playing there is no sound any more.
    @Test func whatPlaysOnASilentOutputIsNotHeard() async throws {
        // Outputs of a device, as the sound server tells them apart: without one behind it, zero says nothing (next test).
        let modules = [try load("quiet", Self.device), try load("other", Self.device)], player = Process(), second = Process()
        defer {
            // Asked to end, `pacat` first plays what it has, which here has no end.
            for process in [player, second] where process.isRunning { kill(process.processIdentifier, SIGKILL) }
            for id in modules { _ = try? run("unload-module", id) }
        }
        func isHeard(_ expected: Bool) async throws -> Bool {
            for _ in 0..<50 where CoreAudioPlaybackProbe.anotherProcessIsAudible() != expected { try await Task.sleep(for: .milliseconds(100)) }
            return CoreAudioPlaybackProbe.anotherProcessIsAudible() == expected
        }
        #expect(try await isHeard(false))
        for (process, output) in [(player, "quiet"), (second, "other")] {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pacat")
            process.arguments = ["--playback", "--device=\(output)", "/dev/zero"]
            (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        }
        try player.run()
        #expect(try await isHeard(true))
        for (volume, isHeardThen) in [(["set-sink-volume", "quiet", "0%"], false), (["set-sink-mute", "quiet", "1"], false), (["set-sink-volume", "quiet", "1%"], true)] {
            _ = try run(volume)
            #expect(try await isHeard(isHeardThen), "\(volume)")
            #expect(CoreAudioPlaybackProbe.anotherProcessIsPlaying() == true, "it plays all the same")
            // As somebody who turns it up again under the question.
            _ = try run("set-sink-volume", "quiet", "50%")
            _ = try run("set-sink-mute", "quiet", "0")
            #expect(try await isHeard(true))
        }
        // The volume of the program alone, with the output up.
        let stream = try #require(try run("list", "short", "sink-inputs").split(whereSeparator: \.isWhitespace).first.map(String.init))
        _ = try run("set-sink-input-volume", stream, "0%")
        #expect(try await isHeard(false))
        _ = try run("set-sink-input-volume", stream, "50%")
        #expect(try await isHeard(true))
        // Another output that is not muted is heard, whatever this one is.
        _ = try run("set-sink-mute", "quiet", "1")
        #expect(try await isHeard(false))
        try second.run()
        #expect(try await isHeard(true))
    }

    /// An output with no device behind it, as the ones programs make, may feed another one: what plays there counts.
    @Test func zeroOnAnOutputWithNoDeviceCounts() async throws {
        let module = try load("virtual"), player = try playing(on: "virtual")
        defer {
            kill(player.processIdentifier, SIGKILL)
            _ = try? run("unload-module", module)
        }
        #expect(try await plays(CoreAudioPlaybackProbe.anotherProcessIsAudible, true))
        for silenced in [["set-sink-volume", "virtual", "0%"], ["set-sink-mute", "virtual", "1"]] {
            _ = try run(silenced)
            try await Task.sleep(for: .milliseconds(300))
            #expect(CoreAudioPlaybackProbe.anotherProcessIsAudible() == true, "\(silenced)")
        }
    }

    /// What an output says it is does not silence it: loudspeakers say they are headphones too. Who said the words decides.
    @Test(arguments: ["headphone", "headset", "hands-free", "speaker"])
    func whatAnOutputSaysItIsDoesNotSilenceIt(_ shape: String) async throws {
        let module = try load("shaped", "\(Self.device) device.form_factor=\(shape)"), player = try playing(on: "shaped")
        defer {
            kill(player.processIdentifier, SIGKILL)
            _ = try? run("unload-module", module)
        }
        #expect(try await plays(CoreAudioPlaybackProbe.anotherProcessIsAudible, true))
    }

    private static let device = "sink_properties=device.api=alsa"

    private func playing(on output: String) throws -> Process {
        let player = Process()
        player.executableURL = URL(fileURLWithPath: "/usr/bin/pacat")
        player.arguments = ["--playback", "--device=\(output)", "/dev/zero"]
        (player.standardOutput, player.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        try player.run()
        return player
    }

    private func plays(_ said: () -> Bool?, _ expected: Bool) async throws -> Bool {
        for _ in 0..<50 where said() != expected { try await Task.sleep(for: .milliseconds(100)) }
        return said() == expected
    }

    private func load(_ name: String, _ more: String...) throws -> String {
        try run(["load-module", "module-null-sink", "sink_name=\(name)"] + more)
    }

    private func choose(_ output: String) async throws {
        _ = try run("set-default-sink", output)
        for _ in 0..<50 where try run("get-default-sink") != output { try await Task.sleep(for: .milliseconds(100)) }
    }

    private func state(of output: String) throws -> String {
        try run("get-sink-volume", output).split(separator: "\n")[0] + " | " + run("get-sink-mute", output)
    }

    private func run(_ arguments: String...) throws -> String { try run(arguments) }

    private func run(_ arguments: [String]) throws -> String {
        let program = Process(), output = Pipe()
        program.executableURL = URL(fileURLWithPath: "/usr/bin/pactl")
        program.arguments = arguments
        program.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C"]) { $1 }
        program.standardOutput = output
        try program.run()
        let said = output.fileHandleForReading.readDataToEndOfFile()
        program.waitUntilExit()
        guard program.terminationStatus == 0 else { throw VersaillesError.system(operation: "pactl", code: program.terminationStatus) }
        return String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
