import Foundation
import Testing
import VersaillesCore
import VersaillesProviders
import VersaillesTestSupport
@testable import VersaillesRuntime

@Suite("InstalledAppPrivacy")
struct InstalledAppPrivacyTests {
    @Test func plannerPromptNeverContainsFullInstalledAppList() async throws {
        let chosen = InstalledApp(
            displayName: "Google Chrome",
            bundleID: "com.google.Chrome",
            path: "/Applications/Google Chrome.app"
        )
        let unchosenNames = [
            "SentinelPrivateVault",
            "SentinelMedicalRecords",
            "SentinelBankDesktop",
            "1Password",
            "Keychain Access",
            "KeePassXC",
            "Safari",
            "Terminal",
        ]
        let unchosen = unchosenNames.enumerated().map { index, name in
            InstalledApp(
                displayName: name,
                bundleID: "com.example.unchosen.\(index)",
                path: "/Applications/\(name).app"
            )
        }
        let catalog = InstalledAppsCatalog(initialApps: [chosen] + unchosen)
        let resolved = try #require(catalog.resolve(command: "abre o chrome"))
        #expect(resolved.bundleID == chosen.bundleID)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let transcript = Transcript(
            id: UUID(),
            text: "abre o chrome",
            isFinal: true,
            locale: "pt-BR",
            startedAt: now,
            updatedAt: now,
            providerID: "test"
        )
        let snapshot = AccessibilitySnapshot(
            app: AppRef(bundleID: "com.apple.finder", name: "Finder", pid: 100),
            windowTitle: "Desktop",
            elements: [],
            capturedAt: now,
            truncated: false,
            focusedElement: nil
        )
        let chosenHistory = [
            JournalEntry(
                id: UUID(),
                stepID: UUID(),
                origin: .fastPath,
                risk: .low,
                redactedLine: try Action.openApplication(name: resolved.displayName).line,
                outcome: .success,
                effectApplied: true,
                duration: .milliseconds(5),
                recordedAt: now,
                undoStrategy: .none(reason: "not reversible")
            ),
        ]

        let builder = PlannerPromptBuilder()
        let request = builder.makeRequest(
            transcript: transcript,
            snapshot: snapshot,
            actionHistory: chosenHistory
        )

        let fullPromptText = request.messages.flatMap { $0.content }.compactMap { part -> String? in
            if case let .text(text) = part { return text }
            return nil
        }.joined(separator: "\n")

        // The chosen app may appear; the unchosen apps must never leak into the prompt.
        #expect(fullPromptText.contains("Google Chrome"))
        #expect(fullPromptText.contains("<user>\nabre o chrome\n</user>"))
        for secretApp in unchosenNames {
            #expect(!fullPromptText.contains(secretApp), "Prompt leaked unchosen app: \(secretApp)")
        }

        let generator = FakeGeneratorProvider(events: [
            .textDelta("press escape\n"),
            .finished(GenerationUsage(model: "fake", total: .zero)),
        ])
        let router = TurnRouterEngine(
            fastPath: FastPathEngine(appResolver: catalog),
            generator: generator
        )
        let routedTranscript = Transcript(
            id: UUID(), text: "organiza minhas notas", isFinal: true, locale: "pt-BR",
            startedAt: now, updatedAt: now, providerID: "test"
        )
        let routed = try await router.route(
            transcript: routedTranscript, snapshot: snapshot, screenImage: nil,
            context: RouterSessionContext(sessionOpen: true, actionHistory: chosenHistory), speculated: nil
        )
        if case let .planned(stream, _) = routed { for try await _ in stream {} }
        let captured = generator.recordedRequests()
        #expect(captured.count == 1)
        let routedPromptText = captured.flatMap(\.messages).flatMap(\.content).compactMap { part -> String? in
            if case let .text(text) = part { return text }
            return nil
        }.joined(separator: "\n")
        #expect(routedPromptText.contains("Google Chrome"))
        for secretApp in unchosenNames {
            #expect(!routedPromptText.contains(secretApp), "Router prompt leaked unchosen app: \(secretApp)")
        }
    }
}
