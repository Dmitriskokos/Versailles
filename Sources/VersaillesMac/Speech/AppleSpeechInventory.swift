import Foundation
import Speech
import VersaillesRuntime

/// How long the system may take to answer the Apple speech inventory before
/// the answer counts as "the system did not say". A supported model is
/// reserved at once; the lookups behind it are local and answer in
/// milliseconds when they answer at all. Ten seconds leaves a slow or busy
/// Mac its time without letting a silent system hold the first listening
/// (or the wake check) forever.
let appleSpeechInventoryTimeout: Duration = .seconds(10)

/// What the system says of the Apple speech models, and the reservation an app makes of a language.
///
/// A model that is on this Mac reads as "supported" (that is, to be downloaded) to an app that did not reserve its
/// language, and as "installed" once it did. Reserving is instant and downloads nothing. Measured on macOS 27.2.1; it is
/// per app, so a Mac where another app uses the language still needs it.
struct AppleSpeechInventory: Sendable {
    /// The one slot every inventory question asks through: a question the
    /// system never answers is given up at `appleSpeechInventoryTimeout`.
    /// It is the shared `TimeoutCallSlot` the picture uses too, never a
    /// second copy, and that says when another question may be asked.
    static let slot = TimeoutCallSlot()
    /// The slot every question of this inventory asks through, with the
    /// deadline and clock it waits under. The system inventory uses the
    /// shared slot at the production deadline; a test gives its own.
    var slot = AppleSpeechInventory.slot
    var timeout: Duration = appleSpeechInventoryTimeout
    var clock: any Clock<Duration> = SuspendingClock()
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
        // "No" is `.unsupported`, as it always was; only a question the
        // system never answers (past its deadline, or still out from an
        // abandoned one) is `.unknown`, which callers already treat as
        // usable or as falling back. The two must not merge: an
        // unsupported language must never be tried as if usable.
        let supported = await Self.timed(slot, timeout: timeout, clock: clock) { await isSupported(identifier) }
        guard let supported else { return .unknown }
        guard supported else { return .unsupported }
        let status = await Self.timed(slot, timeout: timeout, clock: clock, fallback: AppleSpeechAssetStatus.unknown) { await status(identifier) }
        guard status == .needsDownload else { return status }
        // Silence is not "not on this Mac": that would start a download.
        let installedList = await Self.timed(slot, timeout: timeout, clock: clock, fallback: [String]?.none) { await installed() }
        guard let installedList else { return .unknown }
        guard installedList.contains(where: { Self.isSame($0, identifier) }) else { return status }
        do {
            try await Self.timed(slot, timeout: timeout, clock: clock) { try await reserve(identifier) }
        } catch {
            // There is a limit of languages for each app, and this one uses one at a time.
            for other in await Self.timed(slot, timeout: timeout, clock: clock, fallback: [String](), { await reserved() }) where !Self.isSame(other, identifier) {
                _ = await Self.timed(slot, timeout: timeout, clock: clock, fallback: ()) { await release(other) }
            }
            do {
                try await Self.timed(slot, timeout: timeout, clock: clock) { try await reserve(identifier) }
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
        let supported = await Self.timed(slot, timeout: timeout, clock: clock) { await isSupported(identifier) }
        guard supported == true else { return .unsupported }
        let installedList = await Self.timed(slot, timeout: timeout, clock: clock, fallback: [String]?.none) { await installed() }
        guard let installedList else { return .unsupported }
        guard installedList.contains(where: { Self.isSame($0, identifier) }) else { return .missing }
        let reservedList = await Self.timed(slot, timeout: timeout, clock: clock, fallback: [String]()) { await reserved() }
        return reservedList.contains { Self.isSame($0, identifier) } ? .reserved : .ready
    }

    private static func isSame(_ one: String, _ other: String) -> Bool {
        AppleSpeechLocales.normalized(one) == AppleSpeechLocales.normalized(other)
    }

    /// One question through the slot, answered with `fallback` when the
    /// deadline passes or the slot is still holding an abandoned question.
    private static func timed<T: Sendable>(
        _ slot: TimeoutCallSlot, timeout: Duration, clock: any Clock<Duration>, fallback: T,
        _ question: @escaping @Sendable () async throws -> T
    ) async -> T {
        do { return try await slot.run(timeout: timeout, clock: clock, operation: question) } catch { return fallback }
    }

    /// Same, for a question whose failure the caller handles itself.
    private static func timed<T: Sendable>(
        _ slot: TimeoutCallSlot, timeout: Duration, clock: any Clock<Duration>,
        _ question: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await slot.run(timeout: timeout, clock: clock, operation: question)
    }

    /// A supported-or-not question where "no" and silence differ: `false`
    /// is the system's no, `nil` is a question past its deadline (or one
    /// still out from an abandoned question).
    private static func timed(
        _ slot: TimeoutCallSlot, timeout: Duration, clock: any Clock<Duration>,
        _ question: @escaping @Sendable () async throws -> Bool
    ) async -> Bool? {
        do { return try await slot.run(timeout: timeout, clock: clock, operation: question) } catch { return nil }
    }
}
