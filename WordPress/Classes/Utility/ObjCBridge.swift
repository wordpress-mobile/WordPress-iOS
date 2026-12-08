import Foundation
import WordPressData
import WordPressKit

/// This class is a temporary bridge between Swift-only APIs in Keystone
/// and the remaining Objective-C classes that weren't replaced yet.
///
/// FIXME: Remove when remaining Objective-C usages are gone.
@objc public final class ObjCBridge: NSObject {
    /// Asks the sign-in gate (`SignInGateCoordinator`) to show itself if the default account has no token. Returns
    /// whether the gate handles the error with the given code, in which case the caller should not show its own error.
    @objc public class func showSigninForWPComFixingAuthToken(errorCode: WordPressComRestApiErrorCode) -> Bool {
        NotificationCenter.default.post(name: .wpAccountRequiresShowingSigninForWPComFixingAuthToken, object: nil)
        return SignInGateCoordinator.handlesRequestError(
            code: errorCode,
            coreDataStack: ContextManager.shared,
            defaultAccountUUID: UserSettings.defaultDotComUUID
        )
    }

    @objc public class func showSupportTableViewController() {
        SupportTableViewController().showFromTabBar()
    }

    @objc public class var isWordPress: Bool {
        AppConfiguration.isWordPress
    }

    @objc public class func incrementSignificantEvent() {
        AppRatingUtility.shared.incrementSignificantEvent()
    }

    /// The in-app Notifications bell state, for the legacy Objective-C tab bar.
    @objc @MainActor public class var hasNewNotificationActivity: Bool {
        NotificationActivityService.shared.hasNewActivity
    }

    /// Name of the notification posted when the bell state changes.
    @objc public class var notificationActivityDidChangeNotification: NSNotification.Name {
        .notificationActivityDidChange
    }
}
