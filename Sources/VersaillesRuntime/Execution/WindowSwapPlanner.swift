import Foundation
import VersaillesCore

/// What a swap asks the windows to do, worked out from the windows on the screen.
public enum WindowSwapPlan: Hashable, Sendable {
    /// Two windows go to each other's place and size.
    case swaps([WindowMove])
    /// One window alone in a half goes to the other half.
    case flips(WindowMove)
    /// The named application has no visible window to swap.
    case missing(String)
    /// A window cannot be moved: the sentence names it and why.
    case cannotMove(AppRef, WindowMoveBlock)
    /// Fewer than two windows to swap.
    case notEnough
}

/// The pure choice of which windows a swap takes and where each one goes.
public enum WindowSwapPlanner {
    public static func plan(
        _ swap: WindowSwap, windows: [SwappableWindow], recent: [RecentlyPlacedWindow] = []
    ) -> WindowSwapPlan {
        let ordered = windows
        if let first = swap.first, let second = swap.second {
            return named(first, second, among: ordered)
        }
        if let first = swap.first, swap.second == nil {
            guard let window = ordered.first(where: { matches($0, first) }) else { return .missing(first) }
            return unnamed(among: ordered, recent: recent, front: window)
        }
        return unnamed(among: ordered, recent: recent)
    }

    /// Where one window goes when it takes the other one's place. `to` is the other window's frame, and `place` is the
    /// place of the other window's screen where one that keeps its own size leans.
    public static func move(of window: SwappableWindow, to other: SwappableWindow) -> WindowMove {
        WindowMove(id: window.id, app: window.app, from: window.frame, to: other.frame,
                   place: place(covering: other.frame, in: other.area), area: other.area)
    }

    /// The place of `area` that `frame` fills most closely: a half, a quarter or an arbitrary frame.
    public static func place(covering frame: Rect, in area: Rect) -> WindowPlace {
        WindowPlace.allCases.min { lhs, rhs in
            score(lhs.frame(in: area), frame) < score(rhs.frame(in: area), frame)
        } ?? .left
    }

    /// The other half of the screen for a window alone in one.
    public static func opposite(of place: WindowPlace) -> WindowPlace {
        switch place {
        case .left: .right
        case .right: .left
        case .top: .bottom
        case .bottom: .top
        case .topLeft: .topRight
        case .topRight: .topLeft
        case .bottomLeft: .bottomRight
        case .bottomRight: .bottomLeft
        }
    }

    private static func score(_ lhs: Rect, _ rhs: Rect) -> Double {
        abs(lhs.minX - rhs.minX) + abs(lhs.maxX - rhs.maxX) + abs(lhs.minY - rhs.minY) + abs(lhs.maxY - rhs.maxY)
    }

    private static func matches(_ window: SwappableWindow, _ name: String) -> Bool {
        if let bundle = window.app.bundleID, bundle.caseInsensitiveCompare(name) == .orderedSame { return true }
        return TextNormalizer.normalize(window.app.name) == TextNormalizer.normalize(name)
    }

    private static func named(_ first: String, _ second: String, among windows: [SwappableWindow]) -> WindowSwapPlan {
        let firstWindows = windows.filter { matches($0, first) }
        let secondWindows = windows.filter { matches($0, second) }
        guard let a = firstWindows.first else { return .missing(first) }
        guard let b = secondWindows.first(where: { $0.id != a.id }) else { return .missing(second) }
        return pair(a, b)
    }

    private static func unnamed(
        among windows: [SwappableWindow], recent: [RecentlyPlacedWindow], front: SwappableWindow? = nil
    ) -> WindowSwapPlan {
        // The last two windows this application placed, when they are still visible.
        var recentWindows: [SwappableWindow] = []
        for placed in recent {
            guard recentWindows.count < 2 else { break }
            guard let found = matching(placed, among: windows), !recentWindows.contains(where: { $0.id == found.id }) else { continue }
            recentWindows.append(found)
        }
        if recentWindows.count == 2 { return pair(recentWindows[0], recentWindows[1]) }

        // The two visible windows in front that split the screen.
        for (index, first) in windows.enumerated() where index + 1 < windows.count {
            for second in windows[(index + 1)...] where divides(first, second) {
                return pair(first, second)
            }
        }

        if let front {
            // "Troque ele de lugar": with two windows side by side it swaps them; alone in a half, it goes to the other half.
            if let other = windows.first(where: { $0.id != front.id }), windows.count == 2 { return pair(front, other) }
            if windows.count == 1, front.block == nil {
                let current = place(covering: front.frame, in: front.area)
                let toPlace = opposite(of: current)
                return .flips(WindowMove(id: front.id, app: front.app, from: front.frame, to: toPlace.frame(in: front.area),
                                         place: toPlace, area: front.area))
            }
        }

        if windows.count == 1 {
            let only = windows[0]
            if let block = only.block { return .cannotMove(only.app, block) }
            let current = place(covering: only.frame, in: only.area)
            let toPlace = opposite(of: current)
            return .flips(WindowMove(id: only.id, app: only.app, from: only.frame, to: toPlace.frame(in: only.area),
                                     place: toPlace, area: only.area))
        }
        if windows.count == 2 { return pair(windows[0], windows[1]) }
        guard windows.count >= 2 else { return .notEnough }
        let first = front ?? windows[0]
        let others = windows.filter { $0.id != first.id }
        guard let opposite = oppositeWindow(of: first, among: others) else { return pair(first, others[0]) }
        return pair(first, opposite)
    }

    private static func matching(_ placed: RecentlyPlacedWindow, among windows: [SwappableWindow]) -> SwappableWindow? {
        let own = windows.filter { candidate in
            if let bundle = candidate.app.bundleID, let placedBundle = placed.app.bundleID {
                return bundle.caseInsensitiveCompare(placedBundle) == .orderedSame
            }
            return candidate.app.pid == placed.app.pid && placed.app.pid > 0
                || TextNormalizer.normalize(candidate.app.name) == TextNormalizer.normalize(placed.app.name)
        }
        guard let frame = placed.frame else { return own.first }
        return own.min { score($0.frame, frame) < score($1.frame, frame) }.flatMap { score($0.frame, frame) <= 16 ? $0 : nil }
    }

    /// Whether two windows share a screen and fill it together without lying over one another: the halves of a screen
    /// or two quarters beside each other.
    public static func divides(_ first: SwappableWindow, _ second: SwappableWindow) -> Bool {
        let area = first.area
        let shared = first.area.intersection(second.area).map(areaOf) ?? 0
        guard shared >= 0.8 * min(areaOf(first.area), areaOf(second.area)) else { return false }
        let overlap = first.frame.intersection(second.frame).map(areaOf) ?? 0
        let smaller = min(areaOf(first.frame), areaOf(second.frame))
        guard smaller > 0, overlap <= 0.05 * smaller else { return false }
        let minX = min(first.frame.minX, second.frame.minX), maxX = max(first.frame.maxX, second.frame.maxX)
        let minY = min(first.frame.minY, second.frame.minY), maxY = max(first.frame.maxY, second.frame.maxY)
        let box = Rect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(area) ?? Rect(x: 0, y: 0, width: 0, height: 0)
        let covered = (areaOf(first.frame) + areaOf(second.frame)) / max(areaOf(area), 1)
        return box.size.width >= area.size.width * 0.9 && box.size.height >= area.size.height * 0.45 && covered >= 0.85
    }

    private static func oppositeWindow(of front: SwappableWindow, among others: [SwappableWindow]) -> SwappableWindow? {
        let center = front.area.center, isLeft = front.frame.center.x < center.x, isTop = front.frame.center.y < center.y
        let onOtherSide = others.filter { window in
            let c = window.frame.center
            let otherLeft = c.x < center.x, otherTop = c.y < center.y
            return otherLeft != isLeft || otherTop != isTop
        }
        let pool = onOtherSide.isEmpty ? others : onOtherSide
        return pool.min { lhs, rhs in
            let leftOverlap = lhs.frame.intersection(front.frame).map(areaOf) ?? 0
            let rightOverlap = rhs.frame.intersection(front.frame).map(areaOf) ?? 0
            if leftOverlap != rightOverlap { return leftOverlap < rightOverlap }
            let leftDistance = abs(lhs.frame.center.x - front.frame.center.x) + abs(lhs.frame.center.y - front.frame.center.y)
            let rightDistance = abs(rhs.frame.center.x - front.frame.center.x) + abs(rhs.frame.center.y - front.frame.center.y)
            return leftDistance > rightDistance
        }
    }

    private static func pair(_ first: SwappableWindow, _ second: SwappableWindow) -> WindowSwapPlan {
        if let block = first.block { return .cannotMove(first.app, block) }
        if let block = second.block { return .cannotMove(second.app, block) }
        guard first.id != second.id else { return .notEnough }
        return .swaps([move(of: first, to: second), move(of: second, to: first)])
    }

    private static func areaOf(_ rect: Rect) -> Double { max(0, rect.size.width) * max(0, rect.size.height) }
}
