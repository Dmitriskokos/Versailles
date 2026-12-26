import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// What the pages shared with Windows and the Mac say, and how it is said here.
let wordsOfLinux: [(theirs: String, here: String)] = [
    ("no Gerenciador de Credenciais do Windows", "no chaveiro do sistema"), ("in the Windows Credential Manager", "in the system keyring"),
    ("O Windows não confirmou a chave no Gerenciador de Credenciais.", "O chaveiro do sistema não confirmou a chave."),
    ("Windows could not confirm the key in Credential Manager.", "The system keyring could not confirm the key."),
    ("Cofre de chaves do Windows", "Chaveiro do sistema"), ("Windows Credential Manager", "System keyring"),
    ("O Windows não guardou a chave, e nada foi alterado.", "O chaveiro do sistema não guardou a chave, e nada foi alterado. Salve de novo e, se ele pedir uma senha, digite-a."),
    ("Windows did not store the key, and nothing was changed.", "The system keyring did not store the key, and nothing was changed. Save again and, if it asks for a password, type it."),
    ("é do Windows ou dos programas", "é do sistema ou dos programas"), ("belongs to Windows or to", "belongs to the system or to"),
    ("troca o idioma do teclado no Windows", "troca o idioma do teclado"), ("changes the keyboard language in Windows", "changes the keyboard language"),
    ("Pede ao Windows", "Pede ao sistema"), ("Asks Windows", "Asks the system"),
    ("Abrir Som no Windows", "Abrir Som nas Configurações"), ("Open Sound in Windows", "Open Sound in Settings"),
    ("Como o Windows", "Como o sistema"), ("Same as Windows", "Same as the system"),
    ("Vidro claro ou escuro, conforme o tema do Windows.", "Clara ou escura, conforme o estilo do sistema."),
    ("Light or dark glass, following the Windows theme.", "Light or dark, following the style of the system."),
    ("Vidro escuro, sempre.", "Sempre escura."), ("Always dark glass.", "Always dark."),
    ("Vidro claro, sempre.", "Sempre clara."), ("Always light glass.", "Always light."),
    ("Com os efeitos de transparência desligados no Windows, a barra usa fundo sólido.", "O estilo do sistema fica em Configurações › Aparência."),
    ("With transparency effects off in Windows, the bar has a solid background.", "The style of the system is in Settings › Appearance."),
    ("fica perto do relógio, atrás da setinha\u{00A0}^; você pode arrastá-lo para fora para deixá-lo à vista.", "fica no alto da tela, à direita."),
    ("sits near the clock behind the ^\u{00A0}arrow; you can drag it out to keep it visible.", "is at the top of the screen, on the right."),
    // Local mode keeps the voice on this computer too, and only the voice over the internet is told the words of the person.
    ("A transcrição e a voz são escolhidas à parte.", "A voz pela internet também fica desligada."),
    ("Transcription and voice are chosen separately.", "Voice over the internet is off too."),
    ("Valem na voz deste computador e na pela internet.", "Só valem na voz pela internet."),
    ("Used by voice on this computer and over the internet.", "Only the voice over the internet uses them."),
    ("volta após 60 segundos sem uso", "volta após 5 minutos sem uso"), ("freed after 60 seconds idle", "freed after 5 minutes idle"),
    // No program outside a sandbox is asked for the microphone: without it there is none.
    ("Libere o microfone nas permissões para testar.", "Ligue um microfone para testar."),
    ("Allow the microphone in permissions to test.", "Connect a microphone to test."),
    ("Microfone sem permissão", "Nenhum microfone encontrado"), ("Microphone not allowed", "No microphone found"),
    ("Mexer no mouse ou teclado pausa o Versailles.", "Clicar ou digitar pausa o Versailles."),
    ("Using the mouse or keyboard pauses Versailles.", "Clicking or typing pauses Versailles."),
    // PORT: goes away once the extension tells when the shortcut goes down and up.
    ("Segure o atalho para falar; um toque rápido abre o campo para digitar.", "O atalho abre a barra e começa a ouvir. Para escrever, é só digitar."),
    ("Hold the shortcut to speak; a quick tap opens the field to type.", "The shortcut opens the bar and starts listening. To write, just type."),
    ("Segure o atalho e fale: soltar envia o pedido. Um toque rápido abre o campo para digitar, e Esc cancela.",
     "O atalho abre a barra e começa a ouvir. Para escrever, é só digitar. Esc cancela."),
    ("Hold the shortcut and speak: releasing sends the request. A quick tap opens the field to type, and Esc cancels.",
     "The shortcut opens the bar and starts listening. To write, just type. Esc cancels."),
]

func onLinux(_ text: String) -> String { wordsOfLinux.reduce(text) { $0.replacingOccurrences(of: $1.theirs, with: $1.here) } }

/// What the Permissions page knows of the desktop, as last looked at.
struct PermissionsPageState {
    var microphone = PermissionStatus.unknown
    var readsTheScreen = false
}

/// Permissions. Nothing here is allowed one by one: the extension of GNOME is on or it is not.
extension WindowsSettings {
    func takePermissions(_ id: String, _ value: String) async -> Taken {
        switch id {
        case "permission.microphone": await outside.openMicrophoneSettings()
        case "permission.sound": await outside.openSoundSettings()
        case "permission.check":
            await lookAtPermissions()
            if welcome { await refreshWelcomeState() }
            return .shown
        default: return .elsewhere
        }
        return .quiet
    }

    func lookAtPermissions() async {
        permissions.microphone = await outside.microphone()
        permissions.readsTheScreen = await GnomeShell().answers()
    }

    var microphoneButton: SettingsLine { .button("permission.microphone", text("Abrir no sistema", "Open in the system")) }

    var permissionsPage: [SettingsLine] {
        [.page(.permissions, title: text("Permissões", "Permissions"))] + permissionsContentLines
    }

    var permissionsContentLines: [SettingsLine] {
        let allowed = SettingsLine.status(.ok, text("Liberado", "Allowed")), reads = permissions.readsTheScreen
        return [
            .group(text("O que o sistema libera", "What the system allows")),
            .button("permission.check", text("Verificar novamente", "Check Again"), .link),
            .row(text("Microfone", "Microphone"), text("Para ouvir seus pedidos.", "To hear your requests.")),
            permissions.microphone == .granted ? allowed : .status(.plain, text("Nenhum microfone encontrado", "No microphone found")),
            microphoneButton,
            .row(text("Ler a tela, clicar e digitar", "Read the screen, click and type"),
                 text("Pela extensão do GNOME que vem com o Versailles.", "Through the GNOME extension that comes with Versailles.")),
            reads ? allowed : .status(.bad, text("Desligada", "Off")),
        ] + (reads ? [] : [
            .note(text("Saia da sua conta e entre de novo para o GNOME ligar a extensão. Se continuar desligada, ligue-a no app Extensões.",
                       "Log out and in again for GNOME to turn the extension on. If it stays off, turn it on in the Extensions app.")),
        ])
    }
}
