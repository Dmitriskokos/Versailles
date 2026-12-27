import AppKit
import CoreGraphics
import Foundation
import VersaillesCore
import VersaillesPlatform

/// What a filter was made for, and what has to be as it was for the filter to be used again.
struct CaptureFilterRequest: Hashable, Sendable {
    var display: DisplayID?
    var excludeOwnWindows: Bool
}

/// The screen as it is at a moment, asked for without ScreenCaptureKit and without a permission: a few milliseconds.
struct CaptureSurroundings: Equatable, Sendable {
    /// The displays connected, with their place, size and pixels, and which one is the main one.
    var displays: [String]
    /// The windows on screen that must never be in a picture (`CaptureExclusion`), by number, with their process.
    var leftOut: [CGWindowID: pid_t]
}

/// The filter of the last picture, kept for the next one. Listing the windows for a new filter takes 70 to 190 ms, as long
/// as the picture itself.
///
/// The picture is always of a whole display, without Versailles and without password managers, so whatever comes to the
/// front is in it, and there is no other window a kept filter could show by mistake. What can go wrong is one that must
/// be left out and that the filter does not know. Each time, before the picture and after it, every such window on screen
/// has to be one the filter was made with, on the same displays; otherwise the windows are listed again.

/// How long one whole picture may take, listing included, from the moment
/// it is asked for. The worst normal picture is a listing (70 to 190 ms)
/// plus the image (196 to 330 ms) — and, when a window came in between,
/// again listing and image: about half a second in all, and a cold first
/// listing on a slow Mac in the hundreds of milliseconds. Five seconds
/// leaves that slow picture ten times its time, and never lets a silent
/// system hold the request longer than that.
let captureTimeout: Duration = .seconds(5)

final class KeptCaptureFilter<Filter>: @unchecked Sendable {
    /// Made once and only read after.
    struct Made: @unchecked Sendable {
        var filter: Filter
        /// The windows of the processes the filter leaves out, on screen or not.
        var windows: Set<CGWindowID>
        var processes: Set<pid_t>
    }

    private struct Kept {
        var request: CaptureFilterRequest
        var made: Made
        var displays: [String]
    }

    private let make: @Sendable (CaptureFilterRequest) async throws -> Made
    private let surroundings: @Sendable (CaptureFilterRequest) -> CaptureSurroundings?
    private struct FilterState {
        var kept: Kept?
        var current: (id: UUID, request: CaptureFilterRequest, task: Task<Made, any Error>)?
        /// A make abandoned at its deadline that has not come back yet holds
        /// its thread. While set, no new listing is started, so abandoned
        /// calls never pile up (one stuck call at most). Cleared by that
        /// make itself when it finally returns.
        var stuckID: UUID?
    }
    private let filterState = MacLockedState(FilterState())
    private let timeout: Duration
    private let clock: any Clock<Duration>

    init(
        surroundings: @escaping @Sendable (CaptureFilterRequest) -> CaptureSurroundings?,
        make: @escaping @Sendable (CaptureFilterRequest) async throws -> Made,
        timeout: Duration = captureTimeout,
        clock: any Clock<Duration> = SuspendingClock()
    ) {
        self.surroundings = surroundings
        self.make = make
        self.timeout = timeout
        self.clock = clock
    }

    /// Runs `capture` with a filter that is good before and after it.
    func capture<Image>(_ request: CaptureFilterRequest, deadline: Deadline? = nil, _ capture: (Filter) async throws -> Image) async throws -> Image {
        // One deadline for the whole picture, counted from here unless the
        // caller opened it: every listing and image below waits only for
        // the time that is left.
        let deadline = deadline ?? Deadline(clock: clock, budget: timeout)
        // With no list of the windows, nobody can tell what would be in the picture.
        guard let now = surroundings(request) else { throw Self.unseen }
        // One being made is waited for only when the one kept is no longer good.
        var good = usable(for: request, in: now)
        if good == nil {
            _ = try await renewed(for: request, deadline: deadline)
            good = usable(for: request, in: surroundings(request))
        }
        if let good {
            do {
                let image = try await capture(good.made.filter)
                // Checked against the filter that took it, which may not be the one kept by now.
                if isGood(good, for: request, in: surroundings(request)) { return image }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A display that slept or an application that quit: a new filter may still work.
            }
            try Task.checkCancellation()
        }
        // A window came while the picture was taken, or the filter failed: listed again, once.
        filterState.withValue { $0.kept = nil }
        let made = try await renewed(for: request, deadline: deadline)
        let image = try await capture(made.filter)
        // The same can happen during this one, and nobody looks at it again: better no picture than a password in it. A
        // new window of a process the filter leaves out is not in the picture.
        guard let now = surroundings(request), now.leftOut.values.allSatisfy(made.processes.contains) else { throw Self.unseen }
        return image
    }

    private static var unseen: VersaillesError { .unsupported("A window that must stay out of the picture may be in it") }

    /// Makes the filter again, behind, when the one kept is no longer good.
    func renewIfNeeded(for request: CaptureFilterRequest) async {
        if usable(for: request, in: surroundings(request)) == nil {
            _ = try? await renewed(for: request, deadline: Deadline(clock: clock, budget: timeout))
        }
    }

    /// Lists the windows; whoever asks while they are being listed gets the same answer.
    /// A make past the caller's deadline is abandoned, never kept: the caller
    /// gives up the picture (a timeout is an ordinary failure) and the next
    /// one starts from a fresh listing. While the abandoned make is still
    /// out, no new call is started.
    private func renewed(for request: CaptureFilterRequest, deadline: Deadline) async throws -> Made {
        if deadline.spent { throw FinalizeTimeout() }
        if filterState.read({ $0.stuckID != nil }) { throw FinalizeTimeout() }
        let (id, task) = filterState.withValue { state -> (UUID, Task<Made, any Error>) in
            if let current = state.current, current.request == request { return (current.id, current.task) }
            let id = UUID()
            let task = Task<Made, any Error> {
                // The displays as they were before the windows were listed: a change in between shows as a difference.
                let before = surroundings(request)
                let result: Result<Made, any Error>
                do { result = .success(try await make(request)) } catch { result = .failure(error) }
                let made = try? result.get()
                // Kept only if this make is still the current one when it
                // answers. One abandoned at the deadline (current cleared,
                // stuckID set) is thrown away with its filter; answering
                // clears its own stuckID, so the next picture lists again.
                filterState.withValue { state in
                    if state.stuckID == id { state.stuckID = nil }
                    guard state.current?.id == id else { return }
                    state.current = nil
                    state.kept = before.flatMap { before in made.map { Kept(request: request, made: $0, displays: before.displays) } }
                }
                return try result.get()
            }
            state.current = (id, request, task)
            return (id, task)
        }
        do {
            return try await withTimeout(deadline.remaining(), clock: deadline.clock) { try await task.value }
        } catch is FinalizeTimeout {
            // Abandon it: forget the make and mark its id. The timeout path
            // only marks a make that was still current, so a make that
            // answered at the deadline leaves no stuck mark behind.
            filterState.withValue { state in
                guard state.current?.id == id else { return }
                state.current = nil
                state.stuckID = id
            }
            throw FinalizeTimeout()
        }
    }

    private func usable(for request: CaptureFilterRequest, in now: CaptureSurroundings?) -> Kept? {
        filterState.read { $0.kept }.flatMap { isGood($0, for: request, in: now) ? $0 : nil }
    }

    private func isGood(_ kept: Kept, for request: CaptureFilterRequest, in now: CaptureSurroundings?) -> Bool {
        guard kept.request == request, let now else { return false }
        return now.displays == kept.displays
            && now.leftOut.allSatisfy { kept.made.windows.contains($0.key) && kept.made.processes.contains($0.value) }
    }
}

extension CaptureSurroundings {
    /// Nil when the windows cannot be listed: no kept filter is good then.
    static func now(_ request: CaptureFilterRequest) -> CaptureSurroundings? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return nil }
        let displays = ids.prefix(Int(count)).map { id in
            "\(id) \(CGDisplayBounds(id)) \(CGDisplayCopyDisplayMode(id)?.pixelWidth ?? 0) \(CGDisplayIsMain(id))"
        }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownBundleID = Bundle.main.bundleIdentifier
        var isLeftOut: [pid_t: Bool] = [:]
        var leftOut: [CGWindowID: pid_t] = [:]
        for window in windows {
            guard let owner = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let number = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { return nil }
            let known = isLeftOut[owner] ?? CaptureExclusion.leavesOut(
                processID: owner, bundleIdentifier: NSRunningApplication(processIdentifier: owner)?.bundleIdentifier,
                name: window[kCGWindowOwnerName as String] as? String, ownProcessID: ownPID,
                ownBundleIdentifier: ownBundleID, excludeOwnWindows: request.excludeOwnWindows)
            isLeftOut[owner] = known
            if known { leftOut[number] = owner }
        }
        return CaptureSurroundings(displays: displays, leftOut: leftOut)
    }
}
