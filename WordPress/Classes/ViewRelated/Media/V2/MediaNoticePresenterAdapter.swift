import UIKit
import WordPressMediaLibrary

@MainActor
struct MediaNoticePresenterAdapter: MediaNoticePresenting {
    func present(_ notice: MediaNotice) {
        let post = { Notice(title: notice.title, message: notice.message).post() }
        guard UIApplication.shared.applicationState == .background else {
            return post()
        }
        // `NoticePresenter` drops a notice without `notificationInfo` while
        // the app is in the background. A save can fail there after the user
        // switches apps, so show its notice once the app is active again.
        Task { @MainActor in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                break
            }
            post()
        }
    }
}
