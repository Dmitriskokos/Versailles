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
        guard voiced > 0, silence >= 5120 else { return nil }
        defer {
            samples = []
            voiced = 0
            silence = 0
            dropping = false
        }
        if dropping { return [] }
        return voiced >= 2400 ? samples : nil
    }

    // Supply the acoustic model with a clean tail without delaying the end of the turn.
    static func padded(_ clip: [Float]) -> [Float] { clip + [Float](repeating: 0, count: 3200) }

    // Give the existing offline grammar its canonical Windows names for short launch requests only.
    private static let names = [
        "блокнот": "Notepad", "блок нот": "Notepad", "калькулятор": "Calculator",
        "проводник": "File Explorer", "проводнику": "File Explorer", "пейнт": "Paint", "paint": "Paint",
        "хром": "Google Chrome", "гугл хром": "Google Chrome", "google chrome": "Google Chrome",
        "телеграм": "Telegram", "телеграмм": "Telegram", "telegram": "Telegram",
        "дискорд": "Discord", "диспетчер задач": "Task Manager", "стим": "Steam",
        "визуал студио код": "Visual Studio Code", "vs code": "Visual Studio Code",
        "калькулятор windows": "Calculator", "спотифай": "Spotify", "ютуб": "YouTube"
    ]
    private static let local = [
        "сделай громче": "volume up", "погромче": "volume up", "громче": "volume up",
        "прибавь громкость": "volume up", "сделай тише": "volume down", "потише": "volume down",
        "тише": "volume down", "убавь громкость": "volume down",
        "выключи звук": "mute", "включи звук": "unmute",
        "прокрути вниз": "scroll down", "пролистай вниз": "scroll down", "листай вниз": "scroll down",
        "прокрути вверх": "scroll up", "пролистай вверх": "scroll up", "листай вверх": "scroll up",
        "открой новую вкладку": "new tab", "новая вкладка": "new tab",
        "следующая вкладка": "next tab", "предыдущая вкладка": "previous tab",
        "переключи вкладку": "next tab", "обнови страницу": "refresh the page",
        "сверни окно": "minimize the window", "разверни окно": "maximize the window",
        "на весь экран": "full screen", "полный экран": "full screen"
    ]

    static func routed(_ command: String) -> String {
        var words = command.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
        if words.first == "пожалуйста" { words.removeFirst() }
        if words.count > 1 && words[1] == "пожалуйста" { words.remove(at: 1) }
        if words.last == "пожалуйста" { words.removeLast() }
        if let shortcut = local[words.joined(separator: " ")] { return shortcut }
        guard let verb = words.first, ["открой", "запусти", "открыть", "запустить", "одкроє", "открои"].contains(verb),
              let name = names[words.dropFirst().joined(separator: " ")] else { return command }
        return "open " + name
    }

    static func transcript(_ command: String) -> Transcript {
        let now = Date()
        return Transcript(id: UUID(), text: routed(command), isFinal: true, locale: "ru-RU",
                          startedAt: now, updatedAt: now, providerID: "basalt-on-device", origin: .wakePhrase)
    }

    var calledUntil: ContinuousClock.Instant?

    // A pause after the name is common. Allow only one known shortcut in this gap.
    mutating func accept(_ text: String, at now: ContinuousClock.Instant) -> String? {
        let line = text.trimmingCharacters(in: Self.punctuation)
        if Self.namesHeard.contains(line.lowercased()) {
            calledUntil = now.advanced(by: .seconds(3))
            return nil
        }
        defer { calledUntil = nil }
        if let request = Self.command(line) { return request }
        guard let deadline = calledUntil, now < deadline,
              Self.routed(line) != line || line.lowercased() == "пауза" else { return nil }
        return line
    }

    static let punctuation = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
    static let namesHeard: Set<String> = ["джарвис", "джервис", "джарвіс", "jarvis", "джарвисс"]
    static func command(_ words: String) -> String? {
        let line = words.trimmingCharacters(in: punctuation)
        guard let split = line.rangeOfCharacter(from: punctuation) else { return nil }
        let name = line[..<split.lowerBound].lowercased()
        let request = line[split.upperBound...].trimmingCharacters(in: punctuation)
        guard !request.isEmpty else { return nil }
        if namesHeard.contains(name) { return request }
        // Near matches can only select a known low-risk shortcut, never free-form instructions.
        guard ["дарвіс", "джерс", "джарби", "джарви", "джарбис", "джавис", "дарвис", "джарвес"].contains(name),
              routed(request) != request else { return nil }
        return request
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
            var request: String?
            var failure: Int32 = 6
            do {
                let stream = try await input.start(.init(voiceProcessing: VoiceInputSettings.load(from: .standard).reduceNoise))
                if ticket == generation { basalt_panel_status(2) }
                for try await chunk in stream {
                    guard ticket == generation, !Task.isCancelled else { break }
                    let wasSpeaking = segment.speaking
                    let frame = chunk.data.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
                    guard let clip = segment.feed(frame) else {
                        if wasSpeaking != segment.speaking { basalt_panel_status(segment.speaking ? 3 : 2) }
                        continue
                    }
                    guard !clip.isEmpty else { segment.calledUntil = nil; basalt_panel_status(2); continue }
                    basalt_panel_status(4)
                    // Keep the audio stream alive during inference. Ambient speech used to reopen the device every time.
                    guard let text = try? await engine.transcribe(BasaltUtterance.padded(clip)).text else { failure = 7; break }
                    guard ticket == generation, !Task.isCancelled else { break }
                    request = segment.accept(text, at: .now)
                    if request != nil { break }
                    basalt_panel_status(2)
                }
            } catch { request = nil }
            await input.stop()
            guard ticket == generation, !Task.isCancelled else { return }
            mic = nil
            guard let command = request else { basalt_panel_status(failure); return }
            if ["пауза", "замолчи", "не слушай", "перестань слушать", "поставь на паузу"].contains(command.lowercased()) {
                basalt_panel_status(12)
                return
            }
            guard assembly.stateLock.withLock({ [.idle, .error, .interrupted].contains(assembly.voiceState.session) }) else { continue }
            basalt_panel_status(5)
            await Self.dispatch(command, to: assembly)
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
        let start = ContinuousClock.now
        let events = await assembly.eventBus.subscribe()
        let observer = Task {
            var measurements = [String]()
            for await event in events {
                let label: String
                switch event {
                case .stepProposed: label = "proposed"
                case .stepFinished(_, let outcome): label = outcome == .success ? "success" : "other"
                case .assistantSpeech(let text): label = text.contains(where: { ("А"..."я").contains($0) }) ? "ru" : "other language"
                case .failure: label = "failure"
                default: continue
                }
                measurements.append(label + " " + String(describing: start.duration(to: .now)))
            }
            return measurements
        }
        await dispatch("открой калькулятор", to: assembly)
        observer.cancel()
        let rows = await observer.value
        try? rows.joined(separator: "\n").write(to: FileManager.default.temporaryDirectory.appendingPathComponent("VersaillesCalcTiming.txt"), atomically: true, encoding: .utf8)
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
                guard let result = try? await engine.transcribe(BasaltUtterance.padded(clip)) else { return 42 }
                guard let request = BasaltUtterance.command(result.text) else { return 43 }
                return BasaltUtterance.routed(request) == "open Calculator" ? 0 : 44
            }
        }
        return 45
    }
}
