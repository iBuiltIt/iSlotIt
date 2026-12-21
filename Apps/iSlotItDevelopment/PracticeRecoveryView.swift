#if (DEBUG && ISLOTIT_DEVELOPMENT_SYNC) || ISLOTIT_CUSTOMER_SYNC
import iSlotItStore
import SwiftUI

struct PracticeRecoveryView: View {
    typealias Action = PracticeSyncRecoveryReview.Action
    let review: PracticeSyncRecoveryReview
    let resolve: (Action) -> Void
    let checkAgain: () -> Void
    @State private var choice: Action?

    var body: some View {
        ContentUnavailableView {
            Label("Recover Your iSlotIt Data", systemImage: "icloud")
        } description: {
            if review.isCommitted {
                Text("Another device started replacing your data. It’s too late to cancel. Finish the replacement to open the verified iCloud copy.")
            } else if review.canCancel && review.canFinish {
                Text("Another device started replacing your data. You can keep your current iCloud data or finish the replacement on all devices.")
            } else if review.canCancel {
                Text("The replacement isn’t ready. You can cancel it and keep your current iCloud data, or check again later.")
            } else {
                Text("iSlotIt could only verify the replacement. Finish replacing your data on all devices or check again later.")
            }
        } actions: {
            if review.canCancel {
                Button("Keep Current Data…") { choice = .cancel }
            }
            if review.canFinish {
                Button("Finish Replacement…") { choice = .finish }
            }
            Button("Check iCloud Again", action: checkAgain)
        }
        .confirmationDialog(choice == .cancel ? "Cancel the replacement on all devices?" : "Finish replacing your data on all devices?",
            isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }),
            titleVisibility: .visible, presenting: choice) { action in
                if action == .cancel {
                    Button("Cancel Replacement and Keep Data") { resolve(action) }
                } else {
                    Button("Finish Replacement", role: .destructive) { resolve(action) }
                }
                Button("Go Back", role: .cancel) {}
            } message: { action in
                if action == .cancel {
                    Text("iSlotIt will open the iCloud data you had before the replacement started.")
                } else if review.discardsUnsent {
                    Text("All devices will use the replacement and discard unsent changes and drafts. If you chose Start Over, your calendar will be empty.")
                } else {
                    Text("All devices will use the replacement and keep unsent changes and drafts separately.")
                }
            }
    }
}
#endif
