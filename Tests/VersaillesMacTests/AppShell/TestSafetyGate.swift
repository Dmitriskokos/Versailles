import Foundation
import VersaillesCore
@testable import VersaillesRuntime

extension AgentProcessIdentity {
    /// Clears `pids` for tests with invented foreign apps whose hardcoded PIDs can collide with
    /// the test runner's OS process identifier. Bundle-prefix and process-name checks stay active.
    static let withoutProcessID = AgentProcessIdentity(pids: [])
}

extension SafetyStepGate {
    /// Creates a gate for tests with invented foreign apps without matching the runner's OS PID.
    static func forTests(
        safetyGate: SafetyGate = SafetyGate(),
        taintTracker: TaintTracker = TaintTracker(),
        confirmationTimeout: Duration? = nil,
        preferencesStore: any ConfirmationPreferencesStore = InMemoryConfirmationPreferencesStore(),
        diagnostics: (@Sendable (String) -> Void)? = nil,
        readAround: (@Sendable (ScreenElement) async -> AccessibilitySnapshot?)? = nil,
        longestSecondLook: Duration = .milliseconds(300),
        system: HostSystem = .current,
        requestLedger: RequestLedger = RequestLedger()
    ) -> SafetyStepGate {
        SafetyStepGate(
            safetyGate: safetyGate,
            taintTracker: taintTracker,
            confirmationTimeout: confirmationTimeout,
            ownProcessIdentity: .withoutProcessID,
            preferencesStore: preferencesStore,
            diagnostics: diagnostics,
            readAround: readAround,
            longestSecondLook: longestSecondLook,
            system: system,
            requestLedger: requestLedger
        )
    }
}
