import VersaillesCore
import VersaillesPlatform

/// What is around a button, and the fields of its page, read again right before the press.
struct SecondLook: Sendable {
    var piece: AccessibilitySnapshot?
    var fields: [ScreenElement]?
    var around = Duration.zero
    var took = Duration.zero
    var isLate = false

    /// Past `limit` nothing is known, and the person is asked. `fields` nil: they do not matter for this step. A reader may be stuck in a call to another program, so the late one is left behind.
    static func read(
        within limit: Duration, around: @escaping @Sendable () async -> AccessibilitySnapshot?, fields: (@Sendable () async -> [ScreenElement]?)?
    ) async -> SecondLook {
        let start = ContinuousClock.now
        let (looks, first) = AsyncStream.makeStream(of: SecondLook.self)
        let reading = Task {
            var look = SecondLook(piece: await around())
            look.around = .now - start
            look.fields = if let fields { await fields() } else { [] }
            look.took = .now - start
            first.yield(look)
        }
        let timer = Task {
            guard (try? await Task.sleep(for: limit)) != nil else { return }
            first.yield(SecondLook(fields: fields == nil ? [] : nil, around: limit, took: .now - start, isLate: true))
        }
        defer { reading.cancel(); timer.cancel(); first.finish() }
        for await look in looks { return look }
        return SecondLook(isLate: true)
    }

    /// For the log of the app: how long it took and how much came, never what.
    var logLine: String {
        let read = isLate ? "late" : piece.map { $0.truncated ? "cut" : "whole" } ?? "none"
        func whole(_ time: Duration) -> Int64 { time.components.seconds * 1000 + time.components.attoseconds / 1_000_000_000_000_000 }
        return "gate second look ms=\(whole(took)) around=\(whole(around)) read=\(read) "
            + "elements=\(piece?.elements.count ?? 0) fields=\(fields.map { "\($0.count)" } ?? "none")"
    }
}
