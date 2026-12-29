import VersaillesCore

/// Tracks whether every completed action of a turn happened in one application, so "fecha ele"
/// said next knows which program the previous turn acted in (whether chosen locally or by the model).
struct TurnProgram: Sendable {
    private var app: AppRef?
    private var mixed = false
    private var closed = false

    mutating func record(_ action: Action, resultApp: AppRef?, front: AppRef?) {
        if case .wait = action { return }
        if case let .press(combo) = action,
           combo.key == "q" && combo.modifiers == [.command] || combo.windowsCommand == .quitApp {
            closed = true
            return
        }
        if case .openApplication = action {
            guard let opened = resultApp else { mixed = true; return }
            note(opened)
            return
        }
        if case let .activate(activated) = action {
            note(activated)
            return
        }
        guard let target = resultApp ?? front else { mixed = true; return }
        note(target)
    }

    mutating func recordPlacement(in front: AppRef?) {
        guard let front else { mixed = true; return }
        note(front)
    }

    var single: AppRef? { mixed || closed ? nil : app }

    private mutating func note(_ candidate: AppRef) {
        if let app {
            if !SessionCoordinator.sameApplication(app, candidate) { mixed = true }
        } else {
            app = candidate
        }
    }
}
