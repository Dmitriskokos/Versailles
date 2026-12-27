import AVFoundation
import Foundation
import os

/// Resumes a voice lookup once: the system list or the deadline, whichever comes first.
private final class VoiceLookupAnswer: Sendable {
    private let continuation: OSAllocatedUnfairLock<CheckedContinuation<[AVSpeechSynthesisVoice]?, Never>?>

    init(_ continuation: CheckedContinuation<[AVSpeechSynthesisVoice]?, Never>) {
        self.continuation = OSAllocatedUnfairLock(initialState: continuation)
    }

    func resume(with voices: [AVSpeechSynthesisVoice]?) {
        let pending = continuation.withLock { current -> CheckedContinuation<[AVSpeechSynthesisVoice]?, Never>? in
            defer { current = nil }
            return current
        }
        pending?.resume(returning: voices)
    }
}

/// NotificationCenter tokens are only passed back to `removeObserver`, which is thread safe.
private struct VoiceObserverToken: @unchecked Sendable {
    let value: any NSObjectProtocol
}

/// Resolves speech voices without letting a stuck system voice list block speech.
/// The blocking list call happens only on `queue`; callers wait on their own task.
final class AppleSpeechVoiceResolver: Sendable {
    static let lookupTimeout: Duration = .seconds(1)

    private struct State {
        var voices: [AVSpeechSynthesisVoice]?
        var generation = 0
        var lookupID = 0
        var waiters: [Int: [VoiceLookupAnswer]] = [:]
        var timedOutLookups: Set<Int> = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "dev.versailles.speech.voices", qos: .userInitiated)
    private let listVoices: @Sendable () -> [AVSpeechSynthesisVoice]
    private let observer: OSAllocatedUnfairLock<VoiceObserverToken?>
    private let notificationCenter: NotificationCenter

    init(
        listVoices: @escaping @Sendable () -> [AVSpeechSynthesisVoice] = { AVSpeechSynthesisVoice.speechVoices() },
        notificationCenter: NotificationCenter = .default
    ) {
        self.listVoices = listVoices
        observer = OSAllocatedUnfairLock(initialState: nil)
        self.notificationCenter = notificationCenter
        let token = notificationCenter.addObserver(
            forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.invalidate()
        }
        let boxedToken = VoiceObserverToken(value: token)
        observer.withLock { $0 = boxedToken }
    }

    deinit {
        let token = observer.withLock { current -> VoiceObserverToken? in
            defer { current = nil }
            return current
        }
        if let token {
            notificationCenter.removeObserver(token.value)
        }
    }

    func invalidate() {
        state.withLock { state in
            state.voices = nil
            state.generation += 1
        }
    }

    /// Returns the selected voice, or nil when the system does not answer in time.
    /// A nil voice makes AVSpeechUtterance use the system default, without another list call.
    func voice(named name: String?, locale: String, timeout: Duration = lookupTimeout) async -> AVSpeechSynthesisVoice? {
        if let cached = state.withLock({ $0.voices }) {
            return Self.select(from: cached, named: name, locale: locale)
        }
        if state.withLock({ !$0.timedOutLookups.isEmpty }) {
            // The original system call is still occupying the queue after its
            // deadline. Use the default voice now and never enqueue another.
            return nil
        }

        let voices = await withCheckedContinuation { continuation in
            let answer = VoiceLookupAnswer(continuation)
            let lookup = state.withLock { state -> (id: Int, generation: Int, start: Bool) in
                if let first = state.waiters.keys.first {
                    state.waiters[first]?.append(answer)
                    return (first, state.generation, false)
                }
                state.lookupID += 1
                let id = state.lookupID
                state.waiters[id] = [answer]
                return (id, state.generation, true)
            }
            guard lookup.start else { return }
            queue.async { [listVoices, weak self] in
                let voices = listVoices()
                self?.finishLookup(id: lookup.id, generation: lookup.generation, voices: voices, timedOut: false)
            }
            let nanoseconds = timeout.components.seconds * 1_000_000_000
                + timeout.components.attoseconds / 1_000_000_000
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .nanoseconds(Int(nanoseconds))) { [weak self] in
                self?.finishLookup(id: lookup.id, generation: lookup.generation, voices: nil, timedOut: true)
            }
        }

        guard let voices else { return nil }
        return Self.select(from: voices, named: name, locale: locale)
    }

    private func finishLookup(id: Int, generation: Int, voices: [AVSpeechSynthesisVoice]?, timedOut: Bool) {
        let waiters = state.withLock { state -> [VoiceLookupAnswer] in
            if timedOut {
                // Keep the in-flight system call registered: later speech must
                // not enqueue behind it. Its eventual answer still fills cache.
                state.timedOutLookups.insert(id)
                return state.waiters.removeValue(forKey: id) ?? []
            }
            state.timedOutLookups.remove(id)
            let pending = state.waiters.removeValue(forKey: id) ?? []
            if let voices, state.generation == generation {
                state.voices = voices
            }
            return pending
        }
        for waiter in waiters {
            waiter.resume(with: voices)
        }
    }

    private static func select(
        from voices: [AVSpeechSynthesisVoice],
        named name: String?,
        locale: String
    ) -> AVSpeechSynthesisVoice? {
        if let name, !name.isEmpty,
           let match = voices.first(where: { $0.name == name || $0.identifier == name }) {
            return match
        }
        if let match = voices.first(where: { $0.language == locale }) {
            return match
        }
        let language = String(locale.prefix(2))
        return voices.first(where: { $0.language.hasPrefix(language) })
    }
}
