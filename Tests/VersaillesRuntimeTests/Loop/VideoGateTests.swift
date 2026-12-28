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
}
