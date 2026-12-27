import Foundation
import VersaillesCore

/// What the windows drew before and after the last picture, as the extension tells it, in microseconds of its clock.
struct ShellDrawn: Decodable, Sendable {
    /// Drawn at once, all that changed between `first` and `last`. Without knowing in which of the two sides of a picture, it is in both.
    struct Change: Decodable, Sendable {
        var first: Double, last: Double
        var parts: [[Double]]
        var places: [Rect] { parts.compactMap { try? Rect(numbers: $0) }.filter(ShellDrawn.mayHoldAField) }
    }

    var now: Double, pictured: Double
    /// Nothing is known of before.
    var since: Double
    var drawn: [Change]
    /// When what is still to be drawn began to change.
    var coming: Double?

    /// Whether something changed until `then` that is not drawn yet: there is no telling where.
    func isComing(until then: Double) -> Bool { coming.map { $0 <= then } == true }

    /// The cursor that blinks in a field is no field.
    static func mayHoldAField(_ rect: Rect) -> Bool { min(rect.size.width, rect.size.height) >= 8 }

    /// How much longer until all that shows of `places` in the picture has been told.
    /// - Parameter latest: how long after something is drawn there it may still be about to be told.
    func wait(for places: [Rect], latest: Duration) -> Duration {
        let seen = drawn.filter { change in change.first <= pictured && change.places.contains { part in places.contains { $0.intersection(part) != nil } } }
        let last = seen.map { min($0.last, pictured) }.reduce(isComing(until: pictured) ? pictured : since, max)
        return .microseconds(max(0, last + latest / .microseconds(1) - now))
    }

    /// Whether something was drawn in `place` that may still be about to be told.
    func hasChanged(in place: Rect, latest: Duration) -> Bool {
        let earliest = pictured - latest / .microseconds(1)
        return coming != nil || since > earliest || drawn.contains { $0.last >= earliest && $0.places.contains { $0.intersection(place) != nil } }
    }

    /// What of `places` was drawn in the last `latest` before the picture.
    func changed(in places: [Rect], latest: Duration) -> [Rect] {
        let earliest = pictured - latest / .microseconds(1)
        if since > earliest || isComing(until: pictured) { return places }
        let parts = Set(drawn.filter { $0.first <= pictured && $0.last >= earliest }.flatMap(\.places))
        return parts.flatMap { part in places.compactMap { $0.intersection(part) } }.filter(Self.mayHoldAField)
    }

    /// What of `places` may have been in the picture and told by neither reading: it came too short a time before to be in the first one, and
    /// went before the second. What stays is told, for that one waits.
    /// - Parameter read: when the second reading was over. What was there then was told, and changed since.
    func untold(in places: [Rect], latest: Duration, read: Double) -> [Rect] {
        let earliest = pictured - latest / .microseconds(1)
        var before = Set(drawn.filter { $0.first <= pictured && $0.last >= earliest }.flatMap(\.places))
        var after = Set(drawn.filter { $0.last >= pictured && $0.first <= read }.flatMap(\.places))
        if since > earliest { before.formUnion(places) }
        if since > pictured || isComing(until: read) { after.formUnion(places) }
        let both = Set(before.flatMap { came in after.compactMap { came.intersection($0) } }).filter(Self.mayHoldAField)
        return Array(Set(both.flatMap { part in places.compactMap { $0.intersection(part) } }))
    }
}
