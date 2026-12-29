import AppKit
import ApplicationServices
import CoreFoundation
import Foundation
import VersaillesCore
import VersaillesRuntime
import Carbon

/// Bringing back the window of an application that is running with none: the same Apple event a click on its Dock icon sends (`rapp`), and
/// only when no window comes, its own "New Window" item. The window is waited for by the notification that it was created, never by a pause.
///
/// An application that lives only in the menu bar (`LSUIElement`) has no window to show and never answers with one: the wait ends at its
/// ceiling, and the person is told so in a sentence.
enum AXAppWindows {
    /// What an application shows: none, some in sight, or only ones minimized or in the Dock.
    typealias Windows = AppWindowsState
    /// The window the person sees of `pid`, read through Accessibility, bounded so a busy program does not hold the caller.
    /// Without the permission to read it, the answer is `.shown`: an application that may have its window is never asked for another.
    static func state(of pid: pid_t) -> Windows {
        guard pid > 0, AXIsProcessTrusted() else { return .shown }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.2)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], !windows.isEmpty else { return .none }
        var hasShown = false
        for window in windows {
            var minimized: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized)
            if (minimized as? Bool) != true { hasShown = true; break }
        }
        return hasShown ? .shown : .minimized
    }

    /// The same window back from the Dock: a minimized window is unminimized (`kAXMinimizedAttribute`).
    static func unminimize(_ pid: pid_t) -> Bool {
        guard pid > 0, AXIsProcessTrusted() else { return false }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.2)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return false }
        var did = false
        for window in windows {
            var minimized: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized) == .success,
                  (minimized as? Bool) == true else { continue }
            if AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success { did = true }
        }
        return did
    }

    /// Sends the reopen Apple event (`rapp`, `aevt`) to the running process, as a click on its Dock icon does. False when the event could not be
    /// formed or sent. The event is not waited on: the window is waited for by its own notification (`waitForWindow`).
    static func reopen(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                                           targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        do {
            try event.sendEvent(options: .noReply, timeout: 0.5)
            return true
        } catch {
            return false
        }
    }

    /// Waits until `pid` shows a window, by the AX notification that one was created and by the window already there when it comes back from
    /// the Dock: never by a fixed pause. `timeout` is only the ceiling. True when a window is shown by then.
    static func waitForWindow(of pid: pid_t, timeout: Duration = .milliseconds(1_500)) async -> Bool {
        if state(of: pid) == .shown { return true }
        let (signals, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(4))
        let observation = observeWindowCreated(pid: pid, notify: { continuation.yield() })
        defer { observation?.stop() }
        // A window may have come between the first look and the observer being installed.
        if state(of: pid) == .shown { continuation.finish(); return true }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in signals where state(of: pid) == .shown { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            // The stream is ended before the waiting task is cancelled: one waiting on it never wakes otherwise, and the group would wait for it.
            continuation.finish()
            group.cancelAll()
            return first || state(of: pid) == .shown
        }
    }

    /// Installs an `AXObserver` on `pid` for `AXWindowCreated` (and `AXUIElementShow`-like activation through the application), asking `notify` on
    /// its own run loop. Nil when it could not be installed: the caller still has the ceiling.
    private static func observeWindowCreated(pid: pid_t, notify: @escaping @Sendable () -> Void) -> Observation? {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier, AXIsProcessTrusted() else { return nil }
        var observer: AXObserver?
        guard AXObserverCreate(pid, windowCreatedCallback, &observer) == .success, let observer else { return nil }
        let context = WindowObservationContext(notify: notify)
        let pointer = Unmanaged.passRetained(context).toOpaque()
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.2)
        let added = AXObserverAddNotification(observer, application, kAXWindowCreatedNotification as CFString, pointer)
        guard added == .success || added == .notificationAlreadyRegistered else {
            Unmanaged<WindowObservationContext>.fromOpaque(pointer).release()
            return nil
        }
        return Observation(observer: observer, context: pointer)
    }

    /// A run loop of its own for one observer, so the caller's thread is never the one that has to pump it.
    private final class Observation: @unchecked Sendable {
        private final class State: @unchecked Sendable {
            let observer: AXObserver
            let source: CFRunLoopSource
            let runLoop = MacLockedState<CFRunLoop?>(nil)
            let ready = DispatchSemaphore(value: 0)
            let finished = DispatchSemaphore(value: 0)
            init(observer: AXObserver) {
                self.observer = observer
                source = AXObserverGetRunLoopSource(observer)
            }
        }
        private let state: State
        private let context: UnsafeMutableRawPointer
        private let thread: Thread

        init(observer: AXObserver, context: UnsafeMutableRawPointer) {
            let state = State(observer: observer)
            self.state = state
            self.context = context
            let thread = Thread {
                let runLoop = CFRunLoopGetCurrent()
                state.runLoop.withValue { $0 = runLoop }
                CFRunLoopAddSource(runLoop, state.source, .defaultMode)
                state.ready.signal()
                CFRunLoopRun()
                state.finished.signal()
            }
            self.thread = thread
            thread.name = "Versailles window reopen observer"
            thread.qualityOfService = .userInitiated
            thread.start()
        }

        func stop() {
            // Waits for the run loop to be there, or for the thread to have ended before it was added: stopping nothing leaves it running.
            state.ready.wait()
            if let runLoop = state.runLoop.withValue({ $0 }) {
                CFRunLoopStop(runLoop)
                state.runLoop.withValue { $0 = nil }
            }
            state.finished.wait()
            withExtendedLifetime(state) {}
            Unmanaged<WindowObservationContext>.fromOpaque(context).release()
        }
    }

    private final class WindowObservationContext: @unchecked Sendable {
        let notify: @Sendable () -> Void
        init(notify: @escaping @Sendable () -> Void) { self.notify = notify }
    }

    private static let windowCreatedCallback: AXObserverCallback = { _, _, _, refcon in
        guard let refcon else { return }
        Unmanaged<WindowObservationContext>.fromOpaque(refcon).takeUnretainedValue().notify()
    }
}

/// What an application already running is asked for its window, with fakes for tests.
public enum AppWindowsState: Equatable, Sendable { case none, minimized, shown }

/// The operations `WorkspaceApplicationController.open` does for an application that was already running, with fakes for tests.
public struct AppWindowReturning: Sendable {
    var state: @Sendable (pid_t) -> AppWindowsState
    var reopen: @Sendable (pid_t) -> Bool
    var unminimize: @Sendable (pid_t) -> Bool
    var waitForWindow: @Sendable (pid_t) async -> Bool
    var newWindow: @Sendable (AppRef) async -> Bool

    public init(
        state: @escaping @Sendable (pid_t) -> AppWindowsState,
        reopen: @escaping @Sendable (pid_t) -> Bool,
        unminimize: @escaping @Sendable (pid_t) -> Bool,
        waitForWindow: @escaping @Sendable (pid_t) async -> Bool,
        newWindow: @escaping @Sendable (AppRef) async -> Bool
    ) {
        (self.state, self.reopen, self.unminimize, self.waitForWindow, self.newWindow) = (state, reopen, unminimize, waitForWindow, newWindow)
    }

    public static let live = AppWindowReturning(
        state: { AXAppWindows.state(of: $0) },
        reopen: { AXAppWindows.reopen($0) },
        unminimize: { AXAppWindows.unminimize($0) },
        waitForWindow: { await AXAppWindows.waitForWindow(of: $0) },
        newWindow: { await AXMenuCommand().pressMenuItem(titledAnyOf: ["New Window", "Nova Janela"], in: $0, timeout: .milliseconds(400)) != .notPressed }
    )

    /// Makes sure a running application with no window in sight gets one: the one kept minimized comes back, one with none gets it from the
    /// reopen event, or from its "New Window" item when that brings none. Throws the one sentence of no window when it has none after that.
    func ensureWindow(of app: AppRef, named name: String) async throws {
        switch state(app.pid) {
        case .shown: return
        case .minimized:
            _ = unminimize(app.pid)
            guard await waitForWindow(app.pid) else {
                throw VersaillesError.providerUnavailable(ApplicationOpenFailure.noWindowReason(name))
            }
        case .none:
            // The reopen event first (a click on the Dock icon), and its "New Window" item only when no window comes.
            _ = reopen(app.pid)
            guard await waitForWindow(app.pid) else {
                _ = await newWindow(app)
                guard await waitForWindow(app.pid) else {
                    throw VersaillesError.providerUnavailable(ApplicationOpenFailure.noWindowReason(name))
                }
                return
            }
        }
    }
}

/// What the Mac tells of a running application's window: in `AppWindowReturning.live`, and by fakes in the tests.
extension AXAppWindows {
    /// A window of the application in sight (not minimized nor in the Dock), one minimized only, or none at all. Nil when Accessibility cannot tell:
    /// for the decision that means the window is taken to be there, and nothing is opened twice.
    static func hasWindow(_ pid: pid_t) -> Bool? {
        guard pid > 0, AXIsProcessTrusted() else { return nil }
        return state(of: pid) == .shown
    }}
