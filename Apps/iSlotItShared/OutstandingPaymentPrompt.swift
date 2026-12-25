import SwiftUI
import iSlotItStore

struct SavedSessionPurchase {
    let id: UUID
    var firstPayment: VisitPurchaseApplication? = nil
    var appliedAtPurchase = false
}

/// The editor stays locked once the receipt commits. Neither cancelling
/// this prompt nor dismissing an error can submit the purchase again.
struct OutstandingPaymentPrompt: ViewModifier {
    let purchase: SavedSessionPurchase?
    let reader: PracticeReader
    let store: PracticeStore
    var binding: PracticeSyncBinding? = nil
    var verify: () throws -> Void = {}
    let finish: () -> Void

    @State private var preview: OutstandingPayments?
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .disabled(purchase != nil)
            .task(id: purchase?.id) {
                guard let purchase else { return }
                if let first = purchase.firstPayment, first != .complete && first != .applied {
                    finish()
                    return
                }
                do {
                    let review = try await reader.read { try $0.outstandingPayments(after: purchase.id) }
                    guard !Task.isCancelled else { return }
                    if let review { preview = review } else { finish() }
                } catch {
                    if !Task.isCancelled { failed = true }
                }
            }
            .alert("Apply sessions to unpaid visits?", isPresented: Binding(
                get: { preview != nil }, set: { if !$0 { preview = nil } }
            ), presenting: preview) { review in
                Button("Not Now", role: .cancel, action: finish)
                Button(review.applying == review.unpaid ? "Apply All" : "Apply \(review.applying)") {
                    do {
                        try verify()
                        try store.applyOutstandingPayments(review, binding: binding)
                        finish()
                    } catch {
                        failed = true
                    }
                }
            } message: { review in
                Text(message(review))
            }
            .alert("Purchase recorded", isPresented: $failed) {
                Button("OK", role: .cancel, action: finish)
            } message: {
                Text("No additional sessions were applied. Check Needs Payment in History before recording another purchase.")
            }
    }

    private func message(_ review: OutstandingPayments) -> String {
        let firstPaid = purchase?.firstPayment != nil || purchase?.appliedAtPurchase == true
        let saved = firstPaid ? "Purchase recorded and 1 session applied to this visit." : "Purchase recorded."
        let visits = review.unpaid == 1 ? "1 matching unpaid visit" : "\(review.unpaid) matching unpaid visits"
        let header = "\(saved)\n\n\(review.name) has \(visits) (\(review.package.label))."
        let left = review.unpaid - review.applying
        if left > 0 {
            let oldest = review.applying == 1 ? "the oldest visit" : "the \(review.applying) oldest visits"
            let remaining = left == 1 ? "1 visit will remain unpaid." : "\(left) visits will remain unpaid."
            return "\(header) Pay \(oldest) first? \(remaining)"
        }
        let count = review.applying == 1 ? "1 session" : "\(review.applying) sessions"
        return "\(header) Using \(count) will leave \(review.available - review.applying) available."
    }
}
