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
    private let lock = NSLock()
    private var reading: Task<Void, Never>?
    private var gaveWay = false

    public convenience init() { self.init(tail: MicrophoneTail(now: { WindowsAudioInput.hostTimeNanos() })) }

    init(_ microphone: any AudioInput = WindowsAudioInput.ofTheName, tail: MicrophoneTail,
         mayOpen: @escaping @Sendable () -> Bool = { versailles_win_has_microphone() != 0 }) {
        (self.microphone, self.tail, self.mayOpen) = (microphone, tail, mayOpen)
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
        let task = Task { [tail] in
            do {
                for try await chunk in sound {
                    let gaveWay = self.lock.withLock { self.gaveWay }
                    let heard = tail.take(chunk, level: ChunkRMSLevel.level(of: chunk), from: .wake, keeps: tail.isKept, isRead: !gaveWay)
                    guard !gaveWay, let end = heard.last?.chunk.hostTimeNanos else { continue }
                    for piece in heard {
                        let age = end - min(end, piece.chunk.hostTimeNanos)
                        frame.yield(WakeAudioFrame(chunk: piece.chunk, level: piece.level, age: .nanoseconds(Int64(clamping: age))))
                    }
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
