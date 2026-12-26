import CWinNative
import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime

/// What the voice keeps between sessions.
final class LinuxVoiceSession: Sendable {
    let hold = LinuxHoldToTalk()
    let invocation = LinuxInvocation()
    let liveSpeech = LinuxLiveSpeech()

    private struct State {
        var isAway = false
        var locks = 0
        /// So far, and the ones whose microphone is on its way.
        var presses = 0, opening = 0
        var test: (any AudioInput)?
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// The screen is locked: no microphone opens, whoever asks.
    var isAway: Bool { presence == nil }
    /// How many times it was: what was asked before one of them is not done after it.
    var locks: Int { state.withLock { $0.locks } }
    /// ``locks``, or nil while it is.
    var presence: Int? { state.withLock { $0.isAway ? nil : $0.locks } }
    /// ``locks`` when the request under way was said, if that was before it began. Only around the request: a task that outlives it
    /// would be refused after the next lock.
    @TaskLocal static var asked: Int?
    /// Somebody is here, and nobody locked the screen since `asked`. The session asks it as it begins and before what it does
    /// (`SessionCoordinator.Dependencies.confirmPresent`).
    func isPresent(since asked: Int? = LinuxVoiceSession.asked) -> Bool {
        presence.map { asked == nil || asked == $0 } ?? false
    }

    /// Returns the microphone of the test in Settings, for whoever locks to close.
    func leave() -> (any AudioInput)? {
        state.withLock {
            ($0.isAway, $0.locks) = (true, $0.locks + 1)
            defer { $0.test = nil }
            return $0.test
        }
    }

    func comeBack() { state.withLock { $0.isAway = false } }

    /// The person asks with the key, and until ``pressIsOver()`` their microphone is on its way. What was heard before it is no part of
    /// the request.
    func pressBegins(_ tail: MicrophoneTail) {
        state.withLock {
            ($0.presses, $0.opening) = ($0.presses + 1, $0.opening + 1)
            tail.beginAtThePress()
        }
    }
    func pressIsOver() { state.withLock { $0.opening -= 1 } }
    var presses: Int { state.withLock { $0.presses } }

    /// For a call by the name, whose request may begin before now: `begin` says from when. False: the person pressed the key since
    /// `presses`, and that microphone would give what only this computer may hear.
    func nameGoesFirst(since presses: Int, _ begin: () -> Void) -> Bool {
        state.withLock {
            guard $0.opening == 0, $0.presses == presses else { return false }
            begin()
            return true
        }
    }

    /// False: nobody is there to see that the microphone is open.
    func testBegins(with microphone: any AudioInput) -> Bool {
        state.withLock {
            guard !$0.isAway else { return false }
            $0.test = microphone
            return true
        }
    }

    /// False: the screen locked meanwhile, and what it heard is nobody's.
    func testEnded() -> Bool {
        state.withLock {
            defer { $0.test = nil }
            return $0.test != nil
        }
    }
}

/// The microphone of the session. Behind a locked screen it does not open, whoever asks and however late: a recognizer may take a
/// while to get ready, and the screen lock meanwhile.
struct MicrophoneWhileHere: AudioInput {
    let base: any AudioInput
    let isAway: @Sendable () -> Bool

    var level: AsyncStream<Float> { base.level }
    var latency: Duration { base.latency }
    func start(_ configuration: AudioInputConfiguration) async throws -> AsyncThrowingStream<AudioChunk, Error> {
        guard !isAway() else { throw CancellationError() }
        return try await base.start(configuration)
    }
    func stop() async { await base.stop() }
}

// The voice of the session: what hears and says the answers, and what the person does with them.
extension WindowsSessionAssembly {
    // MARK: - In a session

    func connectVoice(to dependencies: inout SessionCoordinator.Dependencies) {
        dependencies.measureVoice = { [weak self] in await self?.whoSaid($0, at: $1) }
        dependencies.voiceFailureMessage = { LinuxSpeech.whyItFailed($0) }
        // Behind a locked screen no microphone opens and no request begins.
        dependencies.confirmPresent = { [voiceSession] in voiceSession.isPresent() }
    }

    /// What the voice decides of a session besides its ports.
    func connectVoice(to configuration: inout SessionCoordinatorConfiguration) {
        // The microphone of a question opens by itself. With nobody on this computer to hear it, the question stays written.
        configuration.reopenListeningOnAsk = hearsHere
    }

    /// The voice of one session, and what listens beside it while a request runs.
    func makeVoice(over registry: ProviderRegistry) async -> (voice: CalledVoiceIO, stopListener: StopOnlyListener?) {
        let reserve = await registry.speechToTextProvider(), parakeet = parakeetInUse()
        let local = parakeet.map { WindowsParakeetProvider(hear: $0.read, reserve: reserve, prepare: $0.prepare) }
        let speechToText = local ?? reserve ?? UnavailableSpeechToTextProvider()
        let textToSpeech = await registry.textToSpeechProvider() ?? systemVoice()
        let recognizer = HeardSinceTheLock(base: OnlyTheRequestLeaves(asked: speechToText, waiting: hearsHere ? local?.onlyHere : nil),
                                           presence: { [voiceSession] in voiceSession.presence })
        let voice = CalledVoiceIO(VoicePipeline(dependencies: .init(
            audioInput: listening.requests,
            speechToText: recognizer,
            textToSpeech: textToSpeech,
            audioOutput: assistantSpeakers,
            hostTime: { WindowsAudioInput.hostTimeNanos() },
            releasedAt: { [tail] in tail.releasedAt },
            voiceHeard: { MicrophoneVoiceMemory().learn($0) }
        )), soundPlaying: { CoreAudioPlaybackProbe.anotherProcessIsAudible() != false },
            isRequest: { [weak self, accessibility] words, soundPlaying in
                if self?.isForTheConversation(words, soundPlaying: soundPlaying) == true { return true }
                // As the Mac's open window: what that rule refused may be written on something to click in front.
                guard !soundPlaying else { return false }
                return await Self.answers(before: { try? await Task.sleep(for: .milliseconds(250)) }) {
                    await NamedInFront.isNamed(words, by: accessibility)
                }
            },
            measure: { [weak self] in await self?.whoSaid($0.text, at: $0.wordTimes) },
            isItsTargetHere: { [weak self] in await self?.hasItsTarget($0, measured: $1) == true },
            wordsCount: { [uiHost] in uiHost?.invocationGivesWay() ?? true }, recognizer: recognizer)
        // While a request runs, the same microphone hears only what stops it, and over a question its answer. Only with a
        // recognizer on this computer: nobody asked for that sound to go anywhere.
        let stopListener = parakeet.map { engine in
            StopOnlyListener(
                audioInput: listening.commands, recognizer: ParakeetSentences(hear: engine.read),
                mayOpenMicrophone: { [voiceSession] in !voiceSession.isAway && versailles_win_has_microphone() != 0 },
                names: { WakePhraseDetector(settings: .load()) }, diagnostics: { WindowsTrace.log($0) },
                hostTime: { WindowsAudioInput.hostTimeNanos() }, onCommand: { [tail] in tail.begin() })
        }
        stateLock.withLock {
            (calledVoice, canListen, self.stopListener) = (voice, !(speechToText is UnavailableSpeechToTextProvider), stopListener)
        }
        return (voice, stopListener)
    }

    /// What the voice does as the session goes from one state to another, until it ends.
    func follow(_ coordinator: SessionCoordinator, _ events: AsyncStream<AgentEvent>) -> Task<Void, Never> {
        let conversation = stateLock.withLock { calledVoice }.map { openConversation(over: $0, coordinator) }
        return Task {
            for await event in events {
                await conversation?.handle(event)
                if case let .stateChanged(state) = event {
                    if state != .idle { prepareAnswer() }
                    await names?.changed(to: state)
                }
            }
            await conversation?.end()
        }
    }

    // MARK: - What the person does

    /// What the person did with the voice, the bar and the keys. The rest of `WindowsUIAction` is not of the voice.
    public func heard(_ action: WindowsUIAction) {
        switch action {
        case .hotkeyPressed:
            let opening = hearsSpeech ? openAtThePress() : nil
            uiHost?.showInvocation(focusVoice: opening != nil)
            if let opening { Task { await listenForTheBar(opening) } }
        case let .shortcut(phase, at): voiceSession.hold.keys(phase, at: at)
        case .invocationOpened: personCalled()
        case .invocationListeningStopped: Task { await endListening() }
        case .invocationTextSubmitted(let text): Task { await submitText(text) }
        case .invocationVoiceToggle: Task { await toggleListening() }
        case .stopRequested: Task { await interrupt() }
        case .personLeft:
            // Before the task has its turn: nothing opens meanwhile.
            let test = voiceSession.leave()
            Task { await close(test) }
        case .personReturned:
            voiceSession.comeBack()
            Task { await tellTheName() }
        default: break
        }
    }

    /// Starts a voice listening turn. Whoever asks for it says when the request begins (`LinuxVoiceSession.pressBegins`).
    private func startListening() async {
        await ensureSession()
        guard hearsSpeech else { return await sayThereIsNoVoice() }
        await stateLock.withLock { calledVoice }?.press { await currentSession()?.beginListening(locale: nil) }
    }

    /// Before the microphone: with nothing to understand it, opening it would only end in "couldn't start listening".
    func sayThereIsNoVoice() async {
        uiHost?.overlayShow(stateCode: WindowsOverlay.stateCode(for: .error),
                            detail: appText("Baixe uma voz em Configurações › Voz", "Download a voice in Settings › Voice"))
        try? await Task.sleep(for: .seconds(6))
        if await currentSession()?.state == .idle { uiHost?.overlayHide() }
    }

    /// There is a recognizer for what the person says.
    public var hearsSpeech: Bool { stateLock.withLock { canListen } }

    /// There is a model on this computer for the language of the person: only it may hear what nobody asked to be heard.
    var hearsHere: Bool { voiceModels.inUse != nil && WindowsParakeetProvider.knows(Self.speechLocale()) }

    /// The bar opened to speak or type: listens at once, unless a request is under way. A reply read aloud gives way.
    public func listenForTheBar() async { await listenForTheBar(openAtThePress()) }

    private func listenForTheBar(_ opening: Task<Void, Never>) async {
        defer { voiceSession.pressIsOver() }
        await ensureSession()
        // Still open from the last request: this is a new one.
        await endListening()
        if let session = currentSession() {
            let state = await session.state, isReadingAloud = await session.isReadingAloud
            if [.idle, .interrupted, .error].contains(state) || isReadingAloud { return await startListening() }
        }
        await opening.value
        await listening.closeIfUnused()
    }

    /// Now, and not when the bar and the session are ready: the person speaks with the key. ``listenForTheBar(_:)`` ends what begins here.
    private func openAtThePress() -> Task<Void, Never> {
        voiceSession.pressBegins(tail)
        return Task {
            guard hearsSpeech, !voiceSession.isAway else { return }
            parakeetInUse()?.prepare()
            // As `VoicePipeline` opens it: with something else, it would close and open again.
            await listening.openAhead(VoiceInputSettings.load().inputConfiguration(
                format: AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)))
            // The screen locked meanwhile, and whoever locks found nothing open to close.
            if voiceSession.isAway { await listening.closeIfUnused() }
        }
    }

    /// The person types instead, or closed the bar: the microphone closes, and nothing is told to be interrupted.
    public func endListening() async {
        guard let session = currentSession(), await session.state == .listening else { return }
        stateLock.withLock { calledVoice }?.endConversation()
        await session.endListening()
    }

    /// The screen locked. Nothing is heard behind it, where nothing shows that the microphone is open, and nothing is read
    /// aloud. The request under way ends: it does not go on when somebody comes back, nor leaves them its question.
    public func personLeft() async { await close(voiceSession.leave()) }

    private func close(_ test: (any AudioInput)?) async {
        await test?.stop()
        recentRequest.conversation.forget()
        recentRequest.forget()
        stateLock.withLock { calledVoice }?.endConversation()
        await tellTheName()
        await stateLock.withLock { stopListener }?.close()
        let voice = stateLock.withLock { calledVoice }
        await voice?.stopSpeaking()
        // After a request it stays open for the next one, when no request is there to be interrupted.
        await voice?.stopListening()
        await listening.closeIfUnused()
        await currentSession()?.interrupt(source: .safety)
    }

    /// The person is back, and what is shown is seen.
    public func personReturned() async {
        voiceSession.comeBack()
        await tellTheName()
    }

    /// As it is now: the screen may have been unlocked before this had its turn.
    private func tellTheName() async {
        if voiceSession.isAway { await names?.personLeft() } else { await names?.personReturned() }
    }

    /// Stops voice listening (and any active turn) back to idle.
    public func stopListening() async {
        await currentSession()?.interrupt(source: .ui)
    }

    /// Listening when idle/thinking, stopped when listening.
    public func toggleListening() async {
        voiceSession.pressBegins(tail)
        defer { voiceSession.pressIsOver() }
        if await currentSession()?.state == .listening {
            await stopListening()
        } else {
            await startListening()
        }
    }

    // MARK: - Who said it, and to whom

    func openConversation(over voice: CalledVoiceIO, _ coordinator: SessionCoordinator) -> OpenConversation {
        OpenConversation(
            voice: voice,
            session: .init(listen: { [uiHost] in
                guard await coordinator.listenAgain() else { return false }
                uiHost?.overlayShow(stateCode: WindowsOverlay.stateCode(for: .listening), detail: appText("Pode continuar a falar", "You can keep talking"))
                return true
            }, close: { await coordinator.endListening() }),
            window: { [weak self] in self?.openWindow(WakeSettings.load()) },
            volume: { [listeningVolume] in $0 ? listeningVolume.listeningBegan() : listeningVolume.listeningEnded() })
    }

    /// How long the microphone stays open after a request. Nil: it closes, by choice or with nobody on this computer to hear it.
    func openWindow(_ settings: WakeSettings) -> Duration? { settings.followUpEnabled && hearsHere ? settings.listeningDuration : nil }

    /// Whether words heard after the request, in the microphone still open, are for the assistant: the Mac's own rule,
    /// given what was just said, answered and asked back.
    func isForTheConversation(_ words: String, soundPlaying: Bool) -> Bool {
        guard let fastPath = stateLock.withLock({ fastPath }) else { return false }
        return recentRequest.accepts { [recentRequest] line in
            HeardVoice.isForTheConversation(words, fastPath: fastPath, locale: Self.speechLocale(), soundPlaying: soundPlaying,
                                            names: WakePhraseDetector(settings: .load()), lastActionLine: line,
                                            conversation: recentRequest.conversation, question: recentRequest.question())
        }
    }

    /// What `ask` answers, or no when `limit` ends first: the words said next wait behind it.
    static func answers(before limit: @escaping @Sendable () async -> Void, _ ask: @escaping @Sendable () async -> Bool) async -> Bool {
        let (answers, answer) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let asking = Task { answer.yield(await ask()) }
        let waiting = Task { await limit(); answer.finish() }
        defer { asking.cancel(); waiting.cancel() }
        return await answers.first { _ in true } ?? false
    }

    /// The Mac's own rule for an order heard over sound that nobody can tell who gave.
    func hasItsTarget(_ words: String, measured: MeasuredVoice) async -> Bool {
        guard let fastPath = stateLock.withLock({ fastPath }) else { return false }
        return await HeardVoice.hasItsTarget(words, measured: measured, on: TargetHere(applications: resolver, reader: accessibility),
                                             fastPath: fastPath, locale: Self.speechLocale())
    }

    /// What played is read by the reader of the microphone: a video in another language becomes the same wrong words only when the
    /// same one hears both.
    func whoSaid(_ words: String, at times: [UInt64]?) async -> MeasuredVoice? {
        await NativeMicrophone.whoSaid(words, at: times, read: parakeetInUse().map {
            ParakeetReader(hear: $0.read, reserve: nil, locale: Self.speechLocale()).readWhatPlayed
        })
    }

    // MARK: - What hears and what speaks

    /// The model chosen for this computer. With none in use, it leaves the memory.
    func parakeetInUse() -> WindowsParakeet? {
        let folder = voiceModels.inUse.flatMap(voiceModels.folder(of:))
        return stateLock.withLock {
            if parakeet?.folder != folder { parakeet = folder.map { WindowsParakeet(folder: $0) } }
            return parakeet
        }
    }

    /// Says the answers when no provider does.
    func systemVoice() -> any TextToSpeechProvider {
        let folder = answerVoices.flatMap { voices in voices.inUse.flatMap(voices.folder(of:)) }
        let natural = stateLock.withLock {
            if answerVoice?.folder != folder { answerVoice = folder.map { LinuxAnswerVoice(folder: $0) } }
            return answerVoice
        }
        if let natural { return natural }
        return WindowsSapiTextToSpeechProvider()
    }

    /// A request began, and its answer may be spoken.
    func prepareAnswer() {
        stateLock.withLock { silentMode ? nil : answerVoice }?.prepare(Self.speechLocale())
    }
}
