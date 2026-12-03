import UIKit
import BuildSettingsKit
import WordPressData

struct LogOutActionHandler {

    private weak var windowManager: WindowManager?

    init(windowManager: WindowManager? = WordPressAppDelegate.shared?.windowManager) {
        self.windowManager = windowManager
    }

    @MainActor
    func logOut(with viewController: UIViewController) {
        let alert = LogOutAlert.make { [weak viewController] in
            viewController?
                .dismiss(animated: true) {
                    AccountHelper.logOutDefaultWordPressComAccount()
                    windowManager?.showSignInUI()
                }
        }
        viewController.present(alert, animated: true)
    }
}
