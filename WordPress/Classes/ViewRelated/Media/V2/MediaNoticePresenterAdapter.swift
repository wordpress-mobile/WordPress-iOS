import UIKit
import WordPressMediaLibrary
import WordPressShared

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
        // The observer is added synchronously, right after the state check,
        // so an activation already queued on the main thread still reaches it.
        NotificationCenter.default.observeOnce(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main,
            using: { _ in
                MainActor.assumeIsolated { post() }
            }
        )
    }
}
