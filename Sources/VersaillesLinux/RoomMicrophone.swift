import CWinNative
import Foundation
import VersaillesCore

/// The microphone, open once for all who listen: the name, a request, "pare". What the computer plays is taken out of it by what
/// was learned of the room, and that is lost when it opens again: a film would be heard for a second after each name.
///
/// When the person chooses another microphone, or unplugs this one, it goes on with the other and nobody has to open it again.
final class RoomMicrophone: @unchecked Sendable {
    static let shared = RoomMicrophone()

    typealias Handle = NativeMicrophone.Handle

    /// The calls that open the real one. A test puts its own in their place.
    struct Device: Sendable {
        var start: @Sendable (versailles_linux_audio_calls, UnsafeMutableRawPointer) -> Handle? = { calls, context in
            withUnsafePointer(to: calls) { versailles_linux_audio_input_start($0, context) }
        }
        var latency: @Sendable (Handle) -> Int64 = { versailles_win_audio_input_latency($0) }
        var isMuted: @Sendable (Handle) -> Bool = { versailles_linux_audio_input_is_muted($0) != 0 }
        var stop: @Sendable (Handle) -> Void = { versailles_win_audio_input_stop($0) }
        var lookAgain: @Sendable (Handle) -> Void = { versailles_linux_audio_input_look_again($0) }
        var now: @Sendable () -> UInt64 = { WindowsAudioInput.hostTimeNanos() }
        var after: @Sendable (_ seconds: Double, _ work: @escaping @Sendable () -> Void) -> Void = {
            DispatchQueue.global().asyncAfter(deadline: .now() + $0, execute: $1)
        }
    }

    private struct Listener {
        let onChunk: versailles_win_audio_chunk_callback, onError: versailles_win_audio_error_callback, context: UnsafeMutableRawPointer
        /// Hears nothing but its name.
        let isAtRest: Bool
    }

    /// From when the real one opens to when it closes. What it tells comes from its thread.
    private final class Opening: @unchecked Sendable {
        let played = PlayedSound()
        /// Guarded by the lock of the room, as who holds it to the end.
        var handle: Handle?
        /// Guarded by the lock of the room too: when it closed, up to when its words were judged, and whether the person left meanwhile.
        var closed: UInt64?, judged: UInt64 = 0, leavesNothing = false
        /// Held while they are told: who stopped is never told again.
        private let state = NSCondition()
        private var listeners: [Handle: Listener] = [:]
        private var result: NativeMicrophone.OpenResult?
        private var isOver = false, holdsSound = false, told: UInt64 = 0
        private var keepsAll = false

        /// False: it ended, and hears nobody any more.
        func join(_ listener: Listener, as id: Handle) -> Bool {
            state.withLock {
                if !isOver {
                    listeners[id] = listener
                    looksWhoListens()
                }
                return !isOver
            }
        }

        /// Whatever the listeners need by themselves: see ``RoomMicrophone/windowChanged(isOpen:)``.
        func keeps(all: Bool) {
            state.withLock {
                keepsAll = all
                looksWhoListens()
            }
        }

        func leave(_ id: Handle) {
            state.withLock {
                listeners[id] = nil
                looksWhoListens()
            }
        }

        /// With `state` held. With nobody left it closes, and what it heard has its own rule.
        private func looksWhoListens() {
            if !listeners.isEmpty { played.rests(!keepsAll && listeners.values.allSatisfy(\.isAtRest)) }
        }

        func opened() {
            state.withLock {
                result = result ?? .opened
                state.broadcast()
            }
        }

        func waitOpen(until limit: Date) -> NativeMicrophone.OpenResult {
            state.withLock {
                while result == nil, state.wait(until: limit) {}
                return result ?? .timedOut
            }
        }

        func hear(_ heard: UnsafePointer<Int16>, _ reference: (left: [Float], right: [Float])?, volume: Float, loudspeaker: Int,
                  outputs: Int32, endedAt: UInt64) {
            let out = played.take(UnsafeBufferPointer(start: heard, count: PlayedSound.block), reference: reference, volume: volume,
                                  loudspeaker: loudspeaker, outputs: outputs, endedAt: endedAt)
            tell(out, holdsSound: loudspeaker != 0)
        }

        private func tell(_ sound: (samples: [Float], endedAt: UInt64), holdsSound: Bool) {
            let words = sound.samples.map { Int16(max(-32_768, min(32_767, $0 * 32_768))) }, level = CleanSpeech.rms(sound.samples)
            state.withLock {
                self.holdsSound = holdsSound
                guard !words.isEmpty else { return }
                told = sound.endedAt
                for listener in listeners.values { listener.onChunk(words, words.count, level, 16_000, 1, sound.endedAt, listener.context) }
                state.broadcast()
            }
        }

        /// While something plays, what was heard waits for it here. Who goes away first gets what was heard until `moment`.
        func waitForWhatWasHeard(until moment: UInt64, limit: Date) {
            state.withLock { while holdsSound, !isOver, told < moment, state.wait(until: limit) {} }
        }

        func end(_ code: Int32) {
            tell(played.finish(), holdsSound: false)
            state.withLock {
                isOver = true
                result = result ?? .failed(code: code, hresult: 0)
                if code != Int32(VERSAILLES_WIN_AUDIO_ERR_NONE) { for listener in listeners.values { listener.onError(code, nil, listener.context) } }
                state.broadcast()
            }
        }
    }

    private let device: Device
    private let lock = NSLock()
    /// The last one, and who listens to it or to the ones before it.
    private var opening: Opening?
    private var openings: [Handle: Opening] = [:]
    private var handles = 0
    private var windowIsOpen = false
    /// Who said the last words judged. The words themselves are not kept.
    private var answer: (times: [UInt64], words: Int, measured: MeasuredVoice)?
    /// How many times what was heard was told to go: a reading that began before the last one answers nothing.
    private var forgotten = 0

    init(_ device: Device = Device()) { self.device = device }

    // MARK: - Who spoke

    /// ``PlayedSound/voice(at:)`` of the last one that opened, unless the person left it: nothing heard before that is judged.
    func voice(at times: [UInt64]?) -> MeasuredVoice? { lock.withLock { opening?.leavesNothing == false ? opening : nil }?.played.voice(at: times) }

    /// The sound of one that closed is there to judge the last words said into it, and goes away once they are. Nobody asks this many
    /// seconds after it closed, as on the Mac (`MusicFilter`).
    static let forgottenAfter = 3.0
    /// A listening ends with the words that were over this many nanoseconds before: 0.7 s of silence end a request, and the sentence
    /// before had to have that and a word after it.
    private static let endsWithin: UInt64 = 1_500_000_000

    /// Whether the sound of the last one that opened is still here.
    var keepsSound: Bool { lock.withLock { opening?.leavesNothing == false } }

    /// ``PlayedSound/whoSaid(_:at:since:read:)`` of the last one that opened. An answer is the last question about these words; with nil
    /// they may be asked about again. The same words with their sound gone have the answer they had: whoever listens asks, and then the
    /// question they answer.
    /// `forTheShortcut`: these words, or the rest of their sentence, may be asked about again, so nothing of them is let go; and only strong
    /// proof says that they were the loudspeaker's (``VoiceEvidence/isSurelyWhatPlayed(_:margin:rhythm:knowsTheDelay:)``).
    func whoSaid(_ words: String, at times: [UInt64]?, since began: UInt64? = nil, read: ParakeetHearing?, forTheShortcut: Bool = false) async -> MeasuredVoice? {
        let said = words.hashValue
        let (opening, answer, before) = lock.withLock { (opening?.leavesNothing == false ? opening : nil, answer, forgotten) }
        var known = times != nil && answer?.times == times && answer?.words == said ? answer?.measured : nil
        // Only the measure asked with the shortcut says for it that the words were the computer's.
        if forTheShortcut, known == .loudspeaker { known = .mixed }
        guard let opening else { return known }
        let fresh = await opening.played.whoSaid(words, at: times, since: began, read: read, forTheShortcut: forTheShortcut)
        return lock.withLock { () -> MeasuredVoice? in
            guard forgotten == before, let times, let first = times.min(), let last = times.max() else { return nil }
            // Looked at with the lock held: more may have been heard of while it read.
            let measured = opening.played.proven(fresh ?? known, from: first)
            // What stopped being a proof is not given once the sound is gone either.
            if measured == nil, known != nil { self.answer = nil }
            if !forTheShortcut, let measured {
                self.answer = (times, said, measured)
                opening.judged = max(opening.judged, last)
                forgetIfJudged(opening)
            }
            return measured
        }
    }

    /// The person left, the app quits, or the listening was turned off: nothing that was heard is left. `sparingWhoListens`: whoever
    /// still listens goes on, and is judged as always.
    func forgetSound(sparingWhoListens: Bool = false) {
        lock.withLock {
            answer = nil
            forgotten += 1
            guard let opening else { return }
            guard opening.handle != nil else { return discard() }
            guard !sparingWhoListens else { return }
            opening.leavesNothing = true
            opening.played.forget()
        }
    }

    /// With the lock held. What tells that an answer is no proof goes with the microphone that heard it, so the one kept is looked
    /// at before.
    private func discard() {
        if let answer, let first = answer.times.min(), opening?.played.proven(answer.measured, from: first) == nil { self.answer = nil }
        opening = nil
    }

    /// With the lock held.
    private func forgetIfJudged(_ opening: Opening) {
        guard self.opening === opening, let closed = opening.closed, closed <= opening.judged + Self.endsWithin else { return }
        discard()
    }

    /// The real one closed at `moment`, and told all it had.
    private func closed(_ opening: Opening, at moment: UInt64) {
        let waits = lock.withLock { () -> Bool in
            guard self.opening === opening else { return false }
            opening.closed = moment
            if opening.leavesNothing { discard() } else { forgetIfJudged(opening) }
            return self.opening != nil
        }
        guard waits else { return }
        device.after(Self.forgottenAfter) { [weak self, weak opening] in
            self?.lock.withLock { if let self, let opening, self.opening === opening { self.discard() } }
        }
    }

    // MARK: - Who listens

    /// The open window listens with the microphone of the name, and what is said in it is judged as what a request hears: while
    /// it is open that one keeps as much, as on the Mac (`MusicFilter.setWindowOpen`).
    func windowChanged(isOpen: Bool) {
        lock.withLock {
            windowIsOpen = isOpen
            opening?.keeps(all: isOpen)
        }
    }

    /// `isAtRest`: for whoever waits for the name, and needs only the last seconds of sound.
    func start(rate: Int32, channels: Int32, isAtRest: Bool = false, onChunk: versailles_win_audio_chunk_callback, onError: versailles_win_audio_error_callback,
               context: UnsafeMutableRawPointer) -> Handle? {
        // The only sound the canceller knows, and the only one asked for here.
        guard rate == 16_000, channels == 1 else { return nil }
        let listener = Listener(onChunk: onChunk, onError: onError, context: context, isAtRest: isAtRest)
        return lock.withLock {
            handles += 1
            guard let id = Handle(bitPattern: handles) else { return nil }
            if let opening, let real = opening.handle, opening.join(listener, as: id) {
                // A request does not wait to hear of another microphone.
                device.lookAgain(real)
                // The person is back. Of what it heard meanwhile nobody asks.
                if opening.leavesNothing { opening.played.forget() }
                opening.leavesNothing = false
                openings[id] = opening
                return id
            }
            let opening = Opening()
            opening.keeps(all: windowIsOpen)
            _ = opening.join(listener, as: id)
            // Until `on_end`, which is the last it tells.
            let context = Unmanaged.passRetained(opening)
            guard let handle = device.start(Self.calls, context.toOpaque()) else {
                context.release()
                return nil
            }
            opening.handle = handle
            discard()
            (self.opening, openings[id]) = (opening, opening)
            return id
        }
    }

    func waitOpen(_ handle: Handle, for limit: Duration, mayBeMuted: Bool) -> NativeMicrophone.OpenResult {
        guard let opening = lock.withLock({ openings[handle] }) else { return .timedOut }
        let result = opening.waitOpen(until: Date(timeIntervalSinceNow: limit / .seconds(1)))
        guard result == .opened, !mayBeMuted, lock.withLock({ opening.handle.map(device.isMuted) }) == true else { return result }
        return .failed(code: Int32(VERSAILLES_LINUX_AUDIO_ERR_MUTED), hresult: 0)
    }

    func latency(_ handle: Handle) -> Int64 { lock.withLock { openings[handle]?.handle.map(device.latency) ?? 0 } }

    /// What was heard until now still reaches who listened, and nothing once this returns. The last one to go closes the
    /// microphone, and waits for its thread.
    func stop(_ handle: Handle) {
        let now = device.now()
        let (opening, last) = lock.withLock { () -> (Opening?, Handle?) in
            guard let opening = openings.removeValue(forKey: handle) else { return (nil, nil) }
            guard !openings.values.contains(where: { $0 === opening }) else { return (opening, nil) }
            defer { opening.handle = nil }
            return (opening, opening.handle)
        }
        guard let opening else { return }
        if let last {
            device.stop(last)
            closed(opening, at: now)
        } else {
            opening.waitForWhatWasHeard(until: now, limit: Date(timeIntervalSinceNow: 0.2))
        }
        opening.leave(handle)
    }

    private static func opening(_ context: UnsafeMutableRawPointer) -> Opening { Unmanaged<Opening>.fromOpaque(context).takeUnretainedValue() }

    private static let calls = versailles_linux_audio_calls(
        on_open: { opening($0!).opened() },
        on_block: { heard, left, right, volume, loudspeaker, outputs, endedAt, context in
            func block(_ samples: UnsafePointer<Float>) -> [Float] { Array(UnsafeBufferPointer(start: samples, count: PlayedSound.block)) }
            opening(context!).hear(heard!, left.flatMap { left in right.map { (block(left), block($0)) } }, volume: volume,
                                   loudspeaker: Int(loudspeaker), outputs: outputs, endedAt: endedAt)
        },
        on_moved: { lost, _ in WindowsTrace.log("microphone: another one, \(lost / 1_000_000) ms heard by neither") },
        on_end: { code, context in Unmanaged<Opening>.fromOpaque(context!).takeRetainedValue().end(code) })
}
