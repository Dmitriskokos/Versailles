import CWinNative
import Foundation
import Testing
import VersaillesCore
@testable import VersaillesLinux

@Suite struct PlayedSoundTests {
    private let block = PlayedSound.block

    /// A loudspeaker 40 ms away for some seconds, with somebody from `start` on:
    /// what comes out, block by block, and who said the words of the last second when `read` writes down what played.
    /// `outputs`: what the sound server says at each block. `delay`: in samples, of the sound in the microphone, nil when it
    /// does not reach it.
    private func heard(blocks: Int, saidFrom start: Int, words: String = "abre agenda", outputs: (Int) -> Int32 = { _ in 0 },
                       delay: (Int) -> Int? = { _ in 640 }, read: ParakeetHearing? = nil) async -> (out: [Float], who: MeasuredVoice?) {
        let first = min(start, blocks - 62) + 4
        let (sound, out) = sound(blocks: blocks, saidIn: start..<blocks, outputs: outputs, delay: delay)
        let times = (0...words.split(separator: " ").count).map { moment(first + 20 * $0) }
        return (out, await sound.whoSaid(words, at: times, read: read))
    }

    private func sound(blocks: Int, saidIn voiced: Range<Int>, outputs: (Int) -> Int32 = { _ in 0 },
                       delay: (Int) -> Int? = { _ in 640 }) -> (PlayedSound, out: [Float]) {
        let sound = PlayedSound()
        var out: [Float] = []
        for index in 0..<blocks {
            let samples = index * block..<(index + 1) * block
            let played = samples.map { FakeMusicMac.music($0) }
            let voice = samples.map { !voiced.contains(index) ? 0 : 0.3 * FakeMusicMac.music($0 + 9_000_000) * abs(sin(Float($0) / 2_000)) }
            let echo = samples.map { sample in delay(index).map { 0.3 * FakeMusicMac.music(sample - $0) } ?? 0 }
            let microphone = zip(echo, voice).map { Int16(($0 + $1) * 32_767) }
            out += microphone.withUnsafeBufferPointer {
                sound.take($0, reference: (played, played), volume: 1, loudspeaker: 1, outputs: outputs(index), endedAt: moment(index)).samples
            }
        }
        return (sound, out)
    }

    private func moment(_ index: Int) -> UInt64 { UInt64(index + 1_000) * 16_000_000 }

    private func level(_ out: [Float], _ blocks: Range<Int>) -> Float { CleanSpeech.rms(Array(out[blocks.lowerBound * block..<blocks.upperBound * block])) }

    @Test func aVoiceOverWhatPlaysStaysAndIsOfSomebodyThere() async {
        let (out, who) = await heard(blocks: 380, saidFrom: 300)
        #expect(level(out, 200..<290) < 0.008)
        #expect(level(out, 310..<370) > 0.02)
        #expect(who == .room)
    }

    /// The recognizer puts the pause before a word in its time.
    @Test func aCoughBeforeAWordIsNoProofOfWhoSaidIt() async {
        let sound = sound(blocks: 380, saidIn: 300..<330).0, words = [298, 370].map(moment)
        #expect(await sound.whoSaid("confirmar", at: words, read: nil) == .room)
        #expect(await sound.whoSaid("confirmar", at: words, since: moment(345), read: nil) == nil)
    }

    /// With nobody there, the sound proves nothing, and the words tell: what played had these very ones, some of them, or could not
    /// be read.
    @Test(arguments: [("abre agenda", .loudspeaker), ("abre janela", .mixed), (nil, nil)] as [(String?, MeasuredVoice?)])
    func whatTheSoundDoesNotProveTheWordsMay(played: String?, who: MeasuredVoice?) async {
        let read: ParakeetHearing = { _ in
            guard let played else { throw VersaillesError.providerUnavailable("test") }
            // When the ones of the microphone were: what is read starts 0.9 s before them.
            return ParakeetReading(text: played, wordMarks: [14_400, 14_400 + 20 * PlayedSound.block, 14_400 + 40 * PlayedSound.block])
        }
        #expect(await heard(blocks: 380, saidFrom: 380, read: read).who == who)
    }

    /// The canceller has only the usual output: with another one playing while the words were said, or up to 3 s before,
    /// the sound is no proof.
    @Test(arguments: [(300..<380, nil), (250..<260, nil), (0..<20, .room)] as [(Range<Int>, MeasuredVoice?)])
    func whatAnotherOutputPlaysIsNoProof(during: Range<Int>, who: MeasuredVoice?) async {
        let elsewhere = Int32(VERSAILLES_LINUX_AUDIO_PLAYS_ELSEWHERE)
        #expect(await heard(blocks: 380, saidFrom: 300, outputs: { during.contains($0) ? elsewhere : 0 }).who == who)
    }

    /// In an output for the ears, one word is enough where the microphone heard nothing of what played. With some of it heard
    /// in the seconds before, here 1 s late, what the output says of itself is not taken.
    @Test(arguments: [(false, true, .room), (false, false, .partly), (true, true, .partly)] as [(Bool, Bool, MeasuredVoice)])
    func oneWordIsEnoughInTheEars(wasHeard: Bool, isForTheEars: Bool, who: MeasuredVoice) async {
        let ears = isForTheEars ? Int32(VERSAILLES_LINUX_AUDIO_FOR_THE_EARS) : 0
        let read: ParakeetHearing = { _ in
            ParakeetReading(text: "abre janela", wordMarks: [14_400, 14_400 + 10 * PlayedSound.block, 14_400 + 20 * PlayedSound.block])
        }
        let said = await heard(blocks: 380, saidFrom: 300, words: "sim", outputs: { _ in ears },
                               delay: { wasHeard && $0 < 100 ? 16_000 : nil }, read: read)
        #expect(said.who == who)
    }

    /// Whoever holds the key is nearly always who speaks: there only strong proof says that the words were the loudspeaker's.
    /// `isPlain`: what is left is plainly a copy of what played, as after the laptop is moved. Where the canceller takes it all
    /// out, there is too little to tell by.
    @Test(arguments: [
        ("abre agenda", true, .loudspeaker), ("abre agenda", false, .mixed), ("abre agenda agora", true, .mixed),
        ("agenda", true, .mixed),
    ] as [(String, Bool, MeasuredVoice)])
    func theShortcutAsksMoreProof(said: String, isPlain: Bool, withTheKey: MeasuredVoice) async {
        let sound = PlayedSound()
        // Louder and quieter, as speech is.
        func playing(_ index: Int) -> Float { FakeMusicMac.music(index) * (0.1 + 0.9 * abs(sin(Float(index) / 3_000))) }
        for index in 0..<380 {
            let samples = index * block..<(index + 1) * block, played = samples.map(playing)
            // From block 250 on the sound takes another way to the microphone, one the canceller did not learn.
            let late = isPlain && index >= 250 ? 900 : 640
            _ = samples.map { Int16(0.3 * playing($0 - late) * 32_767) }.withUnsafeBufferPointer {
                sound.take($0, reference: (played, played), volume: 1, loudspeaker: 1, endedAt: moment(index))
            }
        }
        let read: ParakeetHearing = { _ in
            ParakeetReading(text: "abre agenda", wordMarks: [14_400, 14_400 + 20 * PlayedSound.block, 14_400 + 40 * PlayedSound.block])
        }
        let count = said.split(separator: " ").count, times = (0...count).map { moment(322 + $0 * 40 / count) }
        #expect(await sound.whoSaid(said, at: times, read: read) == .loudspeaker)
        #expect(await sound.whoSaid(said, at: times, read: read, forTheShortcut: true) == withTheKey)
    }

    /// Each condition of it, one short at a time: all the words, two at least, the delay and the room known, what is left far
    /// under a voice and with the rhythm of the sound.
    @Test(arguments: [
        (2, 2, -9 as Float?, 0.8 as Float?, true, true), (2, 3, -12, 1, true, false), (1, 1, -12, 1, true, false),
        (2, 2, -8.9, 1, true, false), (2, 2, -12, 0.79, true, false), (2, 2, -12, 1, false, false), (2, 2, nil, 1, true, false),
        (2, 2, -12, nil, true, false),
    ] as [(Int, Int, Float?, Float?, Bool, Bool)])
    func whatIsSurelyWhatPlayed(found: Int, content: Int, margin: Float?, rhythm: Float?, knowsTheDelay: Bool, isProof: Bool) throws {
        let words = ["alface", "martelo", "girafa"]
        func said(_ count: Int) -> [SpokenWord] { words.prefix(count).enumerated().map { SpokenWord($1, at: Double($0)) } }
        let comparison = try #require(PlayedWords.compare(said(content), played: said(found)))
        #expect(VoiceEvidence.isSurelyWhatPlayed(comparison, margin: margin, rhythm: rhythm, knowsTheDelay: knowsTheDelay) == isProof)
    }

    /// Some blocks wait inside for the ones after them: they would come out after it, and their moments would go to the next.
    @Test func nothingHeardBeforeForgettingComesOutAfter() {
        let sound = PlayedSound()
        func take(_ index: Int) -> (samples: [Float], endedAt: UInt64) {
            let samples = index * block..<(index + 1) * block, played = samples.map { FakeMusicMac.music($0) }
            return samples.map { Int16(0.3 * FakeMusicMac.music($0 - 640) * 32_767) }.withUnsafeBufferPointer {
                sound.take($0, reference: (played, played), volume: 1, loudspeaker: 1, endedAt: moment(index))
            }
        }
        for index in 0..<10 { _ = take(index) }
        sound.forget()
        let after = (10..<20).map(take).filter { !$0.samples.isEmpty }
        #expect(after.first?.endedAt == moment(10))
    }

    /// A speaker or a TV that holds the sound back 2 s, from the first sentence: what the microphone hears now was played long ago.
    /// `isFound`: the microphone has the sound of what played, late. Without it, nothing tells how late, and the words are looked for further back.
    /// `moved`: it was another loudspeaker before, one that was heard in time: what was known of it says nothing of this one.
    @Test("a video heard late is no person", arguments: [(true, false), (false, false), (true, true)])
    func aVideoHeardLate(isFound: Bool, moved: Bool) async {
        let script = "hoje vamos ver uma coisa abre o Notas depois escolhe outra cor bonita pinta parede branca nova casa grande azul verde rosa cinza"
            .split(separator: " ").map(String.init)
        // A word each 20 blocks of what plays, 0.32 s.
        let each = 20, late = 125, first = moved ? 200 : 0, blocks = first + 440
        let sound = PlayedSound()
        for index in 0..<blocks {
            let samples = index * block..<(index + 1) * block
            let played = samples.map { FakeMusicMac.music($0) }
            let microphone = samples.map { sample in
                let heard = index < first ? sample - 640 : isFound ? sample - late * block - 640 : sample + 9_000_000
                return Int16(0.3 * FakeMusicMac.music(heard) * 32_767)
            }
            _ = microphone.withUnsafeBufferPointer {
                sound.take($0, reference: (played, played), volume: 1, loudspeaker: index < first ? 1 : 2, endedAt: moment(index))
            }
        }
        // The words heard from here on were played 2 s before.
        let heardAt = [340, 360, 380].map { first + $0 }, said = heardAt.map { script[($0 - late) / each] }
        let read: ParakeetHearing = { samples in
            guard let at = (0..<blocks * PlayedSound.block).first(where: { index in
                (0..<4).allSatisfy { abs(FakeMusicMac.music(index + $0) - samples[$0]) < 1e-5 }
            }) else { throw VersaillesError.providerUnavailable("test") }
            let words = script.enumerated().map { ($1, $0 * each * PlayedSound.block) }.filter { $0.1 >= at && $0.1 < at + samples.count }
            return ParakeetReading(text: words.map(\.0).joined(separator: " "), wordMarks: words.map { $0.1 - at } + [(words.last?.1 ?? at) - at + 1])
        }
        #expect(await sound.whoSaid(said.joined(separator: " "), at: (heardAt + [first + 400]).map(moment), read: read) == .loudspeaker)
        // How late it was had to be looked for: with the key held that is not proof enough.
        #expect(await sound.whoSaid(said.joined(separator: " "), at: (heardAt + [first + 400]).map(moment), read: read,
                                    forTheShortcut: true) == .mixed)
    }

    /// In an output for the ears too, words that are a copy of what played are not taken for a person's, whatever the reader
    /// wrote of what played, or with nothing written.
    @Test("in the ears, words that are a copy of what played are no person's", arguments: [640, 16_000],
          [("", .partly), ("abre janela", .partly), ("sim", .loudspeaker)] as [(String, MeasuredVoice)])
    func aCopyInTheEarsIsNoPerson(late: Int, read: (played: String, who: MeasuredVoice)) async {
        let ears = Int32(VERSAILLES_LINUX_AUDIO_FOR_THE_EARS)
        let sound = sound(blocks: 380, saidIn: 380..<380, outputs: { _ in ears }, delay: { $0 >= 300 ? late : nil }).0
        let hearing: ParakeetHearing = { _ in
            ParakeetReading(text: read.played, wordMarks: read.played.isEmpty ? [] : Array([14_400, 19_520, 24_640].prefix(read.played.split(separator: " ").count + 1)))
        }
        #expect(await sound.whoSaid("sim", at: [304, 324].map(moment), read: hearing) == read.who)
    }

    /// What the output says of itself counts for words said with it: the same output, saying the same, from a while before them
    /// until it is asked. `changedAt`: the block where the usual output became the one for the ears that it is at the end.
    @Test(arguments: [(0, .room), (100, .partly), (200, .partly), (330, .partly), (379, .partly)] as [(Int, MeasuredVoice)])
    func anotherOutputTakesNothingFromTheLastOne(changedAt: Int, who: MeasuredVoice) async {
        let ears = Int32(VERSAILLES_LINUX_AUDIO_FOR_THE_EARS), changed = Int32(VERSAILLES_LINUX_AUDIO_OUTPUT_CHANGED)
        // Loud where the canceller proves nothing: the word is read, and what played had other words.
        let sound = sound(blocks: 380, saidIn: 300..<380, outputs: { ears + ($0 >= changedAt ? changed : 0) }, delay: { _ in nil }).0
        let read: ParakeetHearing = { _ in
            ParakeetReading(text: "abre janela", wordMarks: [14_400, 14_400 + 10 * PlayedSound.block, 14_400 + 20 * PlayedSound.block])
        }
        #expect(await sound.whoSaid("sim", at: [304, 324].map(moment), read: read) == who)
    }

    @Test func withNothingPlayingTheMicrophoneIsLeftAsItIs() {
        let sound = PlayedSound()
        let samples = (0..<block).map { Int16($0) }
        func out(_ loudspeaker: Int, _ index: Int) -> (samples: [Float], endedAt: UInt64) {
            samples.withUnsafeBufferPointer { sound.take($0, reference: nil, volume: 1, loudspeaker: loudspeaker, endedAt: moment(index)) }
        }
        let same = samples.map { Float($0) / 32_768 }
        #expect(out(0, 0) == (same, moment(0)))
        // What waited while something played comes first, and nothing is lost.
        #expect((1...3).flatMap { out(1, $0).samples }.isEmpty)
        #expect(out(0, 4) == (same + same + same + same, moment(4)))
    }

    /// While something plays it comes out some blocks later, with the moment it was heard and not the one it came out.
    @Test func whatWaitsKeepsTheMomentItWasHeard() {
        let sound = PlayedSound(), silence = [Int16](repeating: 0, count: block)
        let out = (0..<20).map { index in
            silence.withUnsafeBufferPointer { sound.take($0, reference: nil, volume: 1, loudspeaker: 1, endedAt: moment(index)) }
        }.filter { !$0.samples.isEmpty }
        #expect(out.allSatisfy { $0.samples.count == block })
        #expect(out.map(\.endedAt) == (0..<20 - CleanSpeech.ahead).map(moment))
        let last = sound.finish()
        #expect(last.samples.count == CleanSpeech.ahead * block && last.endedAt == moment(19))
        #expect(sound.finish().samples.isEmpty)
    }
}
