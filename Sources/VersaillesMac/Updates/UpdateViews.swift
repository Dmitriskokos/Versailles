import SwiftUI
import VersaillesRuntime

/// Settings › General.
struct GeneralSettingsView: View {
    let updates: UpdateModel
    let preferredLanguages: [String]
    @State private var login: LoginItem

    init(updates: UpdateModel, preferredLanguages: [String] = Locale.preferredLanguages,
         system: (any LoginItemSystem)? = MacLoginItem.installed) {
        self.updates = updates
        self.preferredLanguages = preferredLanguages
        _login = State(initialValue: LoginItem(system: system, preferredLanguages: preferredLanguages))
    }

    var body: some View {
        let text = UpdateText(preferredLanguages: preferredLanguages)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Versailles \(AppVersion.shown(updates.current))").font(.headline)
                    Text(text.status(updates.phase, restartsWhenFree: updates.restartsWhenFree, lastCheck: updates.lastCheck))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                action(text).fixedSize()
            }
            .dobraSurface()
            SettingSwitchRow(title: text.automatic, detail: text.automaticDetail, isOn: updates.automatic,
                             disabled: false, onChange: updates.setAutomatic)
            if login.status != .unavailable {
                SettingSwitchRow(title: login.title, detail: login.detail, isOn: login.status == .on,
                                 disabled: login.status == .requiresApproval, onChange: { login.setEnabled($0) })
                if login.status == .requiresApproval {
                    Button(login.openSettings, action: MacLoginItem.openSettings)
                }
            }
        }
        .onAppear { login.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh() }
    }

    @ViewBuilder private func action(_ text: UpdateText) -> some View {
        switch updates.phase {
        case .checking, .downloading, .installing: MareProgress()
        case .ready:
            Button(updates.restartsWhenFree ? text.cancel : text.restartNow, action: updates.restart)
        case let .available(version): Button(text.openPage) { updates.openChanges(of: version) }
        case .installed: EmptyView()
        case .idle, .upToDate, .failed, .waiting: Button(text.lookNow, action: updates.check)
        }
    }
}
