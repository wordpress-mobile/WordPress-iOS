import WordPressAPIInternal

/// TODO: Move the app-wide Notice API into a shared module and remove this bridge.
@MainActor
public protocol NoticePresenting {
    func present(title: String)
}

extension NoticePresenting {
    func presentModerationFailure(_ error: Error) {
        if error as? CommentModerationError == .changedElsewhere {
            present(title: Strings.changedElsewhere)
        } else if error as? CommentModerationError == .trashNotSupported {
            present(title: Strings.trashNotSupported)
        } else if (error as? WpApiError)?.isPermissionRefusal == true {
            present(title: Strings.moderationNotPermitted)
        } else {
            present(title: Strings.moderationFailed)
        }
    }
}
