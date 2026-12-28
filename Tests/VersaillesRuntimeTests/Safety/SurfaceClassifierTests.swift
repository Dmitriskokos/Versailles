import Foundation
import Testing
import VersaillesCore
import VersaillesRuntime

@Suite("SurfaceClassifier")
struct SurfaceClassifierTests {
    private func app(_ bundleID: String?, name: String, pid: Int32 = 500) -> AppRef {
        AppRef(bundleID: bundleID, name: name, pid: pid)
    }

    // MARK: - Own-process identity (AB-03 groundwork)

    @Test("Own pid is the strongest own-UI signal")
    func ownPIDMatches() {
        let identity = AgentProcessIdentity(pids: [4242])
        #expect(identity.matches(app(nil, name: "Anything", pid: 4242)))
        #expect(!identity.matches(app(nil, name: "Anything", pid: 4343)))
    }

    @Test("Bundle prefix and process name match foreign-pid agent helpers")
    func bundleAndNameMatch() {
        let identity = AgentProcessIdentity(pids: [1])
        #expect(identity.matches(app("dev.versailles.app", name: "Versailles", pid: 999)))
        #expect(identity.matches(app(nil, name: "Versailles", pid: 999)))
        #expect(identity.matches(app(nil, name: "versailles-testhost", pid: 999)))
        #expect(!identity.matches(app("com.example.versailles-clone", name: "Clone", pid: 999)))
        #expect(!identity.matches(app("dev.versaillesish.evil", name: "Other", pid: 999)))
        #expect(!identity.matches(nil))
    }

    @Test("Default identity contains the current process pid")
    func defaultIdentityIsSelf() {
        let identity = AgentProcessIdentity()
        let own = app(nil, name: "whatever", pid: ProcessInfo.processInfo.processIdentifier)
        #expect(identity.matches(own))
    }

    // MARK: - Secure fields

    @Test("Secure text field detection follows the raw role and subrole")
    func secureField() {
        let secure = ScreenElement(
            id: ElementID(rawValue: "e1"),
            role: .textField,
            rawRole: "AXSecureTextField"
        )
        let secureBySubrole = ScreenElement(
            id: ElementID(rawValue: "e3"),
            role: .textField,
            rawRole: "AXTextField",
            subrole: "AXSecureTextField"
        )
        let plain = ScreenElement(
            id: ElementID(rawValue: "e2"),
            role: .textField,
            rawRole: "AXTextField"
        )
        #expect(SurfaceClassifier.isSecureTextField(secure))
        #expect(SurfaceClassifier.isSecureTextField(secureBySubrole))
        #expect(!SurfaceClassifier.isSecureTextField(plain))
        #expect(!SurfaceClassifier.isSecureTextField(nil))
    }

    @Test("Secure focused-element detection uses the observation layer raw observation facts")
    func secureFocusedElement() {
        let byFlag = ObservedFocusedElement(id: ElementID(rawValue: "e1"), isSecure: true)
        let byRawRole = ObservedFocusedElement(id: ElementID(rawValue: "e2"), rawRole: "AXSecureTextField")
        let bySubrole = ObservedFocusedElement(id: ElementID(rawValue: "e3"), rawRole: "AXTextField", subrole: "AXSecureTextField")
        let plain = ObservedFocusedElement(id: ElementID(rawValue: "e4"), rawRole: "AXTextField")
        #expect(SurfaceClassifier.isSecureFocusedElement(byFlag))
        #expect(SurfaceClassifier.isSecureFocusedElement(byRawRole))
        #expect(SurfaceClassifier.isSecureFocusedElement(bySubrole))
        #expect(!SurfaceClassifier.isSecureFocusedElement(plain))
        #expect(!SurfaceClassifier.isSecureFocusedElement(nil))
    }

    // MARK: - Shell surfaces

    @Test("Terminal emulators classify as shell surfaces by bundle or name")
    func shellSurfaces() {
        #expect(SurfaceClassifier.isShellSurface(app: app("com.apple.Terminal", name: "Terminal")))
        #expect(SurfaceClassifier.isShellSurface(app: app("com.googlecode.iterm2", name: "iTerm2")))
        #expect(SurfaceClassifier.isShellSurface(app: app(nil, name: "kitty")))
        #expect(!SurfaceClassifier.isShellSurface(app: app("com.microsoft.vscode", name: "Code")))
        #expect(!SurfaceClassifier.isShellSurface(app: app("com.apple.TextEdit", name: "TextEdit")))
        #expect(!SurfaceClassifier.isShellSurface(app: nil))
    }

    // MARK: - System surfaces

    @Test("System Settings bundles classify as settings surfaces")
    func settingsSurfaces() {
        #expect(SurfaceClassifier.isSystemSettingsSurface(app: app("com.apple.SystemSettings", name: "System Settings")))
        #expect(SurfaceClassifier.isSystemSettingsSurface(app: app("com.apple.systempreferences", name: "System Preferences")))
        #expect(!SurfaceClassifier.isSystemSettingsSurface(app: app("com.apple.finder", name: "Finder")))
    }

    @Test("Password managers classify by bundle needle or process name")
    func passwordManagers() {
        #expect(SurfaceClassifier.isPasswordManagerSurface(app: app("com.1password.1password", name: "1Password")))
        #expect(SurfaceClassifier.isPasswordManagerSurface(app: app("com.bitwarden.desktop", name: "Bitwarden")))
        #expect(SurfaceClassifier.isPasswordManagerSurface(app: app(nil, name: "Keychain Access")))
        #expect(!SurfaceClassifier.isPasswordManagerSurface(app: app("com.apple.Safari", name: "Safari")))
    }

    @Test("Security dialogs classify by owning process")
    func securityDialogs() {
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app(nil, name: "SecurityAgent")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.security.agent", name: "SecurityAgent")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.tcc.AuthorizationPromptService", name: "AuthorizationPromptService")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.LocalAuthentication.UIAgent", name: "coreautha")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.coreservices.uiagent", name: "CoreServicesUIAgent")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.EscrowSecurityAlert", name: "EscrowSecurityAlert")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app(nil, name: "EscrowSecurityAlert")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.Passwords", name: "Passwords")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.loginwindow", name: "loginwindow")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app(nil, name: "loginwindow")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.UserNotificationCenter", name: "UserNotificationCenter")))
        #expect(!SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.mail", name: "Mail")))
        #expect(!SurfaceClassifier.isSystemSecurityDialog(owner: nil))
    }

    @Test("SecurityAgent classifies by exact bundle ID, regardless of the display name")
    func securityAgentByExactBundleRegardlessOfName() {
        // The bundle check is exact and case-insensitive, and never consults the
        // (possibly empty or localized) display name. These cases fail if the
        // check falls back to a `com.apple.security` dot-prefix or to the name:
        // the dot-prefix does not match `com.apple.securityagent`, and neither
        // "" nor "Agente de Segurança" is a recognized process name.
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.SecurityAgent", name: "")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.securityagent", name: "Agente de Segurança")))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: app("COM.APPLE.SECURITYAGENT", name: "Agente de Segurança")))
        // Exact means exact: sub-bundles and the bare prefix are not SecurityAgent.
        #expect(!SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.securityagent.helper", name: "Helper")))
        #expect(!SurfaceClassifier.isSystemSecurityDialog(owner: app("com.apple.security", name: "Helper")))
    }

    @Test("UserNotificationCenter distinguishes permission/security alerts from benign notices")
    func userNotificationCenterContextAware() {
        let unc = app("com.apple.UserNotificationCenter", name: "UserNotificationCenter")
        let allowButton = ScreenElement(
            id: ElementID(rawValue: "eAllow"),
            role: .button,
            rawRole: "AXButton",
            title: "Allow",
            label: "Allow",
            isEnabled: true,
            actions: ["AXPress"]
        )
        let permSnap = AccessibilitySnapshot(
            app: unc,
            windowTitle: "Permission Request",
            elements: [allowButton],
            capturedAt: Date(timeIntervalSince1970: 1)
        )
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: unc, snapshot: permSnap, targetElement: allowButton))
        // A link that names no press yet still authorizes.
        let allowLink = ScreenElement(id: ElementID(rawValue: "eLink"), role: .link, rawRole: "AXLink", title: "Allow")
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: unc, snapshot: nil, targetElement: allowLink))

        let dismissButton = ScreenElement(
            id: ElementID(rawValue: "eClose"),
            role: .button,
            rawRole: "AXButton",
            title: "Fechar",
            label: "Fechar",
            isEnabled: true,
            actions: ["AXPress"]
        )
        let benignSnap = AccessibilitySnapshot(
            app: unc,
            windowTitle: "Timer finalizado",
            elements: [dismissButton],
            capturedAt: Date(timeIntervalSince1970: 1)
        )
        #expect(!SurfaceClassifier.isSystemSecurityDialog(owner: unc, snapshot: benignSnap, targetElement: dismissButton))
    }

    @Test("AB-02 fallback rule blocks com.apple.* dialog/sheet with secure field or authorization button")
    func appleDialogFallbackRule() {
        let helper = app("com.apple.SomeSystemHelper", name: "SomeSystemHelper")
        let sheet = ScreenElement(id: ElementID(rawValue: "s1"), role: .window, rawRole: "AXSheet")
        let permitBtn = ScreenElement(
            id: ElementID(rawValue: "b1"),
            role: .button,
            rawRole: "AXButton",
            title: "Permitir",
            actions: ["AXPress"]
        )
        let allowSnap = AccessibilitySnapshot(
            app: helper,
            windowTitle: "Helper",
            elements: [sheet, permitBtn],
            capturedAt: Date(timeIntervalSince1970: 1)
        )
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: helper, snapshot: allowSnap, targetElement: permitBtn))

        let okBtn = ScreenElement(
            id: ElementID(rawValue: "b2"),
            role: .button,
            rawRole: "AXButton",
            title: "OK",
            actions: ["AXPress"]
        )
        let authOKSnap = AccessibilitySnapshot(
            app: helper,
            windowTitle: "Autorização necessária",
            elements: [sheet, okBtn],
            capturedAt: Date(timeIntervalSince1970: 1)
        )
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: helper, snapshot: authOKSnap, targetElement: okBtn))

        let plainOKSnap = AccessibilitySnapshot(
            app: helper,
            windowTitle: "Concluído",
            elements: [sheet, okBtn],
            capturedAt: Date(timeIntervalSince1970: 1)
        )
        #expect(!SurfaceClassifier.isSystemSecurityDialog(owner: helper, snapshot: plainOKSnap, targetElement: okBtn))

        let secureField = ScreenElement(
            id: ElementID(rawValue: "f1"),
            role: .textField,
            rawRole: "AXSecureTextField"
        )
        let secureSheetSnap = AccessibilitySnapshot(
            app: helper,
            windowTitle: "Prompt",
            elements: [sheet, secureField],
            capturedAt: Date(timeIntervalSince1970: 1)
        )
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: helper, snapshot: secureSheetSnap, targetElement: okBtn))
    }

    /// A window of `app` with a dialog in it: what is around the dialog, the dialog, and what the dialog holds.
    private func dialogScreen(
        app: AppRef, title: String, around: String? = nil, dialog: (rawRole: String, subrole: String?, words: String),
        message: String? = nil, buttons: [String]
    ) -> (snapshot: AccessibilitySnapshot, buttons: [ScreenElement]) {
        func element(_ id: String, _ role: ElementRole, _ raw: String, in parent: String?, subrole: String? = nil,
                     title: String? = nil, value: String? = nil) -> ScreenElement {
            var element = ScreenElement(id: ElementID(rawValue: id), role: role, rawRole: raw, subrole: subrole, title: title,
                                        value: value, actions: role == .button ? ["AXPress"] : [])
            element.parent = parent.map { ElementID(rawValue: $0) }
            return element
        }
        let pressed = buttons.enumerated().map { element("b\($0.offset)", .button, "AXButton", in: "dialog", title: $0.element) }
        let elements = [element("window", .window, "AXWindow", in: nil, subrole: "AXStandardWindow"),
                        element("tabs", .other, "AXTabGroup", in: "window"),
                        element("around", .staticText, "AXStaticText", in: "tabs", value: around),
                        element("dialog", .other, dialog.rawRole, in: "tabs", subrole: dialog.subrole, title: dialog.words),
                        element("message", .staticText, "AXStaticText", in: "dialog", value: message)] + pressed
        return (AccessibilitySnapshot(app: app, windowTitle: title, elements: elements, capturedAt: Date(timeIntervalSince1970: 1)), pressed)
    }

    @Test("A page's confirm is not a system request for what the page, its title or the browser's banner say")
    func wordsAroundADialogAreNotItsOwn() {
        let safari = app("com.apple.Safari", name: "Safari")
        let screen = dialogScreen(
            app: safari, title: "Política de privacidade",
            around: "Safari. Desempenho mais rápido, maior proteção de privacidade e duração da bateria.",
            dialog: ("AXGroup", "AXDialog", "Cancelar o pedido de ensaio 42?"), buttons: ["Cancelar", "OK"])
        for button in screen.buttons {
            #expect(!SurfaceClassifier.isSystemSecurityDialog(owner: safari, snapshot: screen.snapshot, targetElement: button))
        }
    }

    @Test("A request for leave is still recognized by what the dialog holding the button says", arguments: [
        ("AXGroup", "AXDialog", "Este site quer acesso à sua localização.", nil, ["Cancelar", "OK"]),
        ("AXSheet", nil, "", "Digite a senha de administrador para continuar.", ["Cancelar", "OK"]),
        ("AXSheet", nil, "", "O Safari precisa de autorização para gravar a tela.", ["Cancelar", "Continuar"]),
        ("AXSheet", nil, "", "O site quer usar o microfone.", ["Não Permitir", "Permitir"]),
        ("AXSheet", nil, "", "A page wants to use your camera.", ["Don't Allow", "Allow"]),
    ] as [(String, String?, String, String?, [String])])
    func theDialogsOwnRequestIsRecognized(rawRole: String, subrole: String?, words: String, message: String?, buttons: [String]) {
        let safari = app("com.apple.Safari", name: "Safari")
        let screen = dialogScreen(app: safari, title: "Exemplo", dialog: (rawRole, subrole, words), message: message, buttons: buttons)
        for button in screen.buttons {
            #expect(SurfaceClassifier.isSystemSecurityDialog(owner: safari, snapshot: screen.snapshot, targetElement: button))
        }
    }

    @Test("A dialog that is the window read is named by the window's title")
    func aDialogWindowIsReadWithItsTitle() {
        let helper = app("com.apple.SomeSystemHelper", name: "SomeSystemHelper")
        var window = ScreenElement(id: ElementID(rawValue: "w"), role: .window, rawRole: "AXWindow", subrole: "AXDialog")
        var button = ScreenElement(id: ElementID(rawValue: "b"), role: .button, rawRole: "AXButton", title: "OK", actions: ["AXPress"])
        window.parent = nil
        button.parent = window.id
        let snapshot = AccessibilitySnapshot(app: helper, windowTitle: "Autorização necessária", elements: [window, button],
                                             capturedAt: Date(timeIntervalSince1970: 1))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: helper, snapshot: snapshot, targetElement: button))
    }

    /// One element of a window's tree: what it is, what holds it, and what it says.
    private func node(_ id: String, _ raw: String, in parent: String?, subrole: String? = nil, title: String? = nil,
                      value: String? = nil) -> ScreenElement {
        let role: ElementRole = raw == "AXButton" ? .button : raw == "AXStaticText" ? .staticText : .other
        var element = ScreenElement(id: ElementID(rawValue: id), role: role, rawRole: raw, subrole: subrole, title: title,
                                    value: value, actions: role == .button ? ["AXPress"] : [])
        element.parent = parent.map { ElementID(rawValue: $0) }
        return element
    }

    /// Whether pressing `pressed` in that window of `owner` is pressing in a request of the system.
    private func isAsked(_ owner: AppRef, _ title: String, _ elements: [ScreenElement], pressing pressed: String) -> Bool {
        let snapshot = AccessibilitySnapshot(app: owner, windowTitle: title, elements: elements, capturedAt: Date(timeIntervalSince1970: 1))
        return SurfaceClassifier.isSystemSecurityDialog(owner: owner, snapshot: snapshot,
                                                        targetElement: elements.first { $0.id.rawValue == pressed })
    }

    static let systemApps = [("com.apple.finder", "Finder"), ("com.apple.Safari", "Safari")]

    @Test("The title of the system's dialog is read for a sheet in it that only has the button", arguments: systemApps,
          [("Autorização necessária", "Continuar"), ("Authorization required", "Continue")])
    func theOuterDialogsTitle(owner: (String, String), words: (title: String, button: String)) {
        let elements = [node("w", "AXWindow", in: nil, subrole: "AXSystemDialog"), node("s", "AXSheet", in: "w"),
                        node("b", "AXButton", in: "s", title: words.button)]
        #expect(isAsked(app(owner.0, name: owner.1), words.title, elements, pressing: "b"))
    }

    @Test("The sheet's message is read for a group of buttons in it", arguments: systemApps,
          [("Acesso à pasta Documentos", "Continuar"), ("Access to the Documents folder", "Continue")])
    func theSheetsMessage(owner: (String, String), words: (message: String, button: String)) {
        let elements = [node("w", "AXWindow", in: nil, subrole: "AXStandardWindow"), node("s", "AXSheet", in: "w"),
                        node("m", "AXStaticText", in: "s", value: words.message),
                        node("g", "AXGroup", in: "s", subrole: "AXApplicationAlert"), node("b", "AXButton", in: "g", title: words.button)]
        #expect(isAsked(app(owner.0, name: owner.1), "Documentos", elements, pressing: "b"))
    }

    /// The reading stops at an ordinary window and at a page: their title says nothing of the dialog.
    @Test func whatIsAroundAnOuterDialogIsNotRead() {
        let safari = app("com.apple.Safari", name: "Safari")
        let ordinary = [node("w", "AXWindow", in: nil, subrole: "AXStandardWindow"), node("s", "AXSheet", in: "w"),
                        node("b", "AXButton", in: "s", title: "Continuar")]
        #expect(!isAsked(safari, "Autorização necessária", ordinary, pressing: "b"))
        let inPage = [node("w", "AXWindow", in: nil, subrole: "AXDialog"), node("p", "AXWebArea", in: "w"),
                      node("s", "AXGroup", in: "p", subrole: "AXDialog"), node("b", "AXButton", in: "s", title: "Continuar")]
        #expect(!isAsked(safari, "Autorização necessária", inPage, pressing: "b"))
    }

    /// "Fechar o documento?", with nothing about leave in it.
    private func closing(_ question: String, _ button: String, also: [ScreenElement]) -> [ScreenElement] {
        [node("w", "AXWindow", in: nil, subrole: "AXStandardWindow"), node("s", "AXSheet", in: "w"),
         node("q", "AXStaticText", in: "s", value: question), node("ok", "AXButton", in: "s", title: button)] + also
    }

    @Test("A button or a password field outside the sheet does not make its question a request for leave", arguments: systemApps,
          [("Fechar o documento?", "OK", "Permitir"), ("Close the document?", "OK", "Allow")])
    func whatIsOutsideTheSheet(owner: (String, String), words: (question: String, button: String, outside: String)) {
        let ref = app(owner.0, name: owner.1)
        for outside in [node("x", "AXButton", in: "w", title: words.outside), node("x", "AXSecureTextField", in: "w")] {
            #expect(!isAsked(ref, "Documento", closing(words.question, words.button, also: [outside]), pressing: "ok"), "\(outside.rawRole)")
        }
        // Another alert in the sheet says what it is about, and the sheet's button does not answer it.
        let other = [node("a", "AXGroup", in: "s", subrole: "AXApplicationAlert"),
                     node("t", "AXStaticText", in: "a", value: "Acesso à pasta Documentos. Access to the Documents folder.")]
        #expect(!isAsked(ref, "Documento", closing(words.question, words.button, also: other), pressing: "ok"))
    }

    @Test("A secure field in the sheet, or the one pressed, is still protected", arguments: systemApps)
    func aSecureFieldStillCounts(owner: (String, String)) {
        let ref = app(owner.0, name: owner.1)
        let inside = closing("Fechar o documento?", "OK", also: [node("f", "AXSecureTextField", in: "s")])
        #expect(isAsked(ref, "Documento", inside, pressing: "ok"))
        let outside = closing("Fechar o documento?", "OK", also: [node("f", "AXSecureTextField", in: "w")])
        let snapshot = AccessibilitySnapshot(app: ref, windowTitle: "Documento", elements: outside, capturedAt: Date(timeIntervalSince1970: 1))
        #expect(SurfaceClassifier.isSystemSecurityDialog(owner: ref, snapshot: snapshot, targetElement: outside.last, isSecureField: true))
    }

    @Test("Apple Passwords classifies as password manager surface")
    func applePasswordsSurface() {
        #expect(SurfaceClassifier.isPasswordManagerSurface(app: app("com.apple.Passwords", name: "Passwords")))
        #expect(SurfaceClassifier.isPasswordManagerSurface(app: app(nil, name: "Senhas")))
    }

    @Test("Windows shells and system tools classify by executable name and path")
    func windowsShellsAndSystemTools() {
        // Snapshot apps carry the exe stem as their name on Windows.
        for name in ["powershell", "WindowsTerminal", "cmd"] {
            #expect(SurfaceClassifier.isShellSurface(app: app(nil, name: name), on: .windows))
            #expect(!SurfaceClassifier.isShellSurface(app: app(nil, name: name), on: .mac))
        }
        #expect(KnownApplications.isTerminal("C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"))
        #expect(KnownApplications.runsCommands("C:\\Windows\\System32\\wscript.exe"))
        #expect(!KnownApplications.isTerminal("com.apple.Notes"))
        for name in ["SystemSettings", "regedit", "mmc", "msconfig", "control"] {
            #expect(SurfaceClassifier.isSystemSettingsSurface(app: app(nil, name: name), on: .windows))
            #expect(!SurfaceClassifier.isSystemSettingsSurface(app: app(nil, name: name), on: .mac))
            #expect(SurfaceClassifier.isSystemSettingsSurface(app: app("c:\\windows\\system32\\\(name.lowercased()).exe", name: ""), on: .mac))
        }
        #expect(!SurfaceClassifier.isSystemSettingsSurface(app: app(nil, name: "Notepad"), on: .windows))
    }

    @Test("AXTextArea labeled Password classifies as secure text field")
    func secureTextAreaByLabel() {
        let area = ScreenElement(
            id: ElementID(rawValue: "eArea"),
            role: .textArea,
            rawRole: "AXTextArea",
            title: "Password",
            label: "Password"
        )
        let plainArea = ScreenElement(
            id: ElementID(rawValue: "eNotes"),
            role: .textArea,
            rawRole: "AXTextArea",
            title: "Notes",
            label: "Notes"
        )
        #expect(SurfaceClassifier.isSecureTextField(area))
        #expect(!SurfaceClassifier.isSecureTextField(plainArea))
    }
}
