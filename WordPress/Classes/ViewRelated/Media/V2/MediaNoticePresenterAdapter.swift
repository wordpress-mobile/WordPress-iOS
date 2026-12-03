import WordPressMediaLibrary

@MainActor
struct MediaNoticePresenterAdapter: MediaNoticePresenting {
    func present(_ notice: MediaNotice) {
        Notice(title: notice.title, message: notice.message).post()
    }
}
