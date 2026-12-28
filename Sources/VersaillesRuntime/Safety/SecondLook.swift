import VersaillesCore
import VersaillesPlatform

/// What is around a button, read again right before the press.
struct SecondLook: Sendable {
    var piece: AccessibilitySnapshot?
    var took = Duration.zero
    var isLate = false

    /// Past `limit` nothing is known, and the person is asked. A reader may be stuck in a call to another program, so the late one is left behind.
    static func read(within limit: Duration, around: @escaping @Sendable () async -> AccessibilitySnapshot?) async -> SecondLook {
        let start = ContinuousClock.now
        let (looks, first) = AsyncStream.makeStream(of: SecondLook.self)
        let reading = Task {
            let piece = await around()
            first.yield(SecondLook(piece: piece, took: .now - start))
        }
        let timer = Task {
            guard (try? await Task.sleep(for: limit)) != nil else { return }
            first.yield(SecondLook(took: .now - start, isLate: true))
        }
        defer { reading.cancel(); timer.cancel(); first.finish() }
        for await look in looks { return look }
        return SecondLook(isLate: true)
    }

    /// For the log of the app: how long it took and how much came, never what.
    var logLine: String {
        let read = isLate ? "late" : piece.map { $0.truncated ? "cut" : "whole" } ?? "none"
        let milliseconds = took.components.seconds * 1000 + took.components.attoseconds / 1_000_000_000_000_000
        return "gate second look ms=\(milliseconds) read=\(read) elements=\(piece?.elements.count ?? 0)"
    }
}
