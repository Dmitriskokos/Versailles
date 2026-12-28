import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

/// The key that puts a window away on the system the tests run on.
#if os(Windows)
private let minimize = "key minimize-window"
#else
private let minimize = "key m"
#endif

@Suite("One sentence, each thing once: on the screen", .timeLimit(.minutes(5)))
struct SaidInOneSentenceLoopTests {
    private static func page(_ title: String, browser: VideoBrowser) -> VideoStand.Page {
        var page = VideoStand.Page(browser: browser, isList: true, takes: .seconds(1), pageTitle: title)
        page.listTitle = title
        return page
    }

    /// The video is opened and left playing: what is after "e" is its name.
    @Test("a video whose name ends in an order is only opened", arguments: VideoBrowser.all)
    func wholeTitle(browser: VideoBrowser) async {
        for (text, title) in [
            ("abre o vídeo Gato astronauta. Pausa", "Gato astronauta. Pausa"),
            ("abre o vídeo ‘Gato astronauta. Pausa’", "Gato astronauta. Pausa"),
            ("abre o vídeo Gato astronauta, pausa", "Gato astronauta, pausa"),
            ("abre o vídeo Gato astronauta aí pausa", "Gato astronauta aí pausa"),
            ("abre o vídeo Gato astronauta então pausa", "Gato astronauta então pausa"),
            ("abre o vídeo Gato astronauta e pausa agora", "Gato astronauta e pausa agora"),
            ("open the video Astronaut cat. Pause", "Astronaut cat. Pause"),
            ("abre o vídeo “Gato astronauta e pausa”", "Gato astronauta e pausa"), ("abre o vídeo Gato astronauta e pausa", "Gato astronauta e pausa"),
            ("open the video “Astronaut cat and pause”", "Astronaut cat and pause"), ("open the Astronaut cat and pause video", "Astronaut cat and pause"),
            ("open the video Astronaut cat and pause", "Astronaut cat and pause"),
            ("abre o vídeo “Gato astronauta e coloca em tela cheia”", "Gato astronauta e coloca em tela cheia"),
            ("abre o vídeo “Gato astronauta e avança 10 segundos”", "Gato astronauta e avança 10 segundos"),
            ("abre o vídeo “Gato astronauta e vai pro minuto 5”", "Gato astronauta e vai pro minuto 5"),
            ("open the video “Astronaut cat and go to minute 5”", "Astronaut cat and go to minute 5"),
        ] {
            let did = await VideoSession.say(text, Self.page(title, browser: browser))
            #expect(did.done == ["title0"] && did.plays && !did.isFullScreen && did.asked == 0, "\(text): \(did)")
        }
    }

    @Test("the order after the name is still done", arguments: VideoBrowser.all)
    func afterTheName(browser: VideoBrowser) async {
        for (text, title) in [
            ("abre o vídeo Gato astronauta. Pausa e pausa", "Gato astronauta. Pausa"),
            ("open the video 'Astronaut cat. Pause' and pause it", "Astronaut cat. Pause"),
            ("abre o vídeo “Gato astronauta e pausa” e pausa", "Gato astronauta e pausa"),
            ("open the video “Astronaut cat and pause” and pause it", "Astronaut cat and pause"),
        ] {
            let did = await VideoSession.say(text, Self.page(title, browser: browser))
            #expect(did.done == ["title0", "video-play"] && !did.plays && did.asked == 0, "\(text): \(did)")
        }
    }

    @Test("a scroll and a key said together are both done, with no model", arguments: [
        ("rola pra baixo e minimiza a janela", ["other", minimize]), ("próxima aba e rola pra baixo", ["key tab", "other"]),
        ("scroll down and minimize the window", ["other", minimize]), ("next tab and scroll down", ["key tab", "other"]),
    ])
    func bothDone(_ text: String, _ done: [String]) async {
        let did = await VideoSession.say(text, .init(browser: VideoBrowser.all[0], isList: true))
        #expect(did.done == done && did.asked == 0 && did.errors.isEmpty, "\(text): \(did)")
    }
}
