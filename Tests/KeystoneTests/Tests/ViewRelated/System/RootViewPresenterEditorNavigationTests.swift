import Testing
import UIKit
import WordPressData

@testable import WordPress

@MainActor
struct RootViewPresenterEditorNavigationTests {
    @Test func showNewPageEditorDoesNotRecurseWhenDismissLeavesPresentedViewController() {
        let contextManager = ContextManager.forTesting()
        let blog = BlogBuilder(contextManager.mainContext).build()
        let rootVC = StubRootViewController()
        rootVC.stubPresentedViewController = UIViewController()
        rootVC.clearsPresentedViewControllerOnDismiss = false
        let presenter = StubRootViewPresenter(rootViewController: rootVC)

        presenter.showNewPageEditor(blog: blog, context: NewPostEditorContext(analytics: .none))

        #expect(rootVC.dismissAnimatedFlags == [false])
        #expect(rootVC.presentedControllers.isEmpty)
    }

    @Test func showNewPageEditorDismissesNonAnimatedAndPresentsPageEditor() {
        let contextManager = ContextManager.forTesting()
        let blog = BlogBuilder(contextManager.mainContext).build()
        let rootVC = StubRootViewController()
        rootVC.stubPresentedViewController = UIViewController()
        rootVC.clearsPresentedViewControllerOnDismiss = true
        let presenter = StubRootViewPresenter(rootViewController: rootVC)

        presenter.showNewPageEditor(
            blog: blog,
            context: NewPostEditorContext(content: "<p>Hello</p>", analytics: .none)
        )

        #expect(rootVC.dismissAnimatedFlags == [false])
        #expect(rootVC.presentedControllers.count == 1)
    }

    @Test func showNewPageEditorPresentsDirectlyWhenNothingIsPresented() {
        let contextManager = ContextManager.forTesting()
        let blog = BlogBuilder(contextManager.mainContext).build()
        let rootVC = StubRootViewController()
        let presenter = StubRootViewPresenter(rootViewController: rootVC)

        presenter.showNewPageEditor(
            blog: blog,
            context: NewPostEditorContext(content: "<p>Hello</p>", analytics: .none)
        )

        #expect(rootVC.dismissAnimatedFlags.isEmpty)
        #expect(rootVC.presentedControllers.count == 1)
    }
}

private final class StubRootViewController: UIViewController {
    var stubPresentedViewController: UIViewController?
    var clearsPresentedViewControllerOnDismiss = true
    var dismissAnimatedFlags: [Bool] = []
    var presentedControllers: [UIViewController] = []

    override var presentedViewController: UIViewController? {
        stubPresentedViewController
    }

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        dismissAnimatedFlags.append(flag)
        if clearsPresentedViewControllerOnDismiss {
            stubPresentedViewController = nil
        }
        // Cap runaway recursion in case of a regression so the test fails instead of crashing.
        guard dismissAnimatedFlags.count < 10 else { return }
        completion?()
    }

    override func present(
        _ viewControllerToPresent: UIViewController,
        animated flag: Bool,
        completion: (() -> Void)? = nil
    ) {
        presentedControllers.append(viewControllerToPresent)
        completion?()
    }
}

private final class StubRootViewPresenter: RootViewPresenter {
    let rootViewController: UIViewController

    init(rootViewController: UIViewController) {
        self.rootViewController = rootViewController
    }

    func currentlySelectedScreen() -> String { "" }
    func currentlyVisibleBlog() -> Blog? { nil }
    func showMySitesTab() {}
    func showBlogDetails(for blog: Blog, then subsection: BlogDetailsRowKind?, userInfo: [String: Any]) {}
    func showReader(path: ReaderNavigationPath?) {}
    func showNotificationsTab(completion: ((NotificationsViewController) -> Void)?) {}
    func showMeScreen(completion: ((MeViewController) -> Void)?) {}
}
