import SwiftUI

struct NotificationPagingButtons: View {
    @MainActor
    final class Model: ObservableObject {
        let notificationID: String
        @Published var isVisible = false
        @Published var hasPrevious = false
        @Published var hasNext = false

        init(notificationID: String) {
            self.notificationID = notificationID
        }
    }

    @ObservedObject var model: Model
    let previous: () -> Void
    let next: () -> Void

    var body: some View {
        if model.isVisible {
            HStack {
                Button(action: previous) {
                    Label(
                        NSLocalizedString(
                            "Previous notification",
                            comment: "Accessibility label for the previous notification button"
                        ),
                        systemImage: "chevron.down"
                    )
                }
                .disabled(!model.hasPrevious)
                Button(action: next) {
                    Label(
                        NSLocalizedString(
                            "Next notification",
                            comment: "Accessibility label for the next notification button"
                        ),
                        systemImage: "chevron.up"
                    )
                }
                .disabled(!model.hasNext)
            }
            .labelStyle(.iconOnly)
        }
    }
}
