import CWinNative
import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesLinux

@Suite struct RoomMicrophoneTests {
    /// The real microphone, and what it was asked.
    private final class Real: @unchecked Sendable {
        var opened = 0, closed: [Int] = [], lookedAgain: [Int] = [], isMuted = false
        /// The clock of the device stands still at it, however long a busy machine takes. A test that waits needs one that goes on.
        let now = WindowsAudioInput.hostTimeNanos(), standsStill: Bool
        init(standsStill: Bool = true) { self.standsStill = standsStill }
        /// What waits, and for how many seconds.
        var later: [(Double, @Sendable () -> Void)] = []
        /// Told while it closes: what was still on the way.
        var last: Int16?
        private var calls = versailles_linux_audio_calls(), context: UnsafeMutableRawPointer?

        var device: RoomMicrophone.Device {
            .init(start: { [self] in
                      (calls, context) = ($0, $1)
                      opened += 1
                      return UnsafeMutableRawPointer(bitPattern: opened)
                  },
                  latency: { _ in 30_000_000 }, isMuted: { [self] _ in isMuted },
                  stop: { [self] in
                      if let last { hears(last, at: 99) }
                      closed.append(Int(bitPattern: $0))
                      end(VERSAILLES_WIN_AUDIO_ERR_NONE)
                  },
                  lookAgain: { [self] in lookedAgain.append(Int(bitPattern: $0)) },
                  now: { [self] in standsStill ? now : WindowsAudioInput.hostTimeNanos() }, after: { [self] in later.append(($0, $1)) })
        }

        func opens() { calls.on_open(context) }
        func hears(_ sample: Int16, at moment: UInt64 = 0, over loudspeaker: Int32 = 0, outputs: Int32 = 0) {
            calls.on_block([Int16](repeating: sample, count: PlayedSound.block), nil, nil, 1, loudspeaker, outputs, moment, context)
        }
        func hears(_ samples: [Int16], over played: [Float], at moment: UInt64) { calls.on_block(samples, played, played, 1, 1, 0, moment, context) }
        func moves() { calls.on_moved(40_000_000, context) }
        func end(_ why: Int) {
            guard let context else { return }
            self.context = nil
            calls.on_end(Int32(why), context)
        }
    }

    private final class Ear {
        /// Of the tests that do not look at what was heard: it writes nothing down, for they run at the same time.
        nonisolated(unsafe) static let deaf = Ear(isDeaf: true)
        let isDeaf: Bool
        init(isDeaf: Bool = false) { self.isDeaf = isDeaf }
        var heard: [Int16] = [], moments: [UInt64] = [], errors: [Int32] = []
        var context: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }
    }

    private func listen(_ ear: Ear, to room: RoomMicrophone, atRest: Bool = false) -> NativeMicrophone.Handle? {
        room.start(rate: 16_000, channels: 1, isAtRest: atRest, onChunk: { samples, count, _, _, _, endedAt, context in
            let ear = Unmanaged<Ear>.fromOpaque(context!).takeUnretainedValue()
            guard !ear.isDeaf else { return }
            for block in stride(from: 0, to: Int(count), by: PlayedSound.block) { ear.heard.append(samples![block]) }
            ear.moments.append(endedAt)
        }, onError: { code, _, context in Unmanaged<Ear>.fromOpaque(context!).takeUnretainedValue().errors.append(code) }, context: ear.context)
    }

    @Test func itOpensOnceForAllAndClosesWithTheLast() throws {
        let real = Real(), room = RoomMicrophone(real.device), name = Ear(), request = Ear()
        let one = try #require(listen(name, to: room))
        real.hears(1, at: 16)
        let other = try #require(listen(request, to: room))
        real.hears(2, at: 32)
        #expect(room.latency(one) == 30_000_000 && room.latency(other) == 30_000_000)
        room.stop(one)
        real.hears(3, at: 48)
        #expect(name.heard == [1, 2] && request.heard == [2, 3])
        // Each piece has the moment of the device, and not the one it arrived.
        #expect(name.moments == [16, 32] && request.moments == [32, 48])
        #expect(real.opened == 1 && real.closed.isEmpty)
        room.stop(other)
        #expect(real.closed == [1] && room.latency(other) == 0)
        room.stop(try #require(listen(name, to: room)))
        #expect(real.opened == 2 && real.closed == [1, 2])
    }

    /// The one open for the name may have been told of another microphone late, or never: a request does not wait for that.
    @Test func whoJoinsOneThatIsOpenHasTheChoiceLookedAtAgain() throws {
        let real = Real(), room = RoomMicrophone(real.device)
        _ = try #require(listen(.deaf, to: room, atRest: true))
        #expect(real.lookedAgain.isEmpty, "it has just chosen")
        _ = try #require(listen(.deaf, to: room))
        #expect(real.lookedAgain == [1] && real.opened == 1)
    }

    /// The person chose another one, or unplugged this one: it goes on with the other, and nobody has to open it again.
    @Test func anotherMicrophoneIsTheSameListening() throws {
        let real = Real(), room = RoomMicrophone(real.device), name = Ear()
        let one = try #require(listen(name, to: room))
        real.hears(1)
        real.moves()
        real.hears(2)
        #expect(name.heard == [1, 2] && name.errors.isEmpty && real.opened == 1)
        room.stop(one)
    }

    /// None works any more: who comes next opens it again.
    @Test func whoComesNextOpensTheOneThatEnded() throws {
        let real = Real(), room = RoomMicrophone(real.device), name = Ear(), request = Ear()
        let one = try #require(listen(name, to: room))
        real.end(VERSAILLES_WIN_AUDIO_ERR_DISCONNECTED)
        #expect(name.errors == [8])
        let other = try #require(listen(request, to: room))
        #expect(real.opened == 2)
        real.hears(5)
        #expect(name.heard.isEmpty && request.heard == [5])
        room.stop(one)
        #expect(real.closed == [1])
        room.stop(other)
        #expect(real.closed == [1, 2])
    }

    /// The end of what the person said is on the way when they let go, or waits for what plays.
    @Test func whatWasSaidUntilTheStopIsHeard() throws {
        let real = Real(), room = RoomMicrophone(real.device), request = Ear()
        real.last = 7
        let one = try #require(listen(request, to: room))
        for sample in 1...6 { real.hears(Int16(sample), at: UInt64(sample), over: 1) }
        #expect(request.heard.count == 6 - CleanSpeech.ahead)
        room.stop(one)
        #expect(request.heard.count == 7 && request.moments.last == 99)
    }

    /// The name goes on being listened to: the request that ends waits a moment for what it said over a film.
    @Test func whoLeavesTheOthersHearsWhatItSaidUntilThen() async throws {
        let real = Real(standsStill: false), room = RoomMicrophone(real.device), name = Ear(), request = Ear()
        let one = try #require(listen(name, to: room)), other = try #require(listen(request, to: room))
        let now = WindowsAudioInput.hostTimeNanos()
        real.hears(1, at: now, over: 1)
        #expect(request.heard.isEmpty)
        // A thread of its own, as the real one: the stop holds the one of this test.
        let (spoken, end) = AsyncStream<Void>.makeStream()
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.05)
            for block in 1...20 { real.hears(2, at: now + UInt64(block) * 16_000_000, over: 1) }
            end.finish()
        }
        let began = ContinuousClock.now
        room.stop(other)
        #expect(request.moments.contains { $0 > now } && ContinuousClock.now - began < .milliseconds(190))
        // The real one closes only after its thread said all it had.
        for await _ in spoken {}
        room.stop(one)
    }

    /// Two seconds of somebody over what this computer plays, up to `end`: the words of the last one.
    private func speech(into real: Real, until end: UInt64) -> [UInt64] {
        let block = PlayedSound.block, blocks = 380
        for index in 0..<blocks {
            let samples = index * block..<(index + 1) * block, played = samples.map { FakeMusicMac.music($0) }
            let voice = samples.map { index < 300 ? 0 : 0.3 * FakeMusicMac.music($0 + 9_000_000) * abs(sin(Float($0) / 2_000)) }
            real.hears(zip(samples, voice).map { Int16((0.3 * FakeMusicMac.music($0 - 640) + $1) * 32_767) }, over: played,
                       at: end - UInt64(blocks - 1 - index) * 16_000_000)
        }
        return [70, 50, 30].map { end - $0 * 16_000_000 }
    }

    /// The word that ends the listening is judged right before or right after the microphone closes.
    @Test("the last words are judged after the microphone closes, and their sound is gone once they are", arguments: [true, false])
    func forgottenOnceDecided(closesFirst: Bool) async throws {
        let real = Real(), room = RoomMicrophone(real.device)
        let one = try #require(listen(Ear.deaf, to: room)), words = speech(into: real, until: real.now)
        if closesFirst { room.stop(one) }
        #expect(await room.whoSaid("sim", at: words, read: nil) == .room)
        if !closesFirst {
            #expect(await room.whoSaid("sim", at: words, read: nil) == .room, "still open, it may be asked again")
            room.stop(one)
        }
        #expect(!room.keepsSound)
        // Whoever listened asked, and the question it answers asks again.
        #expect(await room.whoSaid("sim", at: words, read: nil) == .room)
        #expect(await room.whoSaid("não", at: words, read: nil) == nil, "of other words nobody knows")
        #expect(await room.whoSaid("sim", at: words.map { $0 + 1 }, read: nil) == nil)
        room.forgetSound(sparingWhoListens: true)
        #expect(await room.whoSaid("sim", at: words, read: nil) == nil, "nor of these, with the person gone")
    }

    @Test func aSentenceDecidedLateLeavesTheLastOneToBeJudged() async throws {
        let real = Real(), room = RoomMicrophone(real.device), one = try #require(listen(Ear.deaf, to: room))
        // It ended 2 s before the microphone closes.
        let words = speech(into: real, until: real.now - 1_600_000_000)
        room.stop(one)
        #expect(await room.whoSaid("abre a agenda", at: words, read: nil) == .room)
        #expect(room.keepsSound)
    }

    @Test func whatNobodyAsksAboutIsGoneInThreeSeconds() async throws {
        let real = Real(), room = RoomMicrophone(real.device)
        let one = try #require(listen(Ear.deaf, to: room)), words = speech(into: real, until: real.now)
        room.stop(one)
        #expect(real.later.map(\.0) == [3] && room.keepsSound)
        real.later[0].1()
        #expect(!room.keepsSound)
        #expect(await room.whoSaid("sim", at: words, read: nil) == nil)
        // The limit of one that closed before takes nothing from the next one.
        room.stop(try #require(listen(Ear.deaf, to: room)))
        real.later[0].1()
        #expect(room.keepsSound)
    }

    @Test("with nobody here any more nothing heard is left, of a microphone that closed or of one still open", arguments: [true, false])
    func forgottenAtOnce(isOpen: Bool) async throws {
        let real = Real(), room = RoomMicrophone(real.device)
        let one = try #require(listen(Ear.deaf, to: room)), now = real.now
        var words = speech(into: real, until: now)
        if !isOpen { room.stop(one) }
        room.forgetSound()
        #expect(await room.whoSaid("sim", at: words, read: nil) == nil)
        if isOpen {
            words = speech(into: real, until: now + 6_100_000_000)
            room.stop(one)
            #expect(await room.whoSaid("sim", at: words, read: nil) == nil, "it leaves nothing behind either")
        }
        #expect(!room.keepsSound && real.later.count == (isOpen ? 0 : 1))
    }

    /// The person is back before the microphone closed, and somebody listens to it again.
    @Test func whoListensAfterThatIsJudgedAsAlways() async throws {
        let real = Real(), room = RoomMicrophone(real.device), one = try #require(listen(Ear.deaf, to: room))
        room.forgetSound()
        let other = try #require(listen(Ear.deaf, to: room))
        room.stop(one)
        let words = speech(into: real, until: real.now)
        room.stop(other)
        #expect(await room.whoSaid("sim", at: words, read: nil) == .room)
    }

    /// What this computer goes on playing after somebody spoke, or silence: up to `end`, for some seconds.
    private func goesOn(_ real: Real, for seconds: Double, until end: UInt64, plays: Bool = true) {
        let block = PlayedSound.block, blocks = Int(seconds * 16_000) / block
        for index in 0..<blocks {
            let samples = (380 + index) * block..<(381 + index) * block, moment = end - UInt64(blocks - 1 - index) * 16_000_000
            if plays {
                real.hears(samples.map { Int16(0.3 * FakeMusicMac.music($0 - 640) * 32_767) }, over: samples.map { FakeMusicMac.music($0) }, at: moment)
            } else {
                real.hears(0, at: moment)
            }
        }
    }

    @Test("waiting for the name only the last 10 seconds are kept, and a request has all it heard", arguments: [
        (true, 2.0, MeasuredVoice.room), (true, 11, nil), (false, 11, .room)
    ] as [(Bool, Double, MeasuredVoice?)])
    func atRestOnlyTheLastSecondsAreKept(atRest: Bool, later: Double, who: MeasuredVoice?) async throws {
        let real = Real(), room = RoomMicrophone(real.device), now = real.now
        let one = try #require(listen(Ear.deaf, to: room, atRest: atRest)), words = speech(into: real, until: now)
        goesOn(real, for: later, until: now + UInt64(later * 1e9))
        #expect(await room.whoSaid("abre a agenda", at: words, read: nil) == who)
        room.stop(one)
    }

    /// The name goes on being listened to after a request, or its microphone is still open as one begins.
    @Test func whatIsKeptIsForWhoeverNeedsMore() async throws {
        let real = Real(), room = RoomMicrophone(real.device), now = real.now
        let name = try #require(listen(Ear.deaf, to: room, atRest: true)), request = try #require(listen(Ear.deaf, to: room))
        let words = speech(into: real, until: now)
        goesOn(real, for: 6, until: now + 6_000_000_000)
        #expect(await room.whoSaid("abre a agenda", at: words, read: nil) == .room)
        room.stop(request)
        #expect(await room.whoSaid("abre a agenda", at: words, read: nil) == .room, "its last words are still asked about")
        goesOn(real, for: 5, until: now + 11_000_000_000)
        #expect(await room.whoSaid("fecha a agenda", at: words, read: nil) == nil)
        room.stop(name)
    }

    @Test("the last of a film does not stay until something plays again", arguments: [
        (true, 2.5, MeasuredVoice.room), (true, 3.2, nil), (false, 3.2, .room)
    ] as [(Bool, Double, MeasuredVoice?)])
    func atRestSilenceForgetsToo(atRest: Bool, later: Double, who: MeasuredVoice?) async throws {
        let real = Real(), room = RoomMicrophone(real.device), now = real.now
        let one = try #require(listen(Ear.deaf, to: room, atRest: atRest)), words = speech(into: real, until: now)
        goesOn(real, for: later, until: now + UInt64(later * 1e9), plays: false)
        #expect(await room.whoSaid("abre a agenda", at: words, read: nil) == who)
        room.stop(one)
    }

    @Test("while the window is open the microphone of the name keeps all it hears", arguments: [
        (true, true, MeasuredVoice.room), (false, true, .room), (true, false, nil)
    ] as [(Bool, Bool, MeasuredVoice?)])
    func theOpenWindowKeepsWhatItHears(opensBeforeTheMicrophone: Bool, staysOpen: Bool, who: MeasuredVoice?) async throws {
        let real = Real(), room = RoomMicrophone(real.device), now = real.now
        if opensBeforeTheMicrophone { room.windowChanged(isOpen: true) }
        let one = try #require(listen(Ear.deaf, to: room, atRest: true))
        room.windowChanged(isOpen: true)
        let words = speech(into: real, until: now)
        if !staysOpen { room.windowChanged(isOpen: false) }
        goesOn(real, for: 11, until: now + 11_000_000_000)
        #expect(await room.whoSaid("abre a agenda", at: words, read: nil) == who)
        room.stop(one)
    }

    /// What turning the name off does, once its microphone closed.
    @Test func theSoundOfAMicrophoneThatClosedGoesAtOnce() throws {
        let real = Real(), room = RoomMicrophone(real.device)
        let one = try #require(listen(Ear.deaf, to: room, atRest: true))
        _ = speech(into: real, until: real.now)
        room.stop(one)
        #expect(room.keepsSound)
        room.forgetSound(sparingWhoListens: true)
        #expect(!room.keepsSound)
    }

    @Test func aNewListeningNeverReadsTheOneBefore() async throws {
        let real = Real(), room = RoomMicrophone(real.device)
        let one = try #require(listen(Ear.deaf, to: room)), words = speech(into: real, until: real.now)
        room.stop(one)
        let other = try #require(listen(Ear.deaf, to: room))
        #expect(await room.whoSaid("sim", at: words, read: nil) == nil)
        room.stop(other)
    }

    /// Another output is seen to play only after the words were judged once.
    @Test func anAnswerStopsCountingWithAnotherOutputPlaying() async throws {
        let real = Real(), room = RoomMicrophone(real.device), one = try #require(listen(Ear.deaf, to: room))
        let words = speech(into: real, until: real.now)
        #expect(await room.whoSaid("sim", at: words, read: nil) == .room)
        real.hears(0, at: real.now + 16_000_000, outputs: VERSAILLES_LINUX_AUDIO_PLAYS_ELSEWHERE)
        #expect(await room.whoSaid("sim", at: words, read: nil) == nil)
        room.stop(one)
        #expect(await room.whoSaid("sim", at: words, read: nil) == nil, "nor once the sound is gone")
    }

    enum LetGo: CaseIterable { case judged, outOfTime, replaced }

    /// Another output is seen to play after the words were judged, and the microphone that saw it goes.
    @Test("an answer that stopped counting is not given once its microphone is let go", arguments: LetGo.allCases)
    func anAnswerIsLookedAtBeforeItsMicrophoneGoes(how: LetGo) async throws {
        let real = Real(), room = RoomMicrophone(real.device), one = try #require(listen(Ear.deaf, to: room))
        // Ended long enough before the microphone closes, it is kept for a while after.
        let words = speech(into: real, until: how == .judged ? real.now : real.now - 1_600_000_000)
        #expect(await room.whoSaid("sim", at: words, read: nil) == .room)
        real.hears(0, at: real.now + 16_000_000, outputs: VERSAILLES_LINUX_AUDIO_PLAYS_ELSEWHERE)
        room.stop(one)
        switch how {
        case .judged: break
        case .outOfTime: real.later[0].1()
        case .replaced: _ = try #require(listen(Ear.deaf, to: room))
        }
        #expect(await room.whoSaid("sim", at: words, read: nil) == nil)
    }

    /// Six seconds of nobody: the microphone has only what this computer plays, up to `end`, and the words read of it.
    private func film(into real: Real, until end: UInt64) -> (times: [UInt64], read: ParakeetHearing) {
        let block = PlayedSound.block, blocks = 380
        // Louder and quieter, as speech is.
        func playing(_ index: Int) -> Float { FakeMusicMac.music(index) * (0.1 + 0.9 * abs(sin(Float(index) / 3_000))) }
        for index in 0..<blocks {
            let samples = index * block..<(index + 1) * block
            real.hears(samples.map { Int16(0.3 * playing($0 - 640) * 32_767) }, over: samples.map(playing),
                       at: end - UInt64(blocks - 1 - index) * 16_000_000)
        }
        return ([322, 342, 362].map { end - UInt64(blocks - 1 - $0) * 16_000_000 }, { _ in
            ParakeetReading(text: "abre agenda", wordMarks: [14_400, 14_400 + 20 * block, 14_400 + 40 * block])
        })
    }

    @Test("the shortcut takes no kept answer for proof that the words were the computer's", arguments: [true, false])
    func theShortcutHasItsOwnProof(isOpen: Bool) async throws {
        let real = Real(), room = RoomMicrophone(real.device), one = try #require(listen(Ear.deaf, to: room))
        let film = film(into: real, until: real.now)
        #expect(await room.whoSaid("abre agenda", at: film.times, read: film.read, forTheShortcut: true) == .mixed)
        #expect(await room.whoSaid("abre agenda", at: film.times, read: film.read) == .loudspeaker)
        if !isOpen { room.stop(one) }
        // Nothing reads what played this time.
        #expect(await room.whoSaid("abre agenda", at: film.times, read: nil, forTheShortcut: true) == .mixed)
        #expect(await room.whoSaid("abre agenda", at: film.times, read: nil) == .loudspeaker, "the ordinary one has the answer it had")
        if isOpen { room.stop(one) }
    }

    /// The screen locks, or the name is turned off, while the words that played are being read.
    @Test("a reading that began before the sound was forgotten answers nothing and keeps nothing", arguments: [true, false])
    func forgottenWhileItRead(sparingWhoListens: Bool) async throws {
        let real = Real(), room = RoomMicrophone(real.device), one = try #require(listen(Ear.deaf, to: room))
        let film = film(into: real, until: real.now)
        let answer = await room.whoSaid("abre agenda", at: film.times, read: { samples in
            room.forgetSound(sparingWhoListens: sparingWhoListens)
            return try await film.read(samples)
        })
        #expect(answer == nil)
        room.stop(one)
        #expect(await room.whoSaid("abre agenda", at: film.times, read: nil) == nil)
    }

    @Test func aRequestIsToldThatTheMicrophoneIsMutedAndTheNameWaits() throws {
        let real = Real(), room = RoomMicrophone(real.device), ear = Ear()
        real.isMuted = true
        let one = try #require(listen(ear, to: room))
        #expect(room.waitOpen(one, for: .milliseconds(1), mayBeMuted: true) == .timedOut)
        real.opens()
        #expect(room.waitOpen(one, for: .seconds(5), mayBeMuted: true) == .opened)
        #expect(room.waitOpen(one, for: .seconds(5), mayBeMuted: false) == .failed(code: 11, hresult: 0))
        room.stop(one)
    }

    /// A quick press: the microphone is told to stop while somebody waits for it to open.
    @Test(.timeLimit(.minutes(1))) func aStopEndsTheWaitForTheOpening() async throws {
        let real = Real(), room = RoomMicrophone(real.device)
        let input = WindowsAudioInput(device: .room(room))
        let opening = Task { try await input.start(AudioInputConfiguration(voiceProcessing: false)) }
        while real.opened == 0 { await Task.yield() }
        await input.stop()
        await #expect(throws: WindowsMicrophoneError.self) { for try await _ in try await opening.value {} }
        #expect(real.closed == [1])
    }

    @Test("a sound never comes out before the one before it, whatever the server thinks of the device")
    func theLineOfTimeNeverGoesBack() {
        let ms: Int64 = 1_000_000, piece = 16 * ms
        var line = versailles_linux_audio_line(), now = 1_000_000 * ms, last: Int64 = 0, heardUntil: Int64 = 0
        /// `count` pieces from a device that holds each sound for `delay` ms, nil when the server does not say. `behind`: how many wait to be read.
        func hears(_ count: Int, delay: Int64?, behind: Int = 0) {
            for index in 0..<count {
                if index >= behind { now += piece }
                let waits = Int64(max(0, behind - index)) * piece
                versailles_linux_audio_line_goes_on(&line, now, piece, delay.map { now - piece - $0 * ms - waits } ?? 0)
                line.next += piece
                // The one before it heard this.
                guard line.next > heardUntil else { continue }
                #expect(line.next + line.delay > last)
                last = line.next + line.delay
            }
        }
        func another() { (heardUntil, line.has_begun, line.is_told) = (line.next, 0, 0) }
        // The server says it late, and changes its mind twice.
        hears(2, delay: nil)
        for delay in [150, 260, 30] as [Int64] {
            hears(5, delay: delay)
            #expect(line.delay == delay * ms && last == now, "the words are dated right at once")
        }
        // Unplugged: of the one in its place nothing is said at first.
        another()
        now += 100 * ms
        hears(1, delay: nil)
        for (delay, behind) in [(200, 0), (20, 14)] as [(Int64, Int)] {
            hears(300, delay: delay, behind: behind)
            #expect(abs(line.delay - delay * ms) < ms && abs(last - now) < ms)
            // A faster one, which was open for a while.
            another()
        }
    }

    @Test func eachMicrophoneIsKnownByAKeyThatSaysNothingOfIt() {
        // With no sound server there is none, and nothing is remembered.
        guard let microphone = MicrophoneInUse.current() else { return }
        #expect(microphone.key.count == 12 && microphone.key.allSatisfy(\.isHexDigit))
    }
}

@Suite struct WhyTheVoiceFailedTests {
    private func said(_ circumstances: MicrophoneCircumstances) -> String? {
        LinuxSpeech.whyItFailed(WindowsMicrophoneError.unavailable(circumstances), preferredLanguages: ["pt-BR"])
    }

    @Test func eachReasonIsSaidInPlainWords() {
        #expect(said(.init(lidClosed: nil, defaultInputIsBuiltIn: nil, muted: true)) == "O microfone está no mudo. Ative o microfone no sistema.")
        #expect(said(.init(lidClosed: nil, defaultInputIsBuiltIn: nil, noMicrophone: true))?.hasPrefix("Nenhum microfone encontrado.") == true)
        #expect(LinuxSpeech.whyItFailed(WindowsMicrophoneError.didNotRespond, preferredLanguages: ["pt-BR"]) == "O microfone não respondeu. Tente de novo.")
        #expect(LinuxSpeech.whyItFailed(VersaillesError.system(operation: "audio.input", code: 10), preferredLanguages: ["en"])
            == "No sound is coming from the microphone. Check the audio input.")
        // Not of the voice: the session says it in its own words.
        #expect(LinuxSpeech.whyItFailed(VersaillesError.system(operation: "input.click", code: 1)) == nil)
    }

    /// What is told of this system never sends the person to the settings of another.
    @Test func nothingSaidIsOfAnotherSystem() {
        for circumstances in [MicrophoneCircumstances.unread, .init(lidClosed: nil, defaultInputIsBuiltIn: nil, accessDenied: true)] {
            for language in ["pt-BR", "en"] {
                let said = LinuxSpeech.whyItFailed(WindowsMicrophoneError.unavailable(circumstances), preferredLanguages: [language])
                #expect(said?.contains("Windows") == false && said?.contains("Mac") == false && said?.isEmpty == false)
            }
        }
    }
}
