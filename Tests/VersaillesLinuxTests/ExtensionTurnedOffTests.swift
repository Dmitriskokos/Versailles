import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesLinux

/// A step that the extension is gone for: it says so on its way, and refuses what is asked of it after.
private struct HandsAsTheExtensionGoes: StepExecutor {
    let shell: FakeShell
    /// Why it says nobody is there any more; nil when it stays.
    var why: String?
    var isDoneFirst = false

    func executeStep(_ step: ActionStep, approvedTarget: ScreenElement?) async -> ActionExecutionResult {
        if let why {
            shell.tell("presence", #"{"here":false,"why":"\#(why)"}"#)
            // The answer comes after what was said before it, as the refusal of the real one does.
            _ = try? await GnomeShell(bus: shell.way).call("Keys")
        }
        return ActionExecutionResult(step: step, outcome: isDoneFirst ? .success : .failed(reason: "Nobody is at the computer"),
                                     duration: .zero, effectApplied: isDoneFirst)
    }

    func resetInterruptState() async {}
    func stopMonitoring() {}
}

/// An editor with the cursor in its text, so what is dictated is typed with no model.
private struct TextFieldInFront: Observer {
    func currentObservation() async throws -> ObservationUpdate {
        let app = AppRef(bundleID: "org.example.Editor", name: "Editor", pid: 7), id = ElementID(rawValue: "e1")
        let field = ScreenElement(id: id, role: .textArea, rawRole: "text", value: "", frame: Rect(x: 0, y: 0, width: 400, height: 300),
                                  isFocused: true, app: app)
        return ObservationUpdate(snapshot: AccessibilitySnapshot(app: app, elements: [field], capturedAt: Date(), focusedElement: id))
    }
    func reobserve(after action: Action) async throws -> ObservationUpdate { try await currentObservation() }
}

@Suite("The extension turned off in the middle of a request", .timeLimit(.minutes(2)))
struct ExtensionTurnedOffTests {
    private final class Said: Sendable {
        let notices: AsyncStream<String>
        private let heard: AsyncStream<String>.Continuation
        init() { (notices, heard) = AsyncStream.makeStream() }
        func tell(_ notice: (title: String, body: String)) { heard.yield(notice.body) }
        /// Everything the system was asked to say.
        func all() async -> [String] {
            heard.finish()
            var all: [String] = []
            for await body in notices { all.append(body) }
            return all
        }
    }

    private static let notWritten = ExtensionTurnedOff.notice(wasToWrite: true).body
    private static let notFinished = ExtensionTurnedOff.notice(wasToWrite: false).body

    private func session(_ hands: HandsAsTheExtensionGoes, _ said: Said, bench: Bench) async -> WindowsSessionAssembly {
        let assembly = WindowsSessionAssembly(overlay: FakeOverlay(), secrets: bench.secrets, transport: MockHTTPTransport(), configurationStore: bench.store)
        assembly.voiceModels = bench.voice
        assembly.test = .init(observer: TextFieldInFront(), executor: hands, shell: hands.shell.way, tellSystem: { said.tell($0) })
        await assembly.setSilentMode(true)
        await assembly.start()
        await assembly.hasOnly([InstalledApp(displayName: "Calculadora", bundleID: "org.example.Calculator", path: "/usr/bin/true")])
        return assembly
    }

    @Test(arguments: ["escreve bom dia", "write good morning"])
    func theSystemSaysThatTheTextWasNotWritten(_ request: String) async throws {
        let bench = try Bench(saved: []), said = Said()
        defer { bench.end() }
        let assembly = await session(HandsAsTheExtensionGoes(shell: FakeShell(), why: "off"), said, bench: bench)
        await assembly.submitText(request)
        await assembly.stop()
        #expect(assembly.wasLeftUndone)
        #expect(await said.all() == [Self.notWritten])
    }

    @Test(arguments: ["abre a calculadora", "open the calculator"])
    func andThatWhatWritesNothingWasNotFinished(_ request: String) async throws {
        let bench = try Bench(saved: []), said = Said()
        defer { bench.end() }
        let assembly = await session(HandsAsTheExtensionGoes(shell: FakeShell(), why: "off"), said, bench: bench)
        await assembly.submitText(request)
        await assembly.stop()
        #expect(assembly.wasLeftUndone)
        #expect(await said.all() == [Self.notFinished])
    }

    /// A request said by voice reaches the session with nobody waiting for it here.
    @Test func aRequestSaidByVoiceIsToldOfAsWell() async throws {
        let bench = try Bench(saved: []), said = Said()
        defer { bench.end() }
        let assembly = await session(HandsAsTheExtensionGoes(shell: FakeShell(), why: "off"), said, bench: bench)
        let now = Date()
        await assembly.currentSession()?.runTurn(transcript: Transcript(
            id: UUID(), text: "escreve bom dia", isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now, providerID: "windows-parakeet"))
        var notices = said.notices.makeAsyncIterator()
        #expect(await notices.next() == Self.notWritten)
        await assembly.stop()
    }

    /// `run` leaves as soon as its own call here returns: the other caller, the one that heard the session stop, may still be saying it.
    @Test func nobodyTakesItAsSaidWhileTheNoticeIsStillBeingSent() async throws {
        let bench = try Bench(saved: []), said = Said(), held = DispatchSemaphore(value: 0)
        defer { bench.end() }
        let assembly = await session(HandsAsTheExtensionGoes(shell: FakeShell(), why: "off"), said, bench: bench)
        let (sending, isSending) = AsyncStream.makeStream(of: Void.self)
        assembly.test.tellSystem = { notice in
            isSending.yield()
            held.wait()
            said.tell(notice)
        }
        let now = Date()
        let request = Transcript(id: UUID(), text: "escreve bom dia", isFinal: true, locale: "pt-BR", startedAt: now, updatedAt: now,
                                 providerID: "windows-parakeet")
        await assembly.currentSession()?.runTurn(transcript: request)
        var first = sending.makeAsyncIterator()
        await first.next()
        #expect(!assembly.wasLeftUndone)
        let second = Task {
            await assembly.tellWhatWasLeftUndone(of: request)
            return await said.all()
        }
        held.signal()
        #expect(await second.value == [Self.notWritten])
        #expect(assembly.wasLeftUndone)
        await assembly.stop()
    }

    /// Done before it went, a lock of the screen, and a step that fails with the extension there.
    @Test(arguments: [("off", true), ("locked", false), (nil, false)])
    func nothingIsSaidOtherwise(_ why: String?, _ isDoneFirst: Bool) async throws {
        let bench = try Bench(saved: []), said = Said()
        defer { bench.end() }
        let assembly = await session(HandsAsTheExtensionGoes(shell: FakeShell(), why: why, isDoneFirst: isDoneFirst), said, bench: bench)
        await assembly.submitText("escreve bom dia")
        await assembly.stop()
        #expect(!assembly.wasLeftUndone)
        #expect(await said.all().isEmpty)
    }

    @Test func theNoticeIsInBothLanguages() {
        for wasToWrite in [true, false] {
            let portuguese = ExtensionTurnedOff.notice(wasToWrite: wasToWrite, languages: ["pt-BR"])
            let english = ExtensionTurnedOff.notice(wasToWrite: wasToWrite, languages: ["en-US"])
            #expect(portuguese.title != english.title && portuguese.body != english.body)
        }
        #expect(ExtensionTurnedOff.notice(wasToWrite: true, languages: ["pt-BR"]).body.hasPrefix("O texto não foi escrito."))
        #expect(ExtensionTurnedOff.notice(wasToWrite: true, languages: ["en-US"]).body.hasPrefix("The text was not written."))
    }
}
