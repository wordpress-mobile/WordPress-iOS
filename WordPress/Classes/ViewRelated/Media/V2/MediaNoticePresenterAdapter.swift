import WordPressMediaLibrary

@MainActor
struct MediaNoticePresenterAdapter: MediaNoticePresenting {
    func present(_ notice: MediaNotice) {
        Notice(
            title: notice.title,
            message: notice.message,
            actionTitle: notice.action?.title,
            actionHandler: { accepted in
                if accepted {
                    notice.action?.handler()
                }
            }
        )
        .post()
    }
}
