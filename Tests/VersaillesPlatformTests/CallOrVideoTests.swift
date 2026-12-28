import Testing
@testable import VersaillesPlatform

@Suite("a video in a browser is no call")
struct CallOrVideoTests {
    private struct Playback: MediaPlaybackProbing {
        func isAudioPlaying() async -> Bool? { nil }
        func isAnySoundPlaying() async -> Bool? { nil }
    }

    /// `programs`: whether each one that plays is on a call; nil for a browser, which does not say.
    @Test("what may be a call is a video while no program hears the microphone and no meeting is open", arguments: [
        ([nil], true, true, false), ([nil], true, nil, false), ([false, nil], true, true, false),
        ([nil], false, true, nil), ([nil], false, nil, nil), ([nil], false, false, false),
        ([true], true, true, true), ([nil, true], true, false, true), ([true], false, false, true),
        ([false], false, true, false), ([], false, true, false),
    ] as [([Bool?], Bool, Bool?, Bool?)])
    func whatMayBeACall(programs: [Bool?], isMicrophoneFree: Bool, isAudible: Bool?, isInACall: Bool?) {
        #expect(Playback.isInACall(programs, isMicrophoneFree: { isMicrophoneFree }, isAudible: { isAudible }, showsAMeeting: { false }) == isInACall)
        // The person only listens to the meeting.
        let mayBe = programs.contains(nil) && !programs.contains(true) && isAudible != false
        #expect(Playback.isInACall(programs, isMicrophoneFree: { isMicrophoneFree }, isAudible: { isAudible }, showsAMeeting: { true })
            == (mayBe ? nil : isInACall))
    }

    @Test("the title of a page tells a meeting", arguments: [
        ("Meet - abc-defg-hij", true), ("Meet – Reunião da equipe - Google Chrome", true), ("Google Meet", true), ("Meet: reunião da equipe — Mozilla Firefox", true),
        ("Reunião com Débora | Microsoft Teams", true), ("Zoom Meeting", true), ("Reunião da equipe - Zoom", true), ("Reunião Zoom", true), ("Webex", true),
        ("Equipe | Jitsi Meet", true), ("Sala da equipe — Whereby", true), ("(3) Discord | #geral | Equipe", true), ("geral (canal) - Equipe - Slack", true),
        ("(2) WhatsApp", true), ("● Discord | Débora", true),
        ("Meet the team - YouTube", false), ("How to zoom in Excel - YouTube", false), ("Discord explained - YouTube", false), ("Notícias - Safari", false),
        ("Slack tide tables", false), ("", false), (" - ", false),
        // A video may be about one of them.
        ("Zoom: como usar - YouTube", false), ("Google Meet – tutorial - YouTube - Google Chrome", false),
        ("(3) Discord: primeiros passos - YouTube — Mozilla Firefox", false), ("Reunião sobre o YouTube - Zoom", true),
    ])
    func whatAMeetingIsCalled(title: String, isAMeeting: Bool) { #expect(MeetingPage.isTitled(title) == isAMeeting) }
}
