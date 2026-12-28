import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesTestSupport
@testable import VersaillesRuntime

/// Where the capture paints nothing, a browser's picture waits until the reading shows its page.
@Suite("The picture of a browser waits for its page", .timeLimit(.minutes(5)))
struct PicturePageTests {
    private static let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 10)
    private static let mail = AppRef(bundleID: "com.apple.mail", name: "Mail", pid: 12)
    private static let picture = ImagePayload(data: Data("picture".utf8), mimeType: "image/png", pixelWidth: 10, pixelHeight: 10)
    private static let place = Rect(x: 40, y: 140, width: 300, height: 30)

    private static func element(_ id: String, _ role: ElementRole, _ raw: String, depth: Int, frame: Rect? = place,
                                subrole: String? = nil, value: String? = nil) -> ScreenElement {
        ScreenElement(id: ElementID(rawValue: id), role: role, rawRole: raw, subrole: subrole, value: value,
                      frame: frame, depth: depth)
    }

    private static func screen(_ elements: [ScreenElement], of app: AppRef = safari) -> AccessibilitySnapshot {
        AccessibilitySnapshot(app: app, windowTitle: "Entrar", elements: elements, capturedAt: Date())
    }

    private static let window = element("window", .other, "AXWindow", depth: 0,
                                        frame: Rect(x: 0, y: 0, width: 1_000, height: 800), subrole: "AXStandardWindow")
    private static let bars = [
        element("bar", .toolbar, "AXToolbar", depth: 1, frame: Rect(x: 0, y: 0, width: 1_000, height: 80)),
        element("address", .textField, "AXTextField", depth: 2, frame: Rect(x: 100, y: 20, width: 600, height: 30),
                value: "example.com"),
    ]

    private static func page(_ items: [ScreenElement], app: AppRef = safari) -> AccessibilitySnapshot {
        let area = element("page", .other, "AXWebArea", depth: 1, frame: Rect(x: 0, y: 100, width: 1_000, height: 700))
        return screen([window] + bars + [area] + items, of: app)
    }

    private static let button = element("enter", .button, "AXButton", depth: 2)
    private static let password = element("password", .textField, "AXTextField", depth: 2, subrole: "AXSecureTextField")
    private static let readPage = page([button, password])
    /// Things in the page, and none of them placed.
    private static let notPlaced = page([element("enter", .button, "AXButton", depth: 2, frame: nil)])
    private static let blank = page([])

    private static func reading(
        _ snapshot: AccessibilitySnapshot, waits: Bool = true
    ) -> (FakeAccessibilityReader, ScreenObserver) {
        let reader = FakeAccessibilityReader(snapshots: [snapshot], frontmost: snapshot.app)
        var configuration = ScreenObserverConfiguration(snapshotReuseWindow: .zero, ownProcessID: 1)
        configuration.picturesWaitForPage = waits
        let frame = ScreenFrame(id: 1, display: DisplayID(rawValue: 1), capturedAt: Date(),
                                frameInPoints: Rect(x: 0, y: 0, width: 10, height: 10), scale: 1, image: picture)
        return (reader, ScreenObserver(accessibilityReader: reader, screenSource: StillScreen(frame: frame),
                                       configuration: configuration))
    }

    private static func withheld(_ snapshot: AccessibilitySnapshot) async throws {
        let (_, observer) = reading(snapshot)
        let update = try await observer.currentObservation()
        #expect(update.image == nil)
        #expect(update.imageFrameInPoints == nil)
        #expect(update.snapshot.app == snapshot.app, "the tree is still used")
        let pictured = ObservationUpdate(snapshot: update.snapshot, image: picture, generation: 1, metadata: update.metadata)
        #expect(await observer.mayStillSendPicture(of: pictured) == false)
    }

    /// However long the page takes: nothing is given up after a while.
    @Test(arguments: [blank, notPlaced])
    func aSlowPageHasNoPictureUntilItShows(loading: AccessibilitySnapshot) async throws {
        let (reader, observer) = Self.reading(loading)
        for _ in 0..<5 { #expect(try await observer.currentObservation().image == nil) }
        reader.setSnapshots([Self.readPage], frontmost: Self.safari)
        #expect(try await observer.currentObservation().image == Self.picture)
    }

    @Test func aFieldThatLeavesTheReadingWithItsPageLeavesThePictureOut() async throws {
        let (reader, observer) = Self.reading(Self.readPage)
        _ = try await observer.currentObservation()
        reader.setSnapshots([Self.notPlaced], frontmost: Self.safari)
        #expect(try await observer.currentObservation().image == nil)
    }

    /// The browser just opened with the pages of last time: tabs, bars with the address, boxes with nothing in them.
    @Test func aRestoredSessionIsNotPicturedBeforeItsPage() async throws {
        try await Self.withheld(Self.screen([Self.window] + Self.bars + [
            Self.element("tab", .tab, "AXRadioButton", depth: 1, frame: Rect(x: 0, y: 82, width: 200, height: 20),
                         subrole: "AXTabButton"),
            Self.element("box", .other, "AXGroup", depth: 1),
        ]))
    }

    private static let bubble = [
        element("save", .button, "AXButton", depth: 2), element("name", .textField, "AXTextField", depth: 2, value: "ana"),
    ]

    @Test func theBrowsersPasswordBubbleOverAnUnreadPageLeavesThePictureOut() async throws {
        let popover = Self.element("popover", .other, "AXPopover", depth: 1, frame: Rect(x: 600, y: 80, width: 300, height: 200))
        var screen = Self.notPlaced
        screen.elements += [popover] + Self.bubble
        try await Self.withheld(screen)
    }

    /// The bubble took the keyboard, and it is all that is read: nothing says whether the page behind it came.
    @Test(arguments: [("AXWindow", "AXDialog"), ("AXWindow", "AXSystemDialog"), ("AXSheet", nil), ("AXPopover", nil)] as [(String, String?)])
    func aBrowsersBubbleReadAloneLeavesThePictureOut(root: (raw: String, subrole: String?)) async throws {
        try await Self.withheld(Self.screen([
            Self.element("bubble", .other, root.raw, depth: 0, subrole: root.subrole),
        ] + Self.bubble))
    }

    @Test(arguments: [
        readPage,
        // A dialog of the page, read with it.
        screen([element("bubble", .other, "AXSheet", depth: 0),
                element("page", .other, "AXWebArea", depth: 1, frame: Rect(x: 0, y: 0, width: 800, height: 600)), button]),
        // A video in the whole screen: a window with no bars.
        screen([window, element("video", .image, "AXImage", depth: 1)]),
        // Not a browser.
        screen([element("bubble", .other, "AXWindow", depth: 0, subrole: "AXDialog"), button], of: mail),
        page([], app: mail),
    ])
    func whatShowsItsPageKeepsThePicture(snapshot: AccessibilitySnapshot) async throws {
        let (_, observer) = Self.reading(snapshot)
        let update = try await observer.currentObservation()
        #expect(update.image == Self.picture)
        #expect(await observer.mayStillSendPicture(of: update))
    }

    /// The start page has a bar with nothing written in it, and the settings have one with no field: no page is behind them.
    private static let startPage = screen([
        window, bars[0], element("address", .textField, "AXTextField", depth: 2, value: ""),
        element("edit", .button, "AXButton", depth: 1, frame: Rect(x: 900, y: 750, width: 60, height: 24)),
    ])
    private static let settings = screen([
        window, bars[0], element("general", .button, "AXButton", depth: 2),
        element("homepage", .textField, "AXTextField", depth: 1, value: "example.com"),
    ])

    /// With no favorite either, the empty field is all there is: the copy that goes to the model hides it as `<hidden len=0>`.
    private static let bareStartPage = screen([window, bars[0], element("address", .textField, "AXTextField", depth: 2, value: "")])

    @Test(arguments: [startPage, bareStartPage, settings])
    func withNoAddressInTheBarThereIsNoPageToWaitFor(snapshot: AccessibilitySnapshot) async throws {
        let (_, observer) = Self.reading(snapshot)
        let update = try await observer.currentObservation()
        #expect(update.image == Self.picture)
        #expect(await observer.mayStillSendPicture(of: update))
    }

    /// The page is known and has nothing in it yet: a bar erased, one that cannot be read or one with no field does not show it is gone.
    @Test(arguments: [
        [element("address", .textField, "AXTextField", depth: 2, value: "")], [element("address", .textField, "AXTextField", depth: 2)],
        [element("back", .button, "AXButton", depth: 2)],
    ])
    func aKnownPageWithNothingYetWaitsWhateverTheBarSays(inTheBar: [ScreenElement]) async throws {
        let area = Self.element("page", .other, "AXWebArea", depth: 1, frame: Rect(x: 0, y: 100, width: 1_000, height: 700))
        var opening = Self.screen([Self.window, Self.bars[0]] + inTheBar + [area])
        opening.pageFingerprint = 7
        try await Self.withheld(opening)
    }

    /// A reading cut short may have stopped before the address.
    @Test func aCutReadingWithNoAddressStillWaits() async throws {
        var cut = Self.startPage
        cut.truncated = true
        try await Self.withheld(cut)
    }

    /// Where the capture paints what was not read, the picture still goes.
    @Test func elsewhereThePictureGoesAsBefore() async throws {
        let (_, observer) = Self.reading(Self.notPlaced, waits: false)
        #expect(try await observer.currentObservation().image == Self.picture)
        #expect(ScreenObserverConfiguration().picturesWaitForPage == (HostSystem.current == .mac))
    }
}

private struct StillScreen: ScreenSource {
    let frame: ScreenFrame

    func displays() async throws -> [DisplayInfo] { [] }
    func capture(_ config: CaptureConfiguration) async throws -> ScreenFrame { frame }
    func frames(_ config: CaptureConfiguration) -> AsyncThrowingStream<ScreenFrame, Error> { AsyncThrowingStream { _ in } }
    func setActivity(_ level: CaptureActivity) async {}
}
