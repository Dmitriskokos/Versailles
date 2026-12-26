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

    private struct State {
        var isAway = false
        var locks = 0
        /// So far, and the ones whose microphone is on its way.
        var presses = 0, opening = 0
        /// How many times the person closed what listens, or was about to.
        var closings = 0
        /// ``closings`` as the shortcut went down, until its request begins.
        var keysDown: Int?
        /// The shortcut went down with somebody here, and did not come up yet.
        var isFollowed = false
        var lastOpening: Task<Bool, Never>?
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
        // What is held is over, and its release may never come.
        defer {
            hold.isHeard()
            invocation.state.withLock { $0.hands }?.heard(.invocationCancelled)
        }
        return state.withLock {
            ($0.isAway, $0.locks, $0.closings) = (true, $0.locks + 1, $0.closings + 1)
            defer { $0.test = nil }
            return $0.test
        }
    }

    func comeBack() { state.withLock { $0.isAway = false } }

    /// The person asks with the key, and until ``pressIsOver()`` their microphone is on its way. What was heard before it is no part of
    /// the request.
    /// `tail`: nil when who followed the keys told it already. Returns ``closings`` as the person asked.
    @discardableResult
    func pressBegins(_ tail: MicrophoneTail?) -> Int {
        defer { hold.isHeard() }
        return state.withLock {
            ($0.presses, $0.opening) = ($0.presses + 1, $0.opening + 1)
            tail?.beginAtThePress()
            guard tail == nil, let keysDown = $0.keysDown else { return $0.closings }
            $0.keysDown = nil
            return keysDown
        }
    }
    func pressIsOver() { state.withLock { $0.opening -= 1 } }
    var isOpening: Bool { state.withLock { $0.opening > 0 } }
    var presses: Int { state.withLock { $0.presses } }

    /// The person closed the bar, typed or asked it to stop: what is still opening is not to listen.
    func closes() { state.withLock { $0.closings += 1 } }
    /// Nobody closed it since the person asked, when there were `closings`.
    func isStillAsked(_ closings: Int) -> Bool { state.withLock { $0.closings == closings } }
    /// Another press has its microphone on its way, or open and waiting.
    var isPressedAgain: Bool { hold.isPressed || state.withLock { $0.opening > 1 } }

    /// Whether the keys are to be followed. Nothing is done of a press behind the locked screen, nor of its release, which may come
    /// after it. Nor of a release after another key joined: the press was already called off.
    func follows(_ phase: ShortcutPhase) -> Bool {
        state.withLock {
            if phase == .pressed { ($0.isFollowed, $0.keysDown) = (!$0.isAway, $0.isAway ? nil : $0.closings) }
            defer { if phase != .pressed { $0.isFollowed = false } }
            return $0.isFollowed
        }
    }

    /// One microphone opens at a time, in the order they were asked for. Whether the last of them listens: with the shortcut pressed
    /// again meanwhile, what the keys do is for that one.
    func opens(_ open: @escaping @Sendable () async -> Bool) async -> Bool {
        var last = state.withLock { state in
            let opening = Task { [before = state.lastOpening] in
                _ = await before?.value
                return await open()
            }
            state.lastOpening = opening
            return opening
        }
        while true {
            let listens = await last.value
            guard let next = state.withLock({ $0.lastOpening }), next != last else { return listens }
            last = next
        }
    }

    /// For a call by the name, whose request may begin before now: `begin` says from when. False: the person pressed the key since
    /// `presses`, and that microphone would give what only this computer may hear.
    func nameGoesFirst(since presses: Int, _ begin: () -> Void) -> Bool {
        state.withLock {
            guard $0.opening == 0, $0.presses == presses, !hold.isPressed else { return false }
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
        let speechToText = test.recognizer ?? local ?? reserve ?? UnavailableSpeechToTextProvider()
        let textToSpeech = await registry.textToSpeechProvider() ?? systemVoice()
        let recognizer = HeardSinceTheLock(base: OnlyTheRequestLeaves(asked: speechToText, waiting: hearsHere ? test.recognizer ?? local?.onlyHere : nil),
                                           presence: { [voiceSession] in voiceSession.presence })
        let voice = CalledVoiceIO(VoicePipeline(dependencies: .init(
            audioInput: listening.requests,
            speechToText: recognizer,
            textToSpeech: textToSpeech,
            audioOutput: assistantSpeakers,
            hostTime: { WindowsAudioInput.hostTimeNanos() },
            releasedAt: { [tail] in tail.releasedAt },
            voiceHeard: { MicrophoneVoiceMemory().learn($0) }
        )), soundPlaying: { [soundPlaying] in soundPlaying() != false },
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
            wordsCount: { [uiHost] in uiHost?.invocationGivesWay() ?? true },
            heard: { [voiceSession] event in voiceSession.invocation.state.withLock { $0.hears }?(event) }, recognizer: recognizer)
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
    func follow(_ coordinator: SessionCoordinator, _ events: AsyncStream<AgentEvent>) async -> Task<Void, Never> {
        let voice = voiceOfTheSession, conversation = voice.map { openConversation(over: $0, coordinator) }
        let tell: @Sendable (AgentState) async -> Void = { [weak self] in
            await conversation?.handle(.stateChanged($0))
            await self?.names?.changed(to: $0)
        }
        voice?.answers(.init(pending: { await coordinator.pendingQuestion }, isAnswer: { await coordinator.isAnswer($0) }))
        if let voice { await actBeforeTheEnd(of: coordinator, over: voice, tell: tell) }
        let said = voice?.events
        followTheHands()
        return Task {
            async let hearing: Void? = if let voice, let said { hear(said, of: voice, for: coordinator) } else { nil }
            for await event in events {
                guard case let .stateChanged(state) = event else {
                    await conversation?.handle(event)
                    continue
                }
                noteSession(state)
                if state != .idle { prepareAnswer() }
                // Between the parts of a sentence it rests and listens again, and the request goes on. Its end is told apart.
                if [.idle, .listening].contains(state), voice?.isMidRequest == true { continue }
                await tell(state)
            }
            await conversation?.end()
            voice?.live = nil
            await hearing
        }
    }

    // MARK: - What the person does

    /// What the person did with the voice, the bar and the keys. The rest of `WindowsUIAction` is not of the voice.
    public func heard(_ action: WindowsUIAction) {
        voiceSession.invocation.state.withLock { $0.hands }?.heard(action)
        switch action {
        case .hotkeyPressed:
            let press = hearsSpeech ? openAtThePress() : nil
            uiHost?.showInvocation(focusVoice: press != nil)
            if let press { Task { await listen(press) } }
        case let .shortcut(phase, at): keys(phase, at: at)
        case .invocationOpened: personCalled()
        case .invocationListeningStopped, .invocationCancelled:
            // Before the task has its turn: the person may press again.
            voiceSession.closes()
            Task { await endWhatListens() }
        case .invocationTextSubmitted(let text):
            voiceSession.closes()
            Task { await submitText(text) }
        case .invocationVoiceToggle:
            let closings = voiceSession.pressBegins(tail)
            Task { await toggleListening(closings) }
        case .stopRequested:
            voiceSession.closes()
            Task { await interrupt() }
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
    private func startListening(held: Bool = false, untilTold: Bool = false) async {
        await ensureSession()
        // Nobody waits for the person to read it.
        guard hearsSpeech else { return _ = Task { await sayThereIsNoVoice() } }
        await voiceOfTheSession?.press(held: held, untilTold: untilTold) { await currentSession()?.beginListening(locale: nil) }
    }

    var voiceOfTheSession: CalledVoiceIO? { stateLock.withLock { calledVoice } }

    /// "Ativar escuta": listens, and goes on listening after each request until it is told otherwise.
    public func listenOn() async {
        await listen(openAtThePress(), untilTold: true)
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
    var hearsHere: Bool { test.recognizer != nil || voiceModels.inUse != nil && WindowsParakeetProvider.knows(Self.speechLocale()) }

    /// The bar opened to speak or type: listens at once, unless a request is under way. A reply read aloud gives way.
    /// False: nothing is listening. `held`: the shortcut is down, and the keys opened the microphone (`WindowsHoldToTalk`).
    @discardableResult
    public func listenForTheBar(held: Bool = false) async -> Bool {
        await listen(held ? Press(closings: voiceSession.pressBegins(nil), opening: nil) : openAtThePress(), held: held)
    }

    /// The person asked to be heard.
    private struct Press: Sendable {
        /// ``LinuxVoiceSession/closes()``, until then.
        let closings: Int
        /// Of the microphone. Nil: the keys opened it.
        let opening: Task<Void, Never>?
    }

    @discardableResult
    private func listen(_ press: Press, held: Bool = false, untilTold: Bool = false) async -> Bool {
        await voiceSession.opens { [self] in
            defer { voiceSession.pressIsOver() }
            await ensureSession()
            // Still open from the last request: this is a new one. What is under way keeps its conversation.
            if let state = await currentSession()?.state, [.listening, .idle, .interrupted].contains(state) { await endWhatListens() }
            // Another key joined, and the keys close it themselves: nothing said since is for the app.
            if held, isCalledOff { return true }
            if let session = currentSession(), !voiceSession.isAway, voiceSession.isStillAsked(press.closings) {
                let state = await session.state, isReadingAloud = await session.isReadingAloud
                if [.idle, .interrupted, .error].contains(state) || isReadingAloud {
                    await startListening(held: held, untilTold: untilTold)
                    if voiceSession.isStillAsked(press.closings) { return await session.state == .listening }
                    // Whoever closed it meanwhile may have found nothing open to close.
                    await endWhatListens()
                }
            }
            await press.opening?.value
            if !voiceSession.isPressedAgain { await listening.closeIfUnused() }
            return false
        }
    }

    /// Now, and not when the bar and the session are ready: the person speaks with the key. ``listen(_:held:untilTold:)`` ends what
    /// begins here.
    private func openAtThePress() -> Press {
        Press(closings: voiceSession.pressBegins(tail), opening: Task {
            guard hearsSpeech, !voiceSession.isAway else { return }
            parakeetInUse()?.prepare()
            // As `VoicePipeline` opens it: with something else, it would close and open again.
            await listening.openAhead(VoiceInputSettings.load().inputConfiguration(
                format: AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)))
            // The screen locked meanwhile, and whoever locks found nothing open to close.
            if voiceSession.isAway { await listening.closeIfUnused() }
        })
    }

    /// The person types instead, or closed the bar: the microphone closes, and nothing is told to be interrupted.
    public func endListening() async {
        voiceSession.closes()
        await endWhatListens()
    }

    private func endWhatListens() async {
        // Before the session is asked: with a part of a sentence running it does not listen, and would once the part is done.
        let voice = voiceOfTheSession
        voice?.endConversation()
        guard let session = currentSession() else { return }
        switch await session.state {
        case .listening: await session.endListening()
        // It opens before the session says so.
        case .idle, .interrupted: if let voice, voice.isOpen { await voice.stopListening() }
        default: break
        }
    }

    /// The screen locked. Nothing is heard behind it, where nothing shows that the microphone is open, and nothing is read
    /// aloud. The request under way ends: it does not go on when somebody comes back, nor leaves them its question.
    public func personLeft() async { await close(voiceSession.leave()) }

    private func close(_ test: (any AudioInput)?) async {
        await test?.stop()
        recentRequest.conversation.forget()
        recentRequest.forget()
        voiceOfTheSession?.endConversation()
        await tellTheName()
        await stateLock.withLock { stopListener }?.close()
        let voice = voiceOfTheSession
        await voice?.stopSpeaking()
        // After a request it stays open for the next one, when no request is there to be interrupted.
        await voice?.stopListening()
        // The rest of a sentence that ran in part.
        await voice?.live?.giveUp()
        await listening.closeIfUnused()
        await currentSession()?.interrupt(source: .safety)
        // With its question gone, what is said to it is nobody's.
        await answerSettles()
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
    public func toggleListening() async { await toggleListening(voiceSession.pressBegins(tail)) }

    private func toggleListening(_ closings: Int) async {
        _ = await voiceSession.opens { [self] in
            defer { voiceSession.pressIsOver() }
            await ensureSession()
            if await currentSession()?.state == .listening {
                await stopListening()
                return false
            }
            guard !voiceSession.isAway, voiceSession.isStillAsked(closings) else { return false }
            await startListening()
            if voiceSession.isStillAsked(closings) { return await currentSession()?.state == .listening }
            await endWhatListens()
            return false
        }
    }

    // MARK: - Who said it, and to whom

    func openConversation(over voice: CalledVoiceIO, _ coordinator: SessionCoordinator) -> OpenConversation {
        OpenConversation(
            voice: voice,
            session: .init(listen: { [uiOverlay] in
                let seconds = WakeSettings.load().followUpSeconds
                // Up before the session listens, so no pill of listening comes first.
                uiOverlay?.showOpenMicrophone(remaining: seconds, total: seconds, ofTheSession: true)
                if await coordinator.listenAgain() { return true }
                uiOverlay?.hideOpenMicrophone()
                return false
            }, close: { await coordinator.endListening() }),
            window: { [weak self] in
                let settings = WakeSettings.load()
                return voice.isUntilTold && self?.hearsHere == true ? settings.listeningDuration : self?.openWindow(settings)
            },
            volume: { [listeningVolume] in
                // The person still talks.
                guard !voice.isMidRequest else { return }
                guard $0 else { return listeningVolume.listeningEnded() }
                // By then the shortcut is held, and is no tap.
                listeningVolume.listeningBegan(after: voice.listensFor == .request(held: true) ? ShortcutHold.tapLimit : .zero)
            })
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
