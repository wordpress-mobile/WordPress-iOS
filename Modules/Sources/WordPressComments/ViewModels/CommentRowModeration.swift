import Observation
import WordPressAPIInternal

struct CommentSwipeActions {
    let leading: CommentModerationAction?
    let trailing: CommentModerationAction?

    init(status: CommentListItem.Status, permission: CommentModerationPermission, inFlight: Bool) {
        guard permission == .held, !inFlight else {
            (leading, trailing) = (nil, nil)
            return
        }
        (leading, trailing) =
            switch status {
            case .pending: (.approve, .trash)
            case .approved: (.unapprove, .trash)
            case .spam, .trash: (.restore, nil)
            case .other: (nil, nil)
            }
    }
}

/// A refusal belongs to the list where the user swiped. Other lists may
/// have their own server hints for the same comment.
@MainActor
@Observable
final class CommentRowModeration {
    private var refusedIDs: Set<Int64> = []

    func permission(for row: CommentListItem, isSiteModerator: Bool?) -> CommentModerationPermission {
        refusedIDs.contains(row.id) ? .notHeld : row.moderationPermission(isSiteModerator: isSiteModerator)
    }

    func didLoad(_ rows: [CommentListItem]) {
        guard !refusedIDs.isEmpty else { return }
        refusedIDs.subtract(rows.map(\.id))
    }

    func perform(
        _ action: CommentModerationAction,
        on row: CommentListItem,
        using coordinator: CommentsModerationCoordinator,
        noticePresenter: any NoticePresenting
    ) async {
        do {
            try await coordinator.perform(action, on: row)
        } catch let error as WpApiError where error.isMissingComment {
            noticePresenter.present(title: Strings.moderationFailed)
        } catch {
            if (error as? WpApiError)?.isPermissionRefusal == true {
                refusedIDs.insert(row.id)
            }
            noticePresenter.presentModerationFailure(error)
        }
    }
}
