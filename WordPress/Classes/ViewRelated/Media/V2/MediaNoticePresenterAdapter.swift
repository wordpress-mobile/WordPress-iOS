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
        // The observer is added synchronously, right after the state check,
        // so an activation already queued on the main thread still reaches it.
        let registration = ObserverRegistration()
        registration.token = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                registration.remove()
                post()
            }
        }
    }
}

/// Holds a block-based observer so its own block can remove it.
private final class ObserverRegistration: @unchecked Sendable {
    var token: NSObjectProtocol?

    func remove() {
        guard let token else { return }
        NotificationCenter.default.removeObserver(token)
        self.token = nil
    }
}
