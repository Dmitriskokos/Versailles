import CWinNative
import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// The microphone while the app waits for its name, joined to the one of the requests by the tail: whoever says the name and
/// goes on is heard from the word after it.
public final class NameMicrophone: WakeAudioSource, @unchecked Sendable {
    private let microphone: any AudioInput
    private let tail: MicrophoneTail
    private let mayOpen: @Sendable () -> Bool
    private let model: @Sendable () -> WindowsParakeet?
    private let modelFailed: @Sendable () -> Void
    private let holds: Int
    private let lock = NSLock()
    private var reading: Task<Void, Never>?
    private var gaveWay = false

    public convenience init() { self.init(tail: MicrophoneTail(now: { WindowsAudioInput.hostTimeNanos() })) }

    /// `model`: the one that reads. Until it is loaded, the last `holds` pieces heard wait here: the listening counts the time of a
    /// sentence from when it gets it, and gives up in less than a load takes.
    init(_ microphone: any AudioInput = WindowsAudioInput.ofTheName, tail: MicrophoneTail,
         mayOpen: @escaping @Sendable () -> Bool = { versailles_win_has_microphone() != 0 },
         model: @escaping @Sendable () -> WindowsParakeet? = { nil }, modelFailed: @escaping @Sendable () -> Void = {},
         holds: Int = MicrophoneTail.piecesWaiting) {
        (self.microphone, self.tail, self.mayOpen) = (microphone, tail, mayOpen)
        (self.model, self.modelFailed, self.holds) = (model, modelFailed, holds)
    }

    public func startWakeListening() async throws -> AsyncStream<WakeAudioFrame> {
        await stopWakeListening()
        guard mayOpen() else { throw VersaillesError.permissionDenied(.microphone) }
        tail.opening(.wake)
        let sound: AsyncThrowingStream<AudioChunk, Error>
        do { sound = try await microphone.start(AudioInputConfiguration(voiceProcessing: false)) } catch {
            tail.closed(.wake)
            throw error
        }
        let (frames, frame) = AsyncStream<WakeAudioFrame>.makeStream(bufferingPolicy: .bufferingNewest(MicrophoneTail.piecesWaiting))
        let task = Task { [tail, model, modelFailed, holds] in
            var loading = model(), waiting: [MicrophoneTail.Heard] = []
            // It may have left the memory since it was last read.
            loading?.prepare()
            do {
                for try await chunk in sound {
                    let gaveWay = self.lock.withLock { self.gaveWay }
                    let heard = tail.take(chunk, level: ChunkRMSLevel.level(of: chunk), from: .wake, keeps: tail.isKept, isRead: !gaveWay)
                    guard !gaveWay else { continue }
                    if let engine = loading, engine.isLoaded || engine.didFailToLoad {
                        loading = nil
                        // Nobody can read it.
                        if !engine.isLoaded {
                            waiting = []
                            modelFailed()
                        }
                    }
                    waiting += heard
                    if loading != nil { waiting.removeFirst(max(0, waiting.count - holds)) }
                    guard loading == nil, let end = waiting.last?.chunk.hostTimeNanos else { continue }
                    for piece in waiting {
                        let age = end - min(end, piece.chunk.hostTimeNanos)
                        frame.yield(WakeAudioFrame(chunk: piece.chunk, level: piece.level, age: .nanoseconds(Int64(clamping: age))))
                    }
                    waiting = []
                }
            } catch {}
            tail.closed(.wake)
            frame.finish()
        }
        lock.withLock { (reading, gaveWay) = (task, false) }
        return frames
    }

    public func stopWakeListening() async {
        let reading = lock.withLock { () -> Task<Void, Never>? in
            defer { self.reading = nil }
            return self.reading
        }
        guard let reading else { return }
        await microphone.stop()
        await reading.value
    }

    public func yieldWakeMicrophone() { lock.withLock { gaveWay = true } }
}
