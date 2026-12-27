import Foundation
import VersaillesCore

/// Shared by copies of a gate context, including the one kept while asking. Replacing or editing its snapshot starts a new reading.
final class GateReading: @unchecked Sendable {
    private let lock = NSLock()
    private var tree: ScreenTree?
    private var dialog: Bool?
    private var payment: Payment?
    var hasReadPayment: Bool { lock.withLock { payment != nil } }

    struct Payment {
        let focus: ElementID?
        let elements: [ScreenElement]
        let reading: PaymentReading
    }

    func tree(in snapshot: AccessibilitySnapshot) -> ScreenTree {
        lock.withLock {
            if let tree { return tree }
            let result = ScreenTree(snapshot)
            tree = result
            return result
        }
    }

    func hasDialog(in snapshot: AccessibilitySnapshot) -> Bool {
        lock.withLock {
            if let dialog { return dialog }
            let result = snapshot.elements.contains(where: DialogText.isDialog)
            dialog = result
            return result
        }
    }

    func payment(in snapshot: AccessibilitySnapshot, focus: ScreenElement?) -> Payment {
        lock.withLock {
            if let payment, payment.focus == focus?.id { return payment }
            let elements = DialogText.withoutTheDraft(in: focus, of: snapshot).elements
            let result = Payment(focus: focus?.id, elements: elements, reading: PaymentReading(elements))
            payment = result
            return result
        }
    }
}
