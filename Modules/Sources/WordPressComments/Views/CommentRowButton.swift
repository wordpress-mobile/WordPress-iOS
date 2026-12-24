import SwiftUI

/// A list row that opens a comment.
///
/// This is a `Button` with its own chevron, not a `NavigationLink`. A link in
/// the row pops the detail screen when moderation removes the row, and
/// value-based links are disabled because Comments has no `NavigationStack`
/// above it. The owner pushes the detail screen with a hidden link outside
/// its rows.
struct CommentRowButton: View {
    let item: CommentListItem
    let context: CommentDetailContext
    let moderation: CommentRowModeration
    let permission: CommentModerationPermission
    let titleState: PostTitleResolver.TitleState
    let showsPendingStatus: Bool
    let action: () -> Void

    var body: some View {
        let inFlight = context.coordinator.isMutating(id: item.id)
        let swipes = CommentSwipeActions(status: item.status, permission: permission, inFlight: inFlight)
        Button(action: action) {
            HStack {
                CommentRowView(
                    item: item,
                    titleState: titleState,
                    showsPendingStatus: showsPendingStatus
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                if inFlight {
                    ProgressView().accessibilityHidden(true)
                } else {
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .opacity(inFlight ? 0.5 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(inFlight ? Strings.updating : "")
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if let leading = swipes.leading {
                swipeButton(leading)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if let trailing = swipes.trailing {
                swipeButton(trailing)
            }
        }
        .accessibilityIdentifier("comment-row-\(item.id)")
    }

    private func swipeButton(_ action: CommentModerationAction) -> some View {
        Button {
            Task {
                await moderation.perform(
                    action,
                    on: item,
                    using: context.coordinator,
                    noticePresenter: context.noticePresenter
                )
            }
        } label: {
            Label(action.title, systemImage: action.systemImage)
        }
        .labelStyle(.iconOnly)
        .tint(swipeTint(for: action))
    }

    private func swipeTint(for action: CommentModerationAction) -> Color {
        switch action {
        case .approve: .green
        case .unapprove: .gray
        case .restore: .accentColor
        case .trash, .spam, .delete: .red
        }
    }
}
