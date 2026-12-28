import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport
@testable import VersaillesRuntime

/// The player is held back only for a request to open or search for a video, and only until the app got to it.
@Suite("The gate of the video asked for")
struct VideoGateTests {
    private let chrome = VideoBrowser(kind: .chrome, english: true)
    private var playing: VideoStand.Page { .init(browser: chrome, second: 100) }
    private var list: VideoStand.Page { .init(browser: chrome, isList: true, takes: .seconds(1)) }
    private static let pause = Action.performElementAction(ElementID(rawValue: "video-play"), name: "AXPress")
    private static func click(_ id: String) -> Action { .click(target: .element(ElementID(rawValue: id)), button: .left, count: 1) }
    private static let watch = Action.openURL(URL(string: "https://www.youtube.com/watch?v=abc123")!)

    @Test("an order of the player before the other one is no video to open", arguments: [
        "volta pro vídeo e pausa", "go back to the video and pause it", "vai pro minuto 5 e pausa", "go to minute 5 and pause",
        "volta 10 segundos e pausa", "go back 10 seconds and pause", "entra no vídeo e pausa", "enter the video and pause it"
    ])
    func playerOrders(text: String) async {
        let did = await VideoSession.say(text, playing, model: [Self.pause])
        #expect(did.done == ["video-play"] && !did.plays && did.errors.isEmpty, "\(text) \(did.done) \(did.shown)")
    }

    @Test("a tab or an application to bring is no video to open", arguments: [
        "abre a aba do vídeo e pausa o vídeo", "open the video tab and pause the video",
        "abre o Safari e pausa o vídeo", "open Safari and pause the video"
    ])
    func tabOrApplication(text: String) async {
        var page = playing
        let isTab = text.contains("aba") || text.contains("tab")
        page.showsTabs = isTab
        let first = isTab ? Self.click("tab0") : .openApplication(name: "Safari")
        let did = await VideoSession.say(text, page, model: [first, Self.pause])
        #expect(did.done == [isTab ? "tab0" : "other", "video-play"] && !did.plays && did.errors.isEmpty, "\(text) \(did.done) \(did.shown)")
    }

    @Test("with no player on the screen, a key goes through while the video is looked for", arguments: [
        "abre o vídeo do gato astronauta e pausa o vídeo", "open the gato astronauta video and pause the video"
    ], ["end", "space", "right", "f"])
    func keysOnTheList(text: String, key: String) async {
        let did = await VideoSession.say(text, list, model: [Action(line: "press \(key)")!, Self.click("title0")])
        #expect(did.done == ["key \(key)", "title0", "video-play"] && !did.plays && did.errors.isEmpty, "\(text) \(key) \(did.done) \(did.shown)")
    }

    @Test("a key still does not reach the player of another video", arguments: [
        "abre o vídeo do cachorro surfista e pausa o vídeo", "open the surfing dog video and pause the video"
    ])
    func keyOnTheOldPlayer(text: String) async {
        var page = playing
        page.spacePauses = true
        for steps in [[Action(line: "press space")!], [Self.watch, Self.pause]] {
            let did = await VideoSession.say(text, page, model: steps)
            #expect(did.plays && did.errors == [SpokenMessages.requestNotFinished(reason: nil)], "\(text) \(did.done) \(did.shown)")
        }
    }

    @Test("a key pressed in a field is no key of the player")
    func keyInAField() {
        var screen = chrome.page("Gato", chrome.player("video", VideoStand.frame, second: 1, of: 90, playing: true, shows: true, fullScreen: false))
        #expect(PlayerControls.usesPlayer(Action(line: "press end")!, on: screen))
        screen.focusedElement = ElementID(rawValue: "address")
        #expect(!PlayerControls.usesPlayer(Action(line: "press end")!, on: screen))
    }

    @Test("the video asked for is in front already", arguments: [
        "abre o vídeo do gato astronauta e pausa o vídeo", "open the gato astronauta video and pause the video"
    ])
    func alreadyThere(text: String) async {
        let did = await VideoSession.say(text, playing, model: [Self.pause])
        #expect(did.done == ["video-play"] && !did.plays && did.errors.isEmpty, "\(text) \(did.done) \(did.shown)")
    }

    @Test("an address the model opens is the video's, with or without a bar of tabs", arguments: [
        "abre o vídeo do gato astronauta e pausa o vídeo", "open the gato astronauta video and pause the video"
    ], [VideoBrowser.Kind.safari, .chrome])
    func address(text: String, kind: VideoBrowser.Kind) async {
        var page = list
        (page.browser, page.addressOpens) = (VideoBrowser(kind: kind, english: true), true)
        let did = await VideoSession.say(text, page, model: [Self.watch])
        #expect(did.done == ["open-url", "video-play"] && !did.plays && did.errors.isEmpty, "\(text) \(kind) \(did.done) \(did.shown)")
    }

    @Test("an address opened from another application or in a new tab is not a page the person left")
    func addressFromElsewhere() throws {
        let watch = chrome.page("Astronaut cat - YouTube", chrome.player("video", VideoStand.frame, second: 1, of: 90, playing: true, shows: true, fullScreen: false))
        let finder = AccessibilitySnapshot(app: AppRef(bundleID: "com.apple.finder", name: "Finder", pid: 7), windowTitle: "Downloads",
                                           elements: [], capturedAt: Date(timeIntervalSince1970: 1))
        for before in [finder, chrome.page("Mail", [])] {
            let video = try #require(OpenThenAct.Opened.choice(Self.watch, on: before))
            #expect(video.hasItsPlayer(watch) && !video.isLeft(on: watch))
        }
    }

    @Test("one reading without the player does not end what was done", arguments: [
        "abre o vídeo do gato astronauta e pausa", "open the gato astronauta video and pause it",
        "abre o vídeo do gato astronauta e coloca em tela cheia", "open the gato astronauta video and go full screen"
    ])
    func blink(text: String) async {
        var page = list
        let isFull = text.contains("cheia") || text.contains("full")
        (page.blinks, page.blinkAfter) = (1, isFull ? "video-full" : "video-play")
        let did = await VideoSession.say(text, page)
        #expect(did.done == ["title0", page.blinkAfter] && did.isFullScreen == isFull && did.errors.isEmpty, "\(text) \(did.done) \(did.shown)")
    }

    @Test("a search that never shows results leaves the previous video as it is, also for full screen", arguments: [
        "procura cachorro e coloca em tela cheia", "search for dogs and go full screen"
    ])
    func noResultsForFullScreen(text: String) async {
        let did = await VideoSession.say(text, .init(browser: chrome, second: 33))
        #expect(did.done == ["open-url"] && !did.isFullScreen && did.plays, "\(text) \(did.done)")
        #expect(did.errors == [SpokenMessages.requestNotFinished(reason: nil)], "\(text) \(did.shown)")
    }

    @Test("a player that goes away after it did as asked is no failure", arguments: [
        "abre o vídeo do gato astronauta e pausa o vídeo", "open the gato astronauta video and pause the video"
    ])
    func goneOnceDone(text: String) async {
        var page = list
        (page.spacePauses, page.blinkAfter, page.goneAfter) = (true, "key space", 1)
        let did = await VideoSession.say(text, page, model: [Self.click("title0"), .wait(milliseconds: 1500), Action(line: "press space")!])
        #expect(did.done == ["title0", "key space"] && !did.plays && did.errors.isEmpty, "\(text) \(did.done) \(did.shown)")
    }
}
