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
        let sound = PlayedSound()
        var out: [Float] = []
        for index in 0..<blocks {
            let samples = index * block..<(index + 1) * block
            let played = samples.map { FakeMusicMac.music($0) }
            let voice = samples.map { index < start ? 0 : 0.3 * FakeMusicMac.music($0 + 9_000_000) * abs(sin(Float($0) / 2_000)) }
            let echo = samples.map { sample in delay(index).map { 0.3 * FakeMusicMac.music(sample - $0) } ?? 0 }
            let microphone = zip(echo, voice).map { Int16(($0 + $1) * 32_767) }
            out += microphone.withUnsafeBufferPointer {
                sound.take($0, reference: (played, played), volume: 1, loudspeaker: 1, outputs: outputs(index), endedAt: moment(index)).samples
            }
        }
        let first = min(start, blocks - 62) + 4
        let times = (0...words.split(separator: " ").count).map { moment(first + 20 * $0) }
        return (out, await sound.whoSaid(words, at: times, read: read))
    }

    private func moment(_ index: Int) -> UInt64 { UInt64(index + 1_000) * 16_000_000 }

    private func level(_ out: [Float], _ blocks: Range<Int>) -> Float { CleanSpeech.rms(Array(out[blocks.lowerBound * block..<blocks.upperBound * block])) }

    @Test func aVoiceOverWhatPlaysStaysAndIsOfSomebodyThere() async {
        let (out, who) = await heard(blocks: 380, saidFrom: 300)
        #expect(level(out, 200..<290) < 0.008)
        #expect(level(out, 310..<370) > 0.02)
        #expect(who == .room)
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
