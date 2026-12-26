import Foundation
import Testing
import VersaillesCore
import VersaillesRuntime
@testable import VersaillesWindows

@Suite("Windows installed applications monitor")
struct WindowsInstalledApplicationsMonitorTests {
    private final class Reading: @unchecked Sendable {
        private let lock = NSLock()
        private var apps: [InstalledApp]
        private(set) var count = 0

        init(_ apps: [InstalledApp]) { self.apps = apps }

        func read() -> [InstalledApp] {
            lock.withLock {
                count += 1
                return apps
            }
        }

        func replace(_ apps: [InstalledApp]) {
            lock.withLock { self.apps = apps }
        }

        var reads: Int { lock.withLock { count } }
    }

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var instant = ContinuousClock.now

        var now: ContinuousClock.Instant { lock.withLock { instant } }
        func advance(_ duration: Duration) { lock.withLock { instant = instant.advanced(by: duration) } }
    }

    private let notepad = InstalledApp(displayName: "Notepad", bundleID: "test.notepad", path: "C:\\notepad.exe")
    private let editor = InstalledApp(displayName: "Editor", bundleID: "test.editor", path: "C:\\editor.exe")

    @Test(.timeLimit(.minutes(1))) func updatesPublishANewAppAfterRefresh() async {
        let catalog = InstalledAppsCatalog(initialApps: [notepad])
        let reading = Reading([notepad, editor]), clock = Clock()
        let monitor = WindowsInstalledApplicationsMonitor(catalog: catalog, read: reading.read, now: { clock.now })
        // Subscribed before the refresh: one that ends first would leave nothing to wait for.
        let updates = monitor.updates()
        let received = Task {
            var snapshots: [[InstalledApp]] = []
            for await apps in updates {
                snapshots.append(apps)
                if snapshots.count == 2 { break }
            }
            return snapshots
        }
        monitor.refresh()
        let snapshots = await received.value
        #expect(snapshots == [[notepad], [editor, notepad]])
        #expect(reading.reads == 1)
    }

    @Test(.timeLimit(.minutes(1))) func refreshIsLimitedAndUnchangedAppsAreNotPublishedAgain() async {
        let catalog = InstalledAppsCatalog(initialApps: [notepad])
        let reading = Reading([notepad]), clock = Clock()
        let monitor = WindowsInstalledApplicationsMonitor(catalog: catalog, read: reading.read, now: { clock.now })
        monitor.refresh()
        await monitor.currentReading?.value
        monitor.refresh()
        #expect(reading.reads == 1)
        clock.advance(.seconds(5))
        monitor.refresh()
        await monitor.currentReading?.value
        #expect(reading.reads == 2)
        #expect(catalog.snapshot() == [notepad])
    }

    /// Whoever waited for a reading finds it over. Cleared by something that ran later, a request made at once was lost.
    @Test(.timeLimit(.minutes(1))) func aRequestRightAfterAReadingIsNotLost() async {
        // The bad order is a race: over and over, it shows.
        for _ in 1...50 {
            let clock = Clock(), reading = Reading([notepad]), release = DispatchSemaphore(value: 0)
            let monitor = WindowsInstalledApplicationsMonitor(catalog: InstalledAppsCatalog(), read: {
                // The first one is held, and never for ever.
                if reading.reads == 0 { _ = release.wait(timeout: .now() + 10) }
                return reading.read()
            }, now: { clock.now })
            // Asked from a task of low priority: what the monitor leaves to run after the reading gets the same, and
            // whoever waits here for the reading goes first. Not awaited by its handle, which would raise its priority.
            await withCheckedContinuation { (asked: CheckedContinuation<Void, Never>) in
                _ = Task.detached(priority: .utility) {
                    monitor.refresh()
                    asked.resume()
                }
            }
            let first = monitor.currentReading
            release.signal()
            await first?.value
            clock.advance(.seconds(5))
            monitor.refresh()
            await monitor.currentReading?.value
            #expect(reading.reads == 2)
            if reading.reads != 2 { break }
        }
    }

    /// Whoever calls waits for the first reading, which cannot stand behind everything else the computer does.
    @Test(.timeLimit(.minutes(1))) func theFirstReadingIsNotOfALowPriority() async {
        let priority = OSAllocatedUnfairLock<TaskPriority?>(initialState: nil)
        let monitor = WindowsInstalledApplicationsMonitor(catalog: InstalledAppsCatalog(), read: {
            priority.withLock { $0 = Task.currentPriority }
            return []
        })
        monitor.refresh()
        await monitor.firstReading?.value
        #expect(priority.withLock { $0 } == .userInitiated)
    }

    @Test(.timeLimit(.minutes(1))) func aSessionDoesNotWaitForALaterReading() async {
        let clock = Clock(), reads = OSAllocatedUnfairLock(initialState: 0), later = DispatchSemaphore(value: 0)
        let isOver = OSAllocatedUnfairLock(initialState: false)
        let monitor = WindowsInstalledApplicationsMonitor(catalog: InstalledAppsCatalog(), read: {
            if reads.withLock({ $0 += 1; return $0 }) == 2 {
                // Held on purpose, and never for ever.
                _ = later.wait(timeout: .now() + 10)
                isOver.withLock { $0 = true }
            }
            return []
        }, now: { clock.now })
        monitor.refresh()
        await monitor.firstReading?.value
        while monitor.currentReading != nil { try? await Task.sleep(for: .milliseconds(2)) }
        clock.advance(.seconds(5))
        monitor.refresh()
        #expect(monitor.currentReading != nil)
        await monitor.firstReading?.value
        #expect(!isOver.withLock { $0 }, "it waited for a reading nobody needs")
        later.signal()
    }
}
