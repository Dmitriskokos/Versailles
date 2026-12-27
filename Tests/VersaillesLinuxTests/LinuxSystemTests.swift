import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
@testable import VersaillesLinux

@Suite("What Linux says of itself, and the keys")
struct LinuxSystemTests {
    @Test("The shell gets the keys by its own names", arguments: [
        ("3,32", "<Control><Alt>space", ["Ctrl", "Alt", "Espaço"]), ("6,118", "<Control><Shift>U76", ["Ctrl", "Shift", "V"]),
        ("2,65365", "<Control>Page_Up", ["Ctrl", "Page Up"]), ("0,65478", "F9", ["F9"]), ("3,231", "<Control><Alt>UE7", ["Ctrl", "Alt", "Ç"]),
    ])
    func accelerators(_ saved: String, _ accelerator: String, _ names: [String]) throws {
        let shortcut = try #require(LinuxShortcut(saved))
        #expect(shortcut.text == saved)
        #expect(shortcut.accelerator == accelerator)
        #expect(shortcut.names(["pt-BR"]) == names)
    }

    @Test("Keys that belong to the programs or to the system are refused", arguments: [
        "2,99", "1,65473", "8,32", "3,65473", "0,97", "4,97", "0,65481",
    ])
    func refused(_ saved: String) throws { #expect(try #require(LinuxShortcut(saved)).refusal() == .keys) }

    @Test("The ones of the factory, and the ones people choose, are not", arguments: ["3,32", "6,32", "2,32", "1,32", "0,65478", "6,118"])
    func accepted(_ saved: String) throws { #expect(try #require(LinuxShortcut(saved)).refusal() == nil) }

    @Test("What was not written by this app is no shortcut", arguments: ["", "3", "3,32,1", "16,32", "-1,32", "a,b", "3,99999999"])
    func garbage(_ saved: String) { #expect(LinuxShortcut(saved) == nil) }

    @Test("The app already open is known by its file, also after an update; another program is not it", arguments: [
        ("/usr/lib/versailles/VersaillesLinuxApp", true), ("/usr/lib/versailles/VersaillesLinuxApp (deleted)", true),
        ("/usr/lib/versailles/VersaillesLinuxApp2", false), ("/home/ana/VersaillesLinuxApp", false), (nil, false),
    ])
    func whoHasTheName(_ owner: String?, _ isIt: Bool) {
        let app = "/usr/lib/versailles/VersaillesLinuxApp"
        #expect(SingleInstance.isSame(owner, app) == isIt)
        #expect(SingleInstance.isSame(owner, app + " (deleted)") == isIt)
        #expect(SingleInstance.isSame(owner, nil) == false)
    }

    @Test("The one that is leaving is waited for once, and nobody else is")
    func waitsForWhoIsLeaving() {
        func found(taken: [Bool], owners: [String?]) -> (SingleInstance.Owner, pauses: Int) {
            var taken = taken, owners = owners, pauses = 0
            let owner = SingleInstance.whoHasTheName(mine: "/app", isTaken: { taken.removeFirst() }, owner: { owners.removeFirst() }, pause: { pauses += 1 })
            return (owner, pauses)
        }
        #expect(found(taken: [false], owners: []) == (.nobody, 0))
        #expect(found(taken: [true], owners: ["/app"]) == (.versailles, 0))
        #expect(found(taken: [true], owners: ["/outro"]) == (.another("/outro"), 0))
        #expect(found(taken: [true, false], owners: [nil]) == (.nobody, 1))
        #expect(found(taken: [true, true], owners: [nil, "/app"]) == (.versailles, 1))
        #expect(found(taken: [true, true], owners: [nil, nil]) == (.another(nil), 1))
    }

    @Test("Who cannot open it hears which program to close", arguments: ["pt-BR", "en-US"])
    func whoToClose(_ language: String) {
        #expect(SingleInstance.notice(about: "/opt/outro", languages: [language]).body.contains("/opt/outro"))
        #expect(!SingleInstance.notice(about: nil, languages: [language]).body.contains(":"))
    }

    @Test("The computer as the system's files describe it")
    func hardware() {
        let info = LinuxHardwareProfileProvider.read(cpu: "processor\t: 0\nmodel name\t: Example CPU @ 2.00GHz\n",
                                                     release: "PRETTY_NAME=\"Example 9\"\nNAME=\"Example\"\nVERSION_ID=\"26.04\"\n")
        #expect(info.chip == "Example CPU @ 2.00GHz")
        #expect(info.osName == "Example")
        #expect((info.osVersion.major, info.osVersion.minor) == (26, 4))
        #expect(LinuxHardwareProfileProvider.read(cpu: nil, release: nil).osName == "Linux")
    }

    @Test("Settings that cannot be read are kept aside and leave the microphone closed after a request", arguments: [
        ("<plist version=\"1.0\"><dict><key>a</key><real>0,25</real></dict></plist>", false), ("", false),
        ("<plist version=\"1.0\"><dict><key>a</key><real>0.25</real></dict></plist>", true), (nil, true),
    ])
    func unreadableSettings(contents: String?, isOpen: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("versailles-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = folder.lastPathComponent, file = folder.appendingPathComponent("App.plist")
        let settings = try #require(UserDefaults(suiteName: name))
        defer {
            settings.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        try contents.map { try Data($0.utf8).write(to: file) }
        SavedSettings.check(file, settings, now: Date(timeIntervalSince1970: 7))
        #expect(SavedSettings.conversation(from: settings, areChecked: true).followUpEnabled == isOpen)
        #expect(FileManager.default.contents(atPath: folder.path + "/App-unreadable-7.plist") == (isOpen ? nil : contents.map { Data($0.utf8) }))
        #expect(FileManager.default.fileExists(atPath: file.path) == (isOpen && contents != nil))
    }

    @Test("What the person chose of the conversation stays, and one that is gone while the app runs does not open the microphone")
    func chosenConversation() throws {
        let name = "versailles-test-\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        let nowhere = URL(fileURLWithPath: "/nonexistent/App.plist")
        settings.set(false, forKey: WakeSettings.followUpEnabledKey)
        SavedSettings.check(nowhere, settings)
        #expect(!SavedSettings.conversation(from: settings, areChecked: true).followUpEnabled)
        settings.set(true, forKey: WakeSettings.followUpEnabledKey)
        SavedSettings.check(nowhere, settings)
        #expect(SavedSettings.conversation(from: settings, areChecked: true).followUpEnabled)
        settings.removeObject(forKey: WakeSettings.followUpEnabledKey)
        #expect(!SavedSettings.conversation(from: settings, areChecked: true).followUpEnabled)
    }

    @Test("The languages of the person come from the environment, and the plain one of the machine is English", arguments: [
        (["LANG": "pt_BR.UTF-8"], ["pt-BR"]),
        (["LANG": "en_US.UTF-8", "LANGUAGE": "pt_BR:pt:en"], ["pt-BR", "pt", "en", "en-US"]),
        (["LANG": "pt_BR.UTF-8", "LC_ALL": "en_GB.UTF-8"], ["en-GB"]),
        (["LANG": "ca_ES@valencia", "LC_MESSAGES": ""], ["ca-ES"]),
        (["LANG": "C.UTF-8", "LANGUAGE": "pt_BR"], ["en"]), ([:], ["en"]),
    ])
    func languages(_ environment: [String: String], _ expected: [String]) {
        #expect(Locale.languages(in: environment) == expected)
    }

    @Test("Who has the system in English with the dates or the money of Brazil is heard in Portuguese", arguments: [
        (["LANG": "en_US.UTF-8", "LC_TIME": "pt_BR.UTF-8"], "pt-BR"), (["LANG": "en_US.UTF-8", "LC_MONETARY": "pt_BR.UTF-8"], "pt-BR"),
        (["LANG": "en_US.UTF-8", "LANGUAGE": "en:pt_BR"], "pt-BR"), (["LANG": "pt_PT.UTF-8"], "pt-BR"),
        (["LANG": "en_US.UTF-8", "LC_TIME": "en_GB.UTF-8"], "en-US"), ([:], "en-US"),
    ])
    func speech(_ environment: [String: String], _ expected: String) {
        #expect(WindowsSessionAssembly.speechLocale(in: environment) == expected)
    }

    @Test("The history of a browser is found wherever it was installed from, and only of browsers")
    func history() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("casa-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let wanted = [
            ".config/google-chrome/Default/History", ".config/google-chrome/Profile 1/History", ".config/BraveSoftware/Brave-Browser/Default/History",
            "snap/chromium/common/chromium/Default/History", "snap/firefox/common/.mozilla/firefox/abc.default/places.sqlite",
            ".mozilla/firefox/xyz.default-release/places.sqlite", ".var/app/com.google.Chrome/config/google-chrome/Default/History",
        ]
        for file in wanted + [".config/notes/History", ".config/google-chrome/System Profile/History"] {
            let place = home.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: place)
        }
        let root = home.resolvingSymlinksInPath().path + "/"
        let found = BrowserHistorySources.locate(home: home).map { $0.path.replacingOccurrences(of: root, with: "") }
        #expect(Set(found) == Set(wanted))
        #expect(found.count == wanted.count)
    }

    @Test("Every state of the windows is read, with what a newer extension adds left aside")
    func windows() throws {
        let state = try JSONDecoder().decode(ShellState.self, from: Data("""
            {"windows":[{"id":7,"pid":40,"title":"Notes","kind":0,"app":"org.example.Notes.desktop","wmClass":null,"frame":[10,20,300,200],
            "focused":true,"x11":false,"shown":true,"new":1}],"screens":[{"frame":[0,0,1600,900],"primary":true,"scale":1}],"pointer":[5,6],"overview":false}
            """.utf8))
        #expect(state.front?.id == 7)
        #expect(state.window(of: 40)?.id == 7)
        #expect(state.window(of: 41) == nil)
        #expect(throws: Never.self, "an older extension does not say whether the system asks") { try state.whenFree() }
        var asking = state
        asking.asking = true
        #expect(throws: VersaillesError.self) { try asking.whenFree() }
        var overview = state
        overview.windows[0].focused = false
        #expect(overview.front?.id == 7, "the one on top gets the keyboard back")
        overview.windows[0].shown = false
        #expect(overview.front == nil)
    }

    @Test("A window goes to its half by the shell, with no key: one may be off, or be typed in a terminal", arguments: [
        ("Left", "[0,0,0.5,1]", "true", 40, .pressed), ("Right", "[0.5,0,0.5,1]", "true", 40, .pressed),
        // It needs more than half, the shell refused, another program came to the front.
        ("Right", "[0.5,0,0.5,1]", "false", 40, .notPressed), ("Right", "[0.5,0,0.5,1]", nil, 40, .notPressed), ("Right", nil, "true", 41, .notPressed),
    ] as [(String, String?, String?, Int32, MenuCommandOutcome)])
    func half(_ title: String, _ part: String?, _ answer: String?, _ pid: Int32, _ outcome: MenuCommandOutcome) async {
        let gnome = FakeShell { method in
            switch method {
            case "Windows": """
                {"windows":[{"id":7,"pid":40,"title":"","kind":0,"app":null,"wmClass":null,"frame":[0,0,9,9],"focused":true,"x11":false,"shown":true}],
                "screens":[],"pointer":[0,0],"overview":false,"asking":false}
                """
            case "Place": answer
            default: "null"
            }
        }
        let app = AppRef(bundleID: "org.gnome.Ptyxis", name: "Terminal", pid: pid)
        let done = await LinuxWindowCommand(shell: GnomeShell(bus: gnome.way)).pressMenuItem(
            titledAnyOf: [title], inSubmenuTitledAnyOf: [], in: app, timeout: .seconds(1))
        #expect(done == outcome)
        #expect(gnome.everythingAsked.map(\.method) == (part == nil ? ["Windows"] : ["Windows", "Place"]))
        guard let part else { return }
        let asked = gnome.everythingAsked.last?.arguments ?? ""
        #expect(asked.contains("\"part\":\(part)") && asked.contains("\"id\":7"), "\(asked)")
    }

    /// The gate asks a browser for its address before every other step, and the whole answer of a page that opens took a second.
    @Test("The page of a browser is not read to move its window, and is for every other step", arguments: [
        (HostSystem.linux, true, 0), (.linux, false, 1), (.windows, true, 1), (.mac, true, 1),
    ])
    func thePageIsNotReadToMoveItsWindow(_ system: HostSystem, _ moves: Bool, _ reads: Int) async throws {
        let read = OSAllocatedUnfairLock(initialState: 0)
        let gate = SessionGateEnrichment(readClipboard: { nil }, readPage: { _ in
            read.withLock { $0 += 1 }
            return nil
        }, system: system)
        let keys = try moves ? #require(CommonCommand.windowRight.keys(on: system).first) : KeyCombo(key: "return")
        let browser = AppRef(bundleID: "com.google.Chrome", name: "Google Chrome", pid: 40)
        let result = await gate.enrichment(for: ActionStep(id: UUID(), action: .press(keys), origin: .fastPath),
                                           snapshot: AccessibilitySnapshot(app: browser, elements: [], capturedAt: Date()))
        #expect(result.isWebPage)
        #expect(read.withLock { $0 } == reads)
    }

    @Test("A window that came is known as soon as the shell tells of it, or of the keyboard it took", .timeLimit(.minutes(1)), arguments: [
        ("window", #"{"change":"opened","id":7,"window":{"id":7,"pid":40,"title":"","kind":0,"app":null,"wmClass":null,"frame":[0,0,9,9],"focused":true,"x11":false,"shown":true}}"#),
        ("focus", #"{"id":7,"takesText":false}"#),
    ])
    func newsOfAWindow(_ kind: String, _ details: String) async throws {
        let isOpen = OSAllocatedUnfairLock(initialState: false)
        let gnome = FakeShell { _ in
            let window = #"{"id":7,"pid":40,"title":"","kind":0,"app":null,"wmClass":null,"frame":[0,0,9,9],"focused":true,"x11":false,"shown":true}"#
            return #"{"windows":[\#(isOpen.withLock { $0 } ? window : "")],"screens":[],"pointer":[0,0],"overview":false,"asking":false}"#
        }
        let shell = GnomeShell(bus: gnome.way)
        // Asked again by itself only in an hour: the news is what brings the answer.
        async let front = shell.firstState(within: .seconds(3_600), every: .seconds(3_600)) { $0.front?.id }
        await gnome.wasAsked("Windows")
        isOpen.withLock { $0 = true }
        gnome.tell(kind, details, lasts: .seconds(1))
        #expect(try await front == 7)
        #expect(gnome.everythingAsked.count == 2)
        // With no news it is asked for all the same, until there is no time left.
        var times = 0
        #expect(try await shell.firstState(within: .seconds(60), every: .milliseconds(1)) { _ in
            times += 1
            return times == 3 ? true : nil
        } == true)
        #expect(try await shell.firstState(within: .zero) { _ in Bool?.none } == nil)
    }

    /// What happens to a window after it was placed, and how many times it is put there in all.
    enum After: CaseIterable {
        case nothing, sameSize, ownSize, ownSizeTwice, anotherWindow, touchedFirst, touchedMeanwhile, askedAgain, wasOpenBefore

        var times: Int { self == .ownSize || self == .ownSizeTwice ? 2 : 1 }
    }

    @Test("A window whose program takes its own size again goes back to its place once, unless the person touched it", .timeLimit(.minutes(1)), arguments: After.allCases)
    func keptInItsPlace(_ after: After) async throws {
        @Sendable func window(_ id: Int, _ frame: String) -> String {
            #"{"id":\#(id),"pid":40,"title":"","kind":0,"app":null,"wmClass":null,"frame":\#(frame),"focused":true,"x11":false,"shown":true}"#
        }
        let there = "[800,32,800,868]", away = "[434,222,732,489]"
        let gnome = FakeShell { method in
            switch method {
            case "Windows": #"{"windows":[\#(window(7, there))],"screens":[],"pointer":[0,0],"overview":false,"asking":false}"#
            case "Place": "true"
            default: "null"
            }
        }
        let placed = PlacedWindows(limit: .milliseconds(400), rest: .milliseconds(after == .touchedMeanwhile ? 100 : 1))
        let command = LinuxWindowCommand(shell: GnomeShell(bus: gnome.way), placed: placed), app = AppRef(bundleID: nil, name: "Terminal", pid: 40)
        if after != .wasOpenBefore { placed.opened(7) }
        #expect(await WindowPlace.right.place(app, by: command) == true)
        func changed(_ id: Int, _ frame: String) { gnome.tell("window", #"{"change":"changed","id":\#(id),"window":\#(window(id, frame))}"#, lasts: .seconds(5)) }
        switch after {
        case .nothing: break
        case .sameSize: changed(7, there)
        case .ownSize, .wasOpenBefore: changed(7, away)
        case .ownSizeTwice:
            changed(7, away)
            for _ in 0..<2 { await gnome.wasAsked("Place") }
            changed(7, away)
        case .anotherWindow: changed(8, away)
        case .touchedFirst:
            gnome.tell("click", #"{"x":1,"y":1}"#)
            changed(7, away)
        case .touchedMeanwhile:
            changed(7, away)
            gnome.tell("click", #"{"x":1,"y":1}"#)
        case .askedAgain:
            _ = await command.mayPlaceWindow(of: app)
            changed(7, away)
        }
        await placed.settled()
        #expect(gnome.everythingAsked.filter { $0.method == "Place" }.count == after.times)
    }

    @Test("A setting just saved is there, whoever else asks for the name of the person at the same time", .timeLimit(.minutes(1)))
    func settingsAmongThreads() throws {
        let name = "versailles-test-\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: name))
        let isOver = OSAllocatedUnfairLock(initialState: false), others = DispatchGroup()
        defer {
            isOver.withLock { $0 = true }
            others.wait()
            settings.removePersistentDomain(forName: name)
        }
        for _ in 0..<8 {
            others.enter()
            Thread.detachNewThread {
                while !isOver.withLock({ $0 }) { _ = NSUserName() }
                others.leave()
            }
        }
        let lost = (1...2_000).filter { turn in
            settings.set(turn, forKey: "turn")
            return settings.integer(forKey: "turn") != turn
        }
        #expect(lost.isEmpty)
    }

    @Test("A program that counts from the shadow of its window is told by the size it gives, so a password is covered where it is")
    func shadow() throws {
        var window = try JSONDecoder().decode(ShellWindow.self, from: Data("""
            {"id":7,"pid":40,"title":"Notes","kind":0,"frame":[100,40,780,840],"surface":[88,30,804,865],"focused":true,"x11":false,"shown":true}
            """.utf8))
        func offset(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Point {
            window.layout(root: Rect(x: x, y: y, width: width, height: height)).offset
        }
        #expect(offset(0, 0, 804, 865) == Point(x: 88, y: 30), "from the shadow")
        #expect(offset(0, 0, 780, 840) == Point(x: 100, y: 40), "from the window")
        #expect(offset(12, 10, 780, 840) == Point(x: 88, y: 30), "from the shadow, said in the place")
        #expect(offset(0, 0, 500, 500) == Point(x: 100, y: 40), "neither")
        #expect(window.layout(root: nil).offset == Point(x: 100, y: 40))
        window.surface = nil
        #expect(offset(0, 0, 804, 865) == Point(x: 100, y: 40), "an older extension")
    }

    @Test("On a screen at 200% an old program and the page of Chrome count twice, so a password is covered where it is")
    func enlarged() throws {
        var window = try JSONDecoder().decode(ShellWindow.self, from: Data("""
            {"id":7,"pid":40,"title":"Old","kind":0,"frame":[490,277,300,279],"surface":[477,264,326,305],"focused":true,"x11":true,"shown":true}
            """.utf8))
        let old = window.layout(root: Rect(x: 0, y: -38, width: 600, height: 558))
        #expect(old.onScreen(Rect(x: 14, y: 430, width: 572, height: 34)) == Rect(x: 497, y: 511, width: 286, height: 17))
        #expect(old.inWindow(Point(x: 497, y: 511)) == Point(x: 14, y: 430))
        window.x11 = false
        #expect(window.layout(root: Rect(x: 0, y: 0, width: 600, height: 558)).scale == 1, "only the old ones count in pixels")

        let holder = Rect(x: 0, y: 87, width: 1280, height: 681)
        #expect(AccessibilityBus.scale(ofPage: Rect(x: 0, y: 174, width: 2560, height: 1362), in: holder) == 2)
        #expect(AccessibilityBus.scale(ofPage: Rect(x: 0, y: 109, width: 1600, height: 851), in: holder) == 1.25)
        #expect(AccessibilityBus.scale(ofPage: holder, in: holder) == 1, "Firefox")
        #expect(AccessibilityBus.scale(ofPage: Rect(x: 0, y: 87, width: 1280, height: 5000), in: holder) == 1, "a long page, not a large one")
        #expect(AccessibilityBus.scale(ofPage: nil, in: holder) == 1)
    }

    @Test("Without the extension the page says how to turn it on, and nothing is said when it is on")
    func permissions() async throws {
        let bench = try Bench()
        defer { bench.end() }
        let off = await bench.settings.permissions(.unknown, reads: false).page, on = await bench.settings.permissions(.granted, reads: true).page
        #expect(off.contains(.status(.bad, "Desligada")) && off.contains(.status(.plain, "Sem microfone")))
        #expect(off.contains { if case let .note(text, _) = $0 { text.contains("Saia da sua conta") } else { false } })
        #expect(on.filter { $0 == .status(.ok, "Concedida") }.count == 2)
        #expect(!on.contains { if case .note = $0 { true } else { false } })
    }

    @Test("The system is opened only for what is missing, and only what one can do without is optional", arguments: ["pt-BR", "en-US"])
    func whatIsMissing(_ language: String) async throws {
        let isPortuguese = language == "pt-BR", bench = try Bench(languages: [language])
        defer { bench.end() }
        for hears in [true, false] {
            for reads in [true, false] {
                let (page, step) = await bench.settings.permissions(hears ? .granted : .unknown, reads: reads)
                for lines in [page, step] {
                    #expect(lines.contains { $0.id == "permission.microphone" } == !hears)
                    let details = lines.compactMap { if case let .row(_, detail, _, _) = $0 { detail } else { nil } }
                    #expect(details.map { $0.hasPrefix(isPortuguese ? "Opcional · " : "Optional · ") } == [false, true])
                    #expect(lines.filter { $0.id == "permission.check" }.count == 1)
                }
                // Of them all, and so after the rows but not in the last one.
                #expect(page.last?.id == "permission.check")
                switch page.dropLast().last {
                case .note: #expect(!reads)
                case let .group(title, _, _): #expect(reads && title.isEmpty)
                default: Issue.record("the button is of the last row")
                }
                // In the guide it is under the story, with how many there are.
                let done = (hears ? 1 : 0) + (reads ? 1 : 0)
                #expect(Array(step.prefix(4)) == [
                    .column(.left), .ring(done, of: 2, label: isPortuguese ? "\(done) de 2 permissões concedidas" : "\(done) of 2 permissions granted"),
                    .button("permission.check", isPortuguese ? "Verificar novamente" : "Check Again"), .column(.right),
                ])
            }
        }
    }
}

private extension WindowsSettings {
    /// The page, and the step of the guide, as they are once this was seen.
    func permissions(_ microphone: PermissionStatus, reads: Bool) -> (page: [SettingsLine], step: [SettingsLine]) {
        permissions = .init(microphone: microphone, readsTheScreen: reads)
        return (permissionsPage, permissionsContentLines)
    }
}
