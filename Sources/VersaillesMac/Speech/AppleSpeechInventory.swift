import Foundation
import Speech
import VersaillesRuntime

/// What the system says of the Apple speech models, and the reservation an app makes of a language.
///
/// A model that is on this Mac reads as "supported" (that is, to be downloaded) to an app that did not reserve its
/// language, and as "installed" once it did. Reserving is instant and downloads nothing. Measured on macOS 27.2.1; it is
/// per app, so a Mac where another app uses the language still needs it.
/// How long the system may take to answer the Apple speech inventory before
/// the answer counts as "the system did not say". A supported model is
/// reserved at once; the lookups behind it are local and answer in
/// milliseconds when they answer at all. Ten seconds leaves a slow or busy
/// Mac its time without letting a silent system hold the first listening
/// (or the wake check) forever.
let appleSpeechInventoryTimeout: Duration = .seconds(10)

/// One inventory question at a time: a question the system never answers
/// is given up at `appleSpeechInventoryTimeout`, and until it comes back no
/// other question is started on top of it. One abandoned question holds one
/// thread; questions must never pile up behind it.
final class AppleSpeechInventoryGate: @unchecked Sendable {
    private let stuckToken = MacLockedState<UUID?>(nil)
    private let timeout: Duration
    private let clock: any Clock<Duration>

    init(timeout: Duration = appleSpeechInventoryTimeout, clock: any Clock<Duration> = SuspendingClock()) {
        self.timeout = timeout
        self.clock = clock
    }

    func ask<T: Sendable>(_ question: @escaping @Sendable () async throws -> T) async throws -> T {
        if stuckToken.read({ $0 != nil }) { throw FinalizeTimeout() }
        let task = Task { try await question() }
        do {
            return try await withTimeout(timeout, clock: clock) { try await task.value }
        } catch is FinalizeTimeout {
            abandon(task: task)
            throw FinalizeTimeout()
        } catch is CancellationError {
            abandon(task: task)
            throw CancellationError()
        }
    }

    private func abandon<T: Sendable>(task: Task<T, any Error>) {
        let token = UUID()
        stuckToken.withValue { $0 = token }
        Task { _ = await task.result; stuckToken.withValue { if $0 == token { $0 = nil } } }
    }
}

struct AppleSpeechInventory: Sendable {
    /// The one gate the system inventory asks through. Tests build whole
    /// inventories from closures and drive the same helpers directly.
    static let gate = AppleSpeechInventoryGate()
    /// The gate every question of this inventory asks through. The system
    /// inventory uses the shared one; a test gives its own.
    var gate = AppleSpeechInventory.gate
    var isSupported: @Sendable (_ identifier: String) async -> Bool
    var status: @Sendable (_ identifier: String) async -> AppleSpeechAssetStatus
    var installed: @Sendable () async -> [String]
    var reserved: @Sendable () async -> [String]
    var reserve: @Sendable (_ identifier: String) async throws -> Void
    var release: @Sendable (_ identifier: String) async -> Void

    @available(macOS 26, *)
    static let system = AppleSpeechInventory(
        isSupported: { identifier in await SpeechTranscriber.supportedLocales.contains { $0.identifier == identifier } },
        status: { identifier in
            let transcriber = SpeechTranscriber(locale: Locale(identifier: identifier), preset: .progressiveTranscription)
            return AppleSpeechAssetStatus.map(await AssetInventory.status(forModules: [transcriber]))
        },
        installed: { await SpeechTranscriber.installedLocales.map(\.identifier) },
        reserved: { await AssetInventory.reservedLocales.map(\.identifier) },
        reserve: { _ = try await AssetInventory.reserve(locale: Locale(identifier: $0)) },
        release: { _ = await AssetInventory.release(reservedLocale: Locale(identifier: $0)) })

    /// The state of the model of a language, reserving it when it is on this Mac. Downloads nothing.
    /// A question past its deadline answers as "the system did not say"
    /// (`.unknown`), which every caller already treats as usable or as
    /// falling back to the other voice path, never as a hard failure.
    func state(ofBCP47 locale: String) async -> AppleSpeechAssetStatus {
        let identifier = AppleSpeechLocales.speechIdentifier(forBCP47: locale)
        let supported = await Self.timed(gate, fallback: false) { await isSupported(identifier) }
        guard supported else { return .unknown }
        let status = await Self.timed(gate, fallback: AppleSpeechAssetStatus.unknown) { await status(identifier) }
        guard status == .needsDownload else { return status }
        let installedList = await Self.timed(gate, fallback: [String]()) { await installed() }
        guard installedList.contains(where: { Self.isSame($0, identifier) }) else { return status }
        do {
            try await Self.timed(gate) { try await reserve(identifier) }
        } catch {
            // There is a limit of languages for each app, and this one uses one at a time.
            for other in await Self.timed(gate, fallback: [String]()) { await reserved() } where !Self.isSame(other, identifier) {
                _ = await Self.timed(gate, fallback: ()) { await release(other) }
            }
            do {
                try await Self.timed(gate) { try await reserve(identifier) }
            } catch {
                // It transcribes without the reservation too.
                if !(error is FinalizeTimeout) {
                    ShortcutTrace.log("speech model not reserved \(WakeRecognizerError(error))", level: .warning, category: "wake")
                }
            }
        }
        return .installed
    }

    /// The same for a report: reads only, and reserves nothing. A question
    /// past its deadline reads as "not offered", as a report already does
    /// when the system did not say.
    func reported(ofBCP47 locale: String) async -> FailureReportVoice.AppleModel {
        let identifier = AppleSpeechLocales.speechIdentifier(forBCP47: locale)
        let supported = await Self.timed(gate, fallback: false) { await isSupported(identifier) }
        guard supported else { return .unsupported }
        let installedList = await Self.timed(gate, fallback: [String]()) { await installed() }
        guard installedList.contains(where: { Self.isSame($0, identifier) }) else { return .missing }
        let reservedList = await Self.timed(gate, fallback: [String]()) { await reserved() }
        return reservedList.contains { Self.isSame($0, identifier) } ? .reserved : .ready
    }

    private static func isSame(_ one: String, _ other: String) -> Bool {
        AppleSpeechLocales.normalized(one) == AppleSpeechLocales.normalized(other)
    }

    /// One question through the gate, answered with `fallback` when the
    /// deadline passes or the gate is still holding an abandoned question.
    private static func timed<T: Sendable>(
        _ gate: AppleSpeechInventoryGate, fallback: T,
        _ question: @escaping @Sendable () async throws -> T
    ) async -> T {
        do { return try await gate.ask(question) } catch { return fallback }
    }

    /// Same, for a question whose failure the caller handles itself.
    private static func timed<T: Sendable>(
        _ gate: AppleSpeechInventoryGate,
        _ question: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await gate.ask(question)
    }
}
