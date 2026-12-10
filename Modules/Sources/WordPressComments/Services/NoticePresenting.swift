/// TODO: Move the app-wide Notice API into a shared module and remove this bridge.
@MainActor
public protocol NoticePresenting {
    func present(title: String)
}

extension NoticePresenting {
    func presentModerationFailure(_ error: Error) {
        let trashDisabled = error as? CommentModerationError == .trashNotSupported
        present(title: trashDisabled ? Strings.trashNotSupported : Strings.moderationFailed)
    }
}
