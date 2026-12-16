import BuildSettingsKit
import SwiftUI
import UIKit
import WordPressData
import WordPressShared

struct ApplicationPasswordCreatedNoticeContent {
    let title: String
    let message: String
}

/// Presents an in-app Notice after automatic application password creation succeeds,
/// holding it in memory until the app becomes active if creation finished in the background.
@MainActor
final class ApplicationPasswordCreatedNoticePresenter {
    static let shared = ApplicationPasswordCreatedNoticePresenter()

    private let coreDataStack: CoreDataStack
    private let appBrand: AppBrand
    private let applicationState: () -> UIApplication.State
    private let notificationCenter: NotificationCenter
    private let windowManager: () -> WindowManager?
    private let postNotice: (Notice) -> Void

    private var pendingBlogIDs: [TaggedManagedObjectID<Blog>] = []
    private var activeObserver: NSObjectProtocol?

    init(
        coreDataStack: CoreDataStack = ContextManager.shared,
        appBrand: AppBrand = BuildSettings.current.brand,
        applicationState: @escaping () -> UIApplication.State = { UIApplication.shared.applicationState },
        notificationCenter: NotificationCenter = .default,
        windowManager: @escaping () -> WindowManager? = { WordPressAppDelegate.shared?.windowManager },
        postNotice: @escaping (Notice) -> Void = { $0.post() }
    ) {
        self.coreDataStack = coreDataStack
        self.appBrand = appBrand
        self.applicationState = applicationState
        self.notificationCenter = notificationCenter
        self.windowManager = windowManager
        self.postNotice = postNotice
    }

    nonisolated static func makeNoticeContent(
        appName: String,
        siteAddress: String
    ) -> ApplicationPasswordCreatedNoticeContent {
        ApplicationPasswordCreatedNoticeContent(
            title: Strings.title,
            message: String.localizedStringWithFormat(Strings.messageFormat, appName, siteAddress)
        )
    }

    func present(for blogID: TaggedManagedObjectID<Blog>) {
        guard applicationState() == .background else {
            postNoticeIfSiteExists(for: blogID)
            return
        }

        // `NoticePresenter` drops a notice without `notificationInfo` while the app is in
        // the background. Hold the site identifier in memory and post when the app becomes
        // active, if the site still exists. The observer is registered synchronously after
        // the state check so an activation already queued on the main thread still reaches it.
        pendingBlogIDs.append(blogID)
        guard activeObserver == nil else {
            return
        }
        activeObserver = notificationCenter.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushPendingNotices()
            }
        }
    }

    private func flushPendingNotices() {
        if let activeObserver {
            notificationCenter.removeObserver(activeObserver)
            self.activeObserver = nil
        }

        let blogIDs = pendingBlogIDs
        pendingBlogIDs.removeAll()

        for blogID in blogIDs {
            postNoticeIfSiteExists(for: blogID)
        }
    }

    private func postNoticeIfSiteExists(for blogID: TaggedManagedObjectID<Blog>) {
        guard let blog = existingBlog(for: blogID),
            let siteAddress = blog.displayURL,
            !siteAddress.isEmpty
        else {
            return
        }

        let content = Self.makeNoticeContent(
            appName: SelfHostedSiteAuthenticator.appName(for: appBrand),
            siteAddress: siteAddress
        )
        let notice = Notice(
            title: content.title,
            message: content.message,
            actionTitle: SharedStrings.Button.view,
            actionHandler: { [weak self] accepted in
                guard accepted else { return }
                MainActor.assumeIsolated {
                    self?.presentApplicationPasswordsSheet(for: blogID)
                }
            }
        )
        postNotice(notice)
    }

    private func presentApplicationPasswordsSheet(for blogID: TaggedManagedObjectID<Blog>) {
        // Resolve the topmost presented view controller from the app's own window rather than
        // the key window, because the re-authentication gate hosts its own key overlay window
        // that nothing may cover.
        guard let blog = existingBlog(for: blogID),
            let presenter = windowManager()?.topmostPresentedViewController,
            !(presenter is UIAlertController)
        else {
            return
        }

        let navigationController = UINavigationController()
        let rootView =
            ApplicationPasswordRequiredView.applicationPasswords(
                for: blog,
                presentingViewController: navigationController
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SharedStrings.Button.done) { [weak navigationController] in
                        navigationController?.presentingViewController?.dismiss(animated: true)
                    }
                }
            }
        let hostingController = UIHostingController(rootView: rootView)
        navigationController.setViewControllers([hostingController], animated: false)
        presenter.present(navigationController, animated: true)
    }

    private func existingBlog(for blogID: TaggedManagedObjectID<Blog>) -> Blog? {
        guard let blog = try? coreDataStack.mainContext.existingObject(with: blogID),
            !blog.isDeleted
        else {
            return nil
        }
        return blog
    }
}

private enum Strings {
    static let title = NSLocalizedString(
        "applicationPassword.createdNotice.title",
        value: "Application password created",
        comment:
            "Title of the in-app notice shown after the app automatically creates an application password for a site."
    )

    static let messageFormat = NSLocalizedString(
        "applicationPassword.createdNotice.message",
        value: "%1$@ uses it to connect to %2$@.",
        comment:
            "Message of the in-app notice shown after the app automatically creates an application password. %1$@ is the app name (for example, Jetpack or WordPress). %2$@ is the site address without the URL scheme (for example, devin.org)."
    )
}
