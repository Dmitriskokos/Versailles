import Foundation

/// The question that was on the screen as the person entered what they typed, where another program or another thread draws it.
public struct QuestionOnScreen: Sendable, Equatable {
    public let id: UUID
    /// For how long it had been drawn by then, as whoever draws it counts.
    public let drawnFor: Int

    /// Nobody has read a question sooner: the wait of the Mac's buttons (`NotchOverlay.render`).
    public static let toBeReadMilliseconds = 850

    public init(id: UUID, drawnFor: Int) {
        (self.id, self.drawnFor) = (id, drawnFor)
    }
}
