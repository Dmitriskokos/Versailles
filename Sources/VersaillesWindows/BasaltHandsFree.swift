import CWinNative
import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// 16 kHz mono. Keep a short lead-in, and discard overlong speech until the next gap.
struct BasaltUtterance {
    private var samples: [Float] = []
    private var noise: Float = 0.001
    private var levels: [Float] = []
    private var voiced = 0
    private var silence = 0
    private var dropping = false
    var speaking: Bool { voiced >= 1280 }

    mutating func feed(_ frame: [Float]) -> [Float]? {
        guard !frame.isEmpty else { return nil }
        let rms = (frame.reduce(Float.zero) { $0 + $1 * $1 } / Float(frame.count)).squareRoot()
        // Track a low percentile to keep steady fan noise from holding the gate open.
        levels.append(rms)
        if levels.count > 50 { levels.removeFirst() }
        if levels.count == 50 { noise = min(0.02, levels.sorted()[4]) }
        if rms > max(0.003, noise * 2.6) {
            voiced += frame.count
            silence = 0
        } else {
            silence += frame.count
        }
        if !dropping { samples += frame }
        if voiced == 0 {
            if samples.count > 4800 { samples.removeFirst(samples.count - 4800) }
        } else if samples.count > 16_000 * 20 {
            samples = []
            dropping = true
        }
        guard voiced > 0, silence >= 8320 else { return nil }
        defer {
            samples = []
            voiced = 0
            silence = 0
            dropping = false
        }
        if dropping { return [] }
        return voiced >= 2400 ? samples : nil
    }

    // Give the existing offline grammar its canonical Windows names for short launch requests only.
    static func routed(_ command: String) -> String {
        let parts = command.lowercased().split(whereSeparator: { $0.isWhitespace })
        let names = ["блокнот": "Notepad", "калькулятор": "Calculator", "проводник": "File Explorer",
                     "пейнт": "Paint", "хром": "Google Chrome", "телеграм": "Telegram"]
        guard parts.count == 2, ["открой", "запусти", "открыть", "запустить"].contains(parts[0]),
              let name = names[String(parts[1])] else { return command }
        return "open " + name
    }

    static func transcript(_ command: String) -> Transcript {
        let now = Date()
        return Transcript(id: UUID(), text: routed(command), isFinal: true, locale: "ru-RU",
                          startedAt: now, updatedAt: now, providerID: "basalt-on-device", origin: .wakePhrase)
    }

    static func command(_ words: String) -> String? {
        let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let line = words.trimmingCharacters(in: separators)
        guard let split = line.rangeOfCharacter(from: separators),
              ["джарвис", "джервис", "jarvis"].contains(line[..<split.lowerBound].lowercased()) else { return nil }
        let request = line[split.upperBound...].trimmingCharacters(in: separators)
        return request.isEmpty ? nil : request
    }
}

public actor BasaltHandsFree {
    private static let switches = AsyncStream<Int32>.makeStream()
    private let assembly: WindowsSessionAssembly
    private var worker: Task<Void, Never>?
    private var mic: WindowsAudioInput?
    private var generation = 0
    public init(_ assembly: WindowsSessionAssembly) { self.assembly = assembly }

    public func run() async {
        assembly.stopWake()
        DispatchQueue.global().async {
            basalt_panel_run { mode in BasaltHandsFree.switches.continuation.yield(mode) }
        }
        for await mode in Self.switches.stream {
            generation += 1
            let ticket = generation
            worker?.cancel()
            await mic?.stop()
            mic = nil
            if mode == 0 {
                await assembly.interrupt()
                await assembly.endListening()
                basalt_panel_status(0)
            } else {
                worker = Task { await self.listen(ticket) }
            }
        }
    }

    private func listen(_ ticket: Int) async {
        guard let model = assembly.voiceModels.inUse,
              let engine = assembly.localEngine(for: model, second: false) else {
            basalt_panel_status(7)
            return
        }
        await engine.prepareForListening()
        let loaded = await engine.waitUntilLoaded()
        guard ticket == generation else { return }
        guard loaded else { basalt_panel_status(7); return }
        var segment = BasaltUtterance()
        while ticket == generation && !Task.isCancelled {
            let input = WindowsAudioInput(piece: .milliseconds(40))
            mic = input
            var captured: [Float]?
            do {
                let stream = try await input.start(.init(voiceProcessing: true))
                if ticket == generation { basalt_panel_status(2) }
                for try await chunk in stream {
                    guard ticket == generation, !Task.isCancelled else { break }
                    let wasSpeaking = segment.speaking
                    let frame = chunk.data.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
                    captured = segment.feed(frame)
                    if captured != nil { break }
                    if wasSpeaking != segment.speaking { basalt_panel_status(segment.speaking ? 3 : 2) }
                }
            } catch { captured = nil }
            await input.stop()
            guard ticket == generation, !Task.isCancelled else { return }
            mic = nil
            guard let captured else { basalt_panel_status(6); return }
            if captured.isEmpty { basalt_panel_status(10); try? await Task.sleep(for: .seconds(1)); continue }
            basalt_panel_status(4)
            let text = try? await engine.transcribe(captured).text
            guard ticket == generation, !Task.isCancelled else { return }
            guard let text else { basalt_panel_status(7); return }
            guard let command = BasaltUtterance.command(text) else { continue }
            if ["пауза", "замолчи", "не слушай", "перестань слушать"].contains(command.lowercased()) {
                basalt_panel_status(12)
                return
            }
            guard assembly.stateLock.withLock({ [.idle, .error, .interrupted].contains(assembly.voiceState.session) }) else { continue }
            basalt_panel_status(5)
            await Self.dispatch(command, to: assembly)
            try? await Task.sleep(for: .milliseconds(280))
        }
    }

    static func dispatch(_ command: String, to assembly: WindowsSessionAssembly) async {
        guard let session = assembly.currentSession(), !Task.isCancelled else { return }
        let transcript = BasaltUtterance.transcript(command)
        session.isComing(transcript)
        await assembly.requests.begins(opensMicrophone: false)
        if !Task.isCancelled { await session.runTurn(transcript: transcript) }
        await assembly.requests.cameBack(goesOn: false)
    }

    #if DEBUG
    public static func checkCalculator(_ assembly: WindowsSessionAssembly) async {
        await dispatch("открой калькулятор", to: assembly)
    }
    #endif

    /// Only a synthetic test fixture supplied by the launcher. Never opens the microphone.
    public static func check(_ data: Data) async -> Int32 {
        let models = WindowsVoiceModels()
        guard let model = models.inUse, let folder = models.folder(of: model) else { return 41 }
        let engine = WindowsParakeet(folder: folder, verify: {
            WindowsVoiceModels.hasValidFiles(of: model, in: folder, trusting: true)
        })
        let audio = data.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
        var vad = BasaltUtterance()
        let samples = audio + [Float](repeating: 0, count: 16000)
        for i in stride(from: 0, to: samples.count - 639, by: 640) {
            if let clip = vad.feed(Array(samples[i..<(i+640)])) {
                guard let result = try? await engine.transcribe(clip) else { return 42 }
                guard let request = BasaltUtterance.command(result.text) else { return 43 }
                return BasaltUtterance.routed(request) == "open Calculator" ? 0 : 44
            }
        }
        return 45
    }
}
