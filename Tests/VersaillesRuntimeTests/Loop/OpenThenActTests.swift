import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport
@testable import VersaillesRuntime

/// A video of the list is opened and then stopped, enlarged or moved, on the player of its page and with no model.
@Suite("Opening a video and acting on it", .timeLimit(.minutes(5)))
struct OpenThenActTests {
    private static let pausing = [
        "abre o vídeo do gato astronauta e pausa o vídeo", "abre o vídeo do gato astronauta e pausa", "abre o vídeo do gato astronauta e depois pausa ele",
        "open the gato astronauta video and pause it", "open the gato astronauta video and then pause the video"
    ]

    @Test("done without finding or opening anything leaves the previous player alone", arguments: [
        "abre o vídeo do cachorro surfista e vai pro minuto 5", "open the surfing dog video and go to minute 5",
        "abre o vídeo do cachorro surfista e pausa o vídeo", "open the surfing dog video and pause the video",
        "pesquisa cachorro e vai pro minuto 5", "search for dogs and go to minute 5",
        "acha o vídeo do cachorro e pausa o vídeo", "look for the dog video and pause the video"
    ])
    func missingFirstPart(text: String) async {
        let page = VideoStand.Page(browser: .init(kind: .chrome, english: false), second: 33)
        let did = await VideoSession.say(text, page, model: [])
        #expect(did.done.isEmpty && did.plays && did.second < 40, "\(text) \(did.done) \(did.second)")
        #expect(did.errors == [SpokenMessages.requestNotFinished(reason: nil)], "\(text) \(did.shown)")
    }

    @Test("a local search that never shows results leaves the previous video alone",
          arguments: ["pesquisa cachorro e pausa o vídeo", "search for dogs and pause the video"])
    func noSearchResults(text: String) async {
        let page = VideoStand.Page(browser: .init(kind: .chrome, english: false), second: 33)
        let did = await VideoSession.say(text, page)
        #expect(did.done == ["open-url"] && did.plays && did.asked == 0, "\(text) \(did.done)")
        #expect(did.errors == [SpokenMessages.requestNotFinished(reason: nil)], "\(text) \(did.shown)")
    }

    @Test("a model step cannot use the old player as the first part of the request", arguments: [
        "abre o vídeo do cachorro surfista e pausa o vídeo", "open the surfing dog video and pause the video"
    ])
    func oldPlayer(text: String) async {
        let page = VideoStand.Page(browser: .init(kind: .chrome, english: true), second: 33)
        let pause = Action.performElementAction(ElementID(rawValue: "video-play"), name: "AXPress")
        for steps in [[pause], [ScreenIntentResolver.mediaKey], [.wait(milliseconds: 100)]] {
            let did = await VideoSession.say(text, page, model: steps)
            #expect(did.done.isEmpty && did.plays && did.errors.count == 1, "\(text) \(did.done) \(did.shown)")
        }
    }

    private static let title = Action.click(target: .element(ElementID(rawValue: "title0")), button: .left, count: 1)

    @Test("the model's choice identifies the only player that may be used", arguments: [
        "abre o vídeo do gato astronauta e pausa o vídeo", "open the gato astronauta video and pause the video",
        "abre o vídeo do gato astronauta e vai pro minuto 5", "open the gato astronauta video and go to minute 5"
    ])
    func modelOpensVideo(text: String) async {
        var page = VideoStand.Page(browser: .init(kind: .chrome, english: true), isList: true, takes: .seconds(2),
                                   leaves: .milliseconds(500), showsTabs: true)
        let away = await VideoSession.say(text, page, model: [Self.title])
        #expect(away.radioPlays && away.done == ["title0"] && away.errors.count == 1, "\(text) \(away.done) \(away.shown)")
        page.leaves = nil
        page.showsTabs = false
        let here = await VideoSession.say(text, page, model: [Self.title])
        let control = text.contains("5") ? "bar" : "video-play"
        #expect(here.done == ["title0", control] && here.errors.isEmpty, "\(text) \(here.done) \(here.shown)")
        let cover = Action.click(target: .element(ElementID(rawValue: "cover0")), button: .left, count: 1)
        let byCover = await VideoSession.say(text, page, model: [cover])
        #expect(byCover.done == ["cover0", control] && byCover.errors.isEmpty, "\(text) \(byCover.done) \(byCover.shown)")
        page.pageTitle = "Meus vídeos"
        let unsure = await VideoSession.say(text, page, model: [Self.title])
        #expect(unsure.done == ["title0"] && unsure.errors.count == 1, "\(text) \(unsure.done) \(unsure.shown)")
    }

    @Test("is paused once it plays, however late its player comes", arguments: VideoBrowser.all)
    func pauses(browser: VideoBrowser) async {
        for text in Self.pausing {
            for takes in [Duration.zero, .seconds(2), .seconds(4)] {
                let did = await VideoSession.say(text, .init(browser: browser, isList: true, takes: takes))
                #expect(did.asked == 0 && !did.isList && !did.plays && did.done == ["title0", "video-play"] && did.errors.isEmpty, "\(text) \(takes) \(did)")
                #expect(did.took <= takes + .seconds(1), "\(text) \(takes) \(did.took)")
            }
        }
    }

    /// Nothing is pressed, which would start it, and the person is told.
    @Test("one that does not start by itself is left stopped", arguments: VideoBrowser.all)
    func neverStarts(browser: VideoBrowser) async {
        for text in Self.pausing {
            let did = await VideoSession.say(text, .init(browser: browser, isList: true, takes: .seconds(1), startsByItself: false))
            #expect(did.asked == 0 && !did.isList && !did.plays && did.done == ["title0"] && did.errors.isEmpty, "\(text) \(did)")
            #expect(did.shown.contains(OpenThenAct.alreadyStoppedMessage()), "\(text) \(did)")
            #expect(did.took >= .seconds(3) && did.took <= .seconds(5), "\(text) \(did.took)")
        }
    }

    /// The buttons are only there under the pointer, and nothing else tells that it plays.
    @Test("one that plays in silence with its buttons away is paused", arguments: VideoBrowser.all)
    func hidden(browser: VideoBrowser) async {
        for soundIsKnown in [true, false] {
            let did = await VideoSession.say(Self.pausing[0], .init(browser: browser, isList: true, hidesControls: true), soundIsKnown: soundIsKnown)
            #expect(did.asked == 0 && !did.plays && did.done == ["title0", "video-play"] && did.errors.isEmpty, "\(did)")
        }
    }

    @Test("music that was on goes on", arguments: VideoBrowser.all)
    func overMusic(browser: VideoBrowser) async {
        let did = await VideoSession.say(Self.pausing[0], .init(browser: browser, isList: true, takes: .seconds(1), keyReachesIt: false), soundElsewhere: true)
        #expect(did.asked == 0 && !did.plays && did.done == ["title0", "video-play"] && did.errors.isEmpty, "\(did)")
    }

    /// The radio's own page has a player too, which is not the one that was opened.
    @Test("a radio in the tab the person went to meanwhile is never touched", arguments: VideoBrowser.all)
    func thePersonGoesToAnotherTab(browser: VideoBrowser) async {
        for text in [Self.pausing[0], "abre o vídeo do gato astronauta e avança 1 minuto", "abre o vídeo do gato astronauta e coloca em tela cheia"] {
            for leaves in [Duration.zero, .milliseconds(500), .seconds(1), .seconds(3)] {
                for showsTabs in [false, true] {
                    let page = VideoStand.Page(browser: browser, isList: true, takes: .seconds(4), keyReachesIt: false, leaves: leaves, showsTabs: showsTabs)
                    let did = await VideoSession.say(text, page, soundElsewhere: true)
                    #expect(did.radioPlays && did.done == ["title0"] && did.asked == 0, "\(text) \(leaves) \(showsTabs) \(did)")
                    #expect(did.errors.count == 1 && did.errors.first?.contains(appText("você saiu da página", "you left its page")) == true, "\(did)")
                    #expect(did.took <= leaves + .seconds(1), "waits no more once the person is elsewhere: \(did.took)")
                }
            }
        }
    }

    /// The player is there and has not started yet, so it is still waited for.
    @Test("a radio is not touched either once the player was there", arguments: VideoBrowser.all)
    func thePersonGoesAwayFromThePlayer(browser: VideoBrowser) async {
        for elsewhere in [true, false] {
            for leaves in [Duration.milliseconds(1_200), .seconds(2), .milliseconds(3_500)] {
                for (showsTabs, isNew) in [(false, false), (true, false), (true, true)] {
                    let page = VideoStand.Page(browser: browser, isList: true, takes: .seconds(1), startsByItself: false, keyReachesIt: false,
                                               leaves: leaves, showsTabs: showsTabs, inANewTab: isNew)
                    let did = await VideoSession.say(Self.pausing[0], page, soundElsewhere: elsewhere)
                    #expect(did.radioPlays && did.done == ["title0"] && did.asked == 0 && did.errors.count == 1, "\(elsewhere) \(leaves) \(showsTabs) \(isNew) \(did)")
                }
            }
        }
    }

    /// Some sites call every page the same: the tab it was pressed in tells.
    @Test("a page that does not say the name of the video is its own in the same tab, and in doubt with no tabs in sight", arguments: VideoBrowser.all)
    func aPageWithAnotherName(browser: VideoBrowser) async {
        for showsTabs in [true, false] {
            let page = VideoStand.Page(browser: browser, isList: true, takes: .seconds(1), showsTabs: showsTabs, pageTitle: "Meus vídeos")
            let did = await VideoSession.say(Self.pausing[0], page)
            #expect(did.asked == 0 && did.done == (showsTabs ? ["title0", "video-play"] : ["title0"]) && did.plays != showsTabs, "\(showsTabs) \(did)")
            #expect(did.errors.isEmpty == showsTabs, "\(did)")
        }
    }

    /// The wait for the player would go to its end, and the rest to the model, with the reason lost.
    @Test("a screen that locks while the video is waited for ends the request with that reason", arguments: VideoBrowser.all)
    func locksWhileWaiting(browser: VideoBrowser) async {
        for (text, locks) in [(Self.pausing[0], 500), ("abre o vídeo do gato astronauta e avança 1 minuto", 500), (Self.pausing[0], 2_500)] {
            let page = VideoStand.Page(browser: browser, isList: true, takes: .seconds(2), startsByItself: false, locks: .milliseconds(locks))
            let did = await VideoSession.say(text, page)
            #expect(did.asked == 0 && did.done == ["title0"] && did.shown.contains(ScreenOutOfReach.locked.message()), "\(text) \(locks) \(did)")
            #expect(!did.shown.contains(OpenThenAct.alreadyStoppedMessage()), "\(did)")
        }
    }

    @Test("goes to full screen by the video's own button", arguments: VideoBrowser.all)
    func fullScreen(browser: VideoBrowser) async {
        for text in ["abre o vídeo do gato astronauta e coloca em tela cheia", "open the gato astronauta video and put it in full screen"] {
            for hides in [false, true] {
                let did = await VideoSession.say(text, .init(browser: browser, isList: true, takes: .seconds(2), hidesControls: hides))
                #expect(did.asked == 0 && did.isFullScreen && did.plays && did.done == ["title0", "video-full"] && did.errors.isEmpty, "\(text) \(hides) \(did)")
            }
        }
    }

    @Test("goes to the time that was said", arguments: VideoBrowser.all)
    func moves(browser: VideoBrowser) async {
        for (text, goal) in [("abre o vídeo do gato astronauta e avança 1 minuto", 60), ("abre o vídeo do gato astronauta e vai pro minuto 5", 300),
                             ("open the gato astronauta video and skip 1 minute", 60)] {
            let did = await VideoSession.say(text, .init(browser: browser, isList: true, takes: .seconds(2)))
            #expect(did.asked == 0 && abs(did.second - goal) <= 3 && did.done == ["title0", "bar"] && did.errors.isEmpty, "\(text) \(did)")
        }
    }

    @Test("a pause that its button does not make is told", arguments: VideoBrowser.all)
    func doesNotObey(browser: VideoBrowser) async {
        let did = await VideoSession.say(Self.pausing[0], .init(browser: browser, isList: true, obeys: false))
        #expect(did.asked == 0 && did.plays && did.errors.count == 1, "\(did)")
    }

    /// Its button says "Play" for good: that is no proof that it is stopped, and one press would be a guess.
    @Test("one that plays under a button that never changes is not called stopped", arguments: VideoBrowser.all)
    func oneNameForGood(browser: VideoBrowser) async {
        let did = await VideoSession.say(Self.pausing[0], .init(browser: browser, isList: true, alwaysSaysPlay: true))
        #expect(did.asked == 1 && did.done == ["title0"] && !did.shown.contains(OpenThenAct.alreadyStoppedMessage()), "\(did)")
    }

    /// Its button says "Pause" for good, and it never started: one press would start it.
    @Test("one that did not start under a button that never changes is not started", arguments: VideoBrowser.all)
    func neverStartsUnderOneName(browser: VideoBrowser) async {
        for (tellsTime, elsewhere) in [(true, false), (false, false), (true, true), (false, true)] {
            let page = VideoStand.Page(browser: browser, isList: true, startsByItself: false, alwaysSaysPlay: false, tellsTime: tellsTime)
            let did = await VideoSession.say(Self.pausing[0], page, soundElsewhere: elsewhere)
            #expect(did.asked == 0 && did.done == ["title0"] && !did.plays && did.errors.count == 1, "\(tellsTime) \(elsewhere) \(did)")
        }
    }

    /// It plays in silence under a button that says "Play": its time says so.
    @Test("one that plays in silence is not called stopped", arguments: VideoBrowser.all)
    func playsInSilenceUnderOneName(browser: VideoBrowser) async {
        let did = await VideoSession.say(Self.pausing[0], .init(browser: browser, isList: true, alwaysSaysPlay: true, muted: true))
        #expect(did.done == ["title0"] && did.errors.count == 1 && !did.shown.contains(OpenThenAct.alreadyStoppedMessage()), "\(did)")
    }

    @Test("a player that takes its time is not pressed twice", arguments: VideoBrowser.all)
    func aSlowPlayer(browser: VideoBrowser) async {
        for elsewhere in [false, true] {
            let page = VideoStand.Page(browser: browser, isList: true, keyReachesIt: false, toggleDelay: .milliseconds(1_500))
            let did = await VideoSession.say(Self.pausing[0], page, soundElsewhere: elsewhere)
            #expect(did.asked == 0 && did.done == ["title0", "video-play"] && !did.plays && did.errors.isEmpty, "\(elsewhere) \(did)")
        }
    }

    @Test("reads two parts, a video and what is done to its player", arguments: [
        ("abre o vídeo do gato astronauta e pausa", ScreenIntent.media(.pause)), ("abre o vídeo do gato, depois pausa", .media(.pause)),
        ("abre o vídeo do gato astronauta e coloca em tela cheia", .fullScreen(enter: true)), ("abre o vídeo do gato astronauta e avança 1 minuto", .skip(seconds: 60)),
        ("open the gato astronauta video and pause it", .media(.pause)), ("open the astronaut cat video and go to minute 2", .seekTo(seconds: 120))
    ])
    func reads(text: String, intent: ScreenIntent) {
        #expect(OpenThenAct(LoopTestFixtures.asked(text), front: nil)?.intent == intent, "\(text)")
    }

    /// Other things opened, other orders after, or one order only.
    @Test("leaves everything else as it was", arguments: [
        "abre o vídeo do gato astronauta", "pausa o vídeo", "abre o Notas e pausa a música", "abre o vídeo do gato astronauta e pausa a música",
        "abre o vídeo do gato astronauta e curte", "abre o vídeo do gato astronauta e manda pra Ana", "toca o vídeo do gato astronauta e pausa",
        "abre o vídeo do gato astronauta e volta 10 segundos", "abre a pasta de vídeos e coloca em tela cheia", "abre o vídeo do tom e jerry",
        "open the astronaut cat video", "open Notes and pause the music", "open the astronaut cat video and like it", "open the astronaut cat video and pause the music"
    ])
    func nearMisses(text: String) {
        #expect(OpenThenAct(LoopTestFixtures.asked(text), front: nil) == nil, "\(text)")
    }

    /// The page lists no such video: the request goes as it always did.
    @Test("a video that is not in sight is not guessed", arguments: VideoBrowser.all)
    func notInSight(browser: VideoBrowser) async {
        for text in ["abre o vídeo do cachorro surfista e pausa", "open the surfing dog video and pause it"] {
            let did = await VideoSession.say(text, .init(browser: browser, isList: true))
            #expect(did.isList && did.done.isEmpty, "\(text) \(did)")
        }
    }
}
