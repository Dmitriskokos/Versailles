import AppKit
import SwiftUI
import Testing
@testable import VersaillesMac
@testable import VersaillesRuntime

@MainActor
struct QuebraGalhoViewTests {
    @Test func onlyTheHardwareFamilyIsUsed() {
        #expect(SignInSystem.macFamily("MacBookPro18,3") == "MacBook Pro")
        #expect(SignInSystem.macFamily("Macmini9,1") == "Mac mini")
        #expect(SignInSystem.macFamily("Mac15,7") == "Mac")
        #expect(SignInSystem.macFamily("someone.local") == "Mac")
    }

    @Test func signInStatesFitTheEditor() throws {
        let link = try #require(URL(string: "https://app.quebragalho.dev/confirm"))
        let states: [(String, QuebraGalhoAccount.Phase)] = [
            ("entrar", .signedOut), ("abrindo", .starting),
            ("esperando", .waiting(.init(code: "TEST-ABCD", link: link))),
            ("conectado", .connected("Versailles · MacBook Pro")), ("saindo", .signingOut),
            ("negado", .failed(.denied)), ("vencido", .failed(.expired)), ("sem-rede", .failed(.offline)),
            ("indisponivel", .failed(.unavailable)), ("cofre", .failed(.storage)),
            ("revogar", .failed(.revokeManually)), ("reconectar", .reconnect),
        ]
        let folder = ProcessInfo.processInfo.environment["VERSAILLES_QG_SNAPSHOTS"]
        for scheme in [ColorScheme.light, .dark] {
            let appearance = scheme == .dark ? "escuro" : "claro"
            let panels = states.map { _, phase in
                VStack(alignment: .leading, spacing: 11) {
                    Text("QuebraGalho").font(.headline)
                    QuebraGalhoPanel(phase: phase, manual: .constant(false)) { _ in }
                }
                .frame(width: 450, alignment: .leading).padding(22)
            }
            for (index, panel) in panels.enumerated() {
                try render(panel, scheme, folder, "\(states[index].0)-\(appearance)")
            }
            if folder != nil {
                let gallery = VStack(alignment: .leading, spacing: 0) {
                    ForEach(panels.indices, id: \.self) { index in
                        if index > 0 { Divider() }
                        panels[index]
                    }
                }
                try render(gallery, scheme, folder, "estados-\(appearance)", individual: false)
            }
        }
    }

    private func render(_ view: some View, _ scheme: ColorScheme, _ folder: String?, _ name: String, individual: Bool = true) throws {
        let content = view
            .background(scheme == .dark ? Color(dobra: 0x222328) : Color(dobra: 0xfbf9f5))
            .environment(\.colorScheme, scheme)
        let host = NSHostingView(rootView: content)
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        if individual { #expect(host.bounds.height > 65 && host.bounds.height < 260) }
        guard let folder else { return }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
