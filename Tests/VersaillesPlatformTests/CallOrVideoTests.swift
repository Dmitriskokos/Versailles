import Testing
@testable import VersaillesPlatform

@Suite("a video in a browser is no call")
struct CallOrVideoTests {
    private struct Playback: MediaPlaybackProbing {
        func isAudioPlaying() async -> Bool? { nil }
        func isAnySoundPlaying() async -> Bool? { nil }
    }

    /// `programs`: whether each one that plays is on a call; nil for a browser, which does not say.
    @Test("what may be a call is a video while no program hears the microphone", arguments: [
        ([nil], true, true, false), ([nil], true, nil, false), ([false, nil], true, true, false),
        ([nil], false, true, nil), ([nil], false, nil, nil), ([nil], false, false, false),
        ([true], true, true, true), ([nil, true], true, false, true), ([true], false, false, true),
        ([false], false, true, false), ([], false, true, false),
    ] as [([Bool?], Bool, Bool?, Bool?)])
    func whatMayBeACall(programs: [Bool?], isMicrophoneFree: Bool, isAudible: Bool?, isInACall: Bool?) {
        #expect(Playback.isInACall(programs, isMicrophoneFree: { isMicrophoneFree }, isAudible: { isAudible }) == isInACall)
    }
}
