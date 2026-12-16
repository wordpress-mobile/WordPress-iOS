import Testing
import UIKit

@testable import WordPressMediaLibrary

@MainActor
struct PresentationReadinessTests {
    @Test func ignoresPresentationOwnedByHiddenTab() {
        let selectedTab = UINavigationController(rootViewController: UIViewController())
        let hiddenRoot = StubPresentingViewController()
        hiddenRoot.stubPresented = UIViewController()
        let hiddenTab = UINavigationController(rootViewController: hiddenRoot)

        let tabBar = UITabBarController()
        tabBar.viewControllers = [selectedTab, hiddenTab]
        tabBar.selectedIndex = 0

        #expect(!PresentationReadinessViewController.hasPresentedViewController(in: tabBar))
    }

    @Test func detectsPresentationOwnedBySelectedTab() {
        let selectedRoot = StubPresentingViewController()
        selectedRoot.stubPresented = UIViewController()
        let selectedTab = UINavigationController(rootViewController: selectedRoot)
        let hiddenTab = UINavigationController(rootViewController: UIViewController())

        let tabBar = UITabBarController()
        tabBar.viewControllers = [selectedTab, hiddenTab]
        tabBar.selectedIndex = 0

        #expect(PresentationReadinessViewController.hasPresentedViewController(in: tabBar))
    }

    @Test func detectsPresentationOwnedByTabBarRoot() {
        let tabBar = StubPresentingTabBarController()
        tabBar.viewControllers = [UINavigationController(rootViewController: UIViewController())]
        tabBar.stubPresented = UIViewController()

        #expect(PresentationReadinessViewController.hasPresentedViewController(in: tabBar))
    }

    @Test func ignoresPresentationOnBuriedNavigationControllerChildAndDetectsTopChild() {
        let buried = StubPresentingViewController()
        buried.stubPresented = UIViewController()
        let top = StubPresentingViewController()

        let navigation = UINavigationController()
        navigation.setViewControllers([buried, top], animated: false)

        #expect(!PresentationReadinessViewController.hasPresentedViewController(in: navigation))

        top.stubPresented = UIViewController()
        #expect(PresentationReadinessViewController.hasPresentedViewController(in: navigation))
    }

    @Test func splitViewChecksVisibleColumnsWhenExpandedAndCompactWhenCollapsed() {
        let primary = UIViewController()
        let secondary = StubPresentingViewController()
        let compact = StubPresentingViewController()
        compact.stubPresented = UIViewController()

        let expandedSplit = StubSplitViewController(style: .tripleColumn)
        expandedSplit.stubIsCollapsed = false
        expandedSplit.setViewController(primary, for: .primary)
        expandedSplit.setViewController(secondary, for: .secondary)
        expandedSplit.setViewController(compact, for: .compact)

        #expect(!PresentationReadinessViewController.hasPresentedViewController(in: expandedSplit))

        secondary.stubPresented = UIViewController()
        #expect(PresentationReadinessViewController.hasPresentedViewController(in: expandedSplit))

        let collapsedSplit = StubSplitViewController(style: .tripleColumn)
        collapsedSplit.stubIsCollapsed = true
        collapsedSplit.setViewController(primary, for: .primary)
        collapsedSplit.setViewController(secondary, for: .secondary)
        collapsedSplit.setViewController(compact, for: .compact)

        #expect(PresentationReadinessViewController.hasPresentedViewController(in: collapsedSplit))

        compact.stubPresented = nil
        #expect(!PresentationReadinessViewController.hasPresentedViewController(in: collapsedSplit))
    }
}

@MainActor
private final class StubPresentingViewController: UIViewController {
    var stubPresented: UIViewController?

    override var presentedViewController: UIViewController? {
        stubPresented
    }
}

@MainActor
private final class StubPresentingTabBarController: UITabBarController {
    var stubPresented: UIViewController?

    override var presentedViewController: UIViewController? {
        stubPresented
    }
}

@MainActor
private final class StubSplitViewController: UISplitViewController {
    var stubIsCollapsed = false

    override var isCollapsed: Bool {
        stubIsCollapsed
    }
}
