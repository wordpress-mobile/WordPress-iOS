import UIKit
import BuildSettingsKit
import WordPressData
import WordPressUI

/// The confirmation shown before logging out of WordPress.com. Logging out deletes the posts that were never
/// uploaded, so the alert warns about them.
@MainActor
enum LogOutAlert {
    static func make(
        localPostCount: Int = AbstractPost.countLocalPosts(in: ContextManager.shared.mainContext),
        logOut: @escaping @MainActor () -> Void
    ) -> UIAlertController {
        let alert = UIAlertController(
            title: title(localPostCount: localPostCount),
            message: nil,
            preferredStyle: .alert
        )
        alert.addActionWithTitle(Strings.cancelAction, style: .cancel)
        alert.addActionWithTitle(Strings.logoutAction, style: .destructive) { _ in
            logOut()
        }
        return alert
    }

    static func title(localPostCount: Int) -> String {
        guard localPostCount > 0 else {
            return Strings.defaultTitle
        }

        let format = localPostCount > 1 ? Strings.unsavedTitlePlural : Strings.unsavedTitleSingular
        return String(format: format, localPostCount)
    }
}

private enum Strings {
    static var defaultTitle: String {
        switch BuildSettings.current.brand {
        case .wordpress:
            NSLocalizedString(
                "Log out of WordPress?",
                comment: "LogOut confirmation text, whenever there are no local changes"
            )
        case .jetpack:
            NSLocalizedString(
                "Log out of Jetpack?",
                comment: "LogOut confirmation text, whenever there are no local changes"
            )
        case .reader:
            NSLocalizedString(
                "Log out of Reader?",
                comment: "LogOut confirmation text, whenever there are no local changes"
            )
        }
    }

    static let unsavedTitleSingular = NSLocalizedString(
        "You have changes to %d post that hasn't been uploaded to your site. Logging out now will delete those changes. Log out anyway?",
        comment:
            "Warning displayed before logging out. The %d placeholder will contain the number of local posts (SINGULAR!)"
    )
    static let unsavedTitlePlural = NSLocalizedString(
        "You have changes to %d posts that haven’t been uploaded to your site. Logging out now will delete those changes. Log out anyway?",
        comment:
            "Warning displayed before logging out. The %d placeholder will contain the number of local posts (PLURAL!)"
    )
    static let cancelAction = NSLocalizedString("Cancel", comment: "Verb. A button title. Tapping cancels an action.")
    static let logoutAction = NSLocalizedString(
        "Log Out",
        comment: "Button for confirming logging out from WordPress.com account"
    )
}
