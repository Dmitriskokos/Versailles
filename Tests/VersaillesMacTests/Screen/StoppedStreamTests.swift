import Foundation
import ObjectiveC
import ScreenCaptureKit
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport
@testable import VersaillesMac

/// Stands in for the system: the start and stop of `SCStream` are replaced while the test runs, so nothing is
/// captured and nothing is asked of the person.
private final class FakeSystemStream: Sendable {
    typealias Done = @convention(block) (NSError?) -> Void
    let starts = MacLockedState<[Done]>([])
    let stops = MacLockedState(0)

    func whileReplaced(_ body: () async throws -> Void) async rethrows {
        let start: @convention(block) (AnyObject, Done?) -> Void = { [starts] _, done in
            if let done { starts.withValue { $0.append(done) } }
        }
        let stop: @convention(block) (AnyObject, Done?) -> Void = { [stops] _, done in
            stops.withValue { $0 += 1 }
            done?(nil)
        }
        let add: @convention(block) (AnyObject, AnyObject, Int, AnyObject?, UnsafeMutableRawPointer?) -> Bool = { _, _, _, _, _ in true }
        let remove: @convention(block) (AnyObject, AnyObject, Int, UnsafeMutableRawPointer?) -> Bool = { _, _, _, _ in true }
        let replaced = [
            ("startCaptureWithCompletionHandler:", start as Any),
            ("stopCaptureWithCompletionHandler:", stop as Any),
            ("addStreamOutput:type:sampleHandlerQueue:error:", add as Any),
            ("removeStreamOutput:type:error:", remove as Any),
        ].map { name, block in
            let method = class_getInstanceMethod(SCStream.self, NSSelectorFromString(name))!
            return (method, method_setImplementation(method, imp_implementationWithBlock(block)))
        }
        defer { for (method, original) in replaced { method_setImplementation(method, original) } }
        try await body()
    }
}

struct StoppedStreamTests {
    /// The sequence of `frames(_:).onTermination`: the start is cancelled and the session stopped before the
    /// system answers. A capture that then starts has to be stopped.
    @Test(.timeLimit(.minutes(1))) func stoppedWhileStartingStopsTheSystemStream() async throws {
        let system = FakeSystemStream()
        try await system.whileReplaced {
            let (_, frames) = AsyncThrowingStream<ScreenFrame, any Error>.makeStream()
            let session = ScreenStreamSession(
                filter: (SCContentFilter.self as NSObject.Type).init() as! SCContentFilter, outputSize: (64, 64),
                config: CaptureConfiguration(
                    maxDimension: 64, format: .jpeg(quality: 0.5), idleFPS: 1, activeFPS: 2, changeThreshold: 0,
                    excludeOwnWindows: true, showsCursor: false),
                display: DisplayID(rawValue: 1), frameInPoints: Rect(x: 0, y: 0, width: 64, height: 64),
                processor: ScreenFrameProcessor(ids: ScreenFrameIDAllocator()),
                emitter: ScreenStreamEmitter(continuation: frames), clock: HandClock())
            let startup = Task { try await session.start(activity: .active) }
            try await waitUntil("start was asked of the system") { !system.starts.read { $0.isEmpty } }
            startup.cancel()
            let stopping = Task { await session.stop() }
            try await Task.sleep(for: .milliseconds(200))  // the system is still starting
            system.starts.read { $0 }[0](nil)  // and now says that capture is running
            _ = await startup.result
            await stopping.value
            #expect(system.stops.read { $0 } == 1)
        }
    }
}
