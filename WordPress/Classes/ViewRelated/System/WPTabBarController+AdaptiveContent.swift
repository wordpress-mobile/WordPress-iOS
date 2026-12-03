import UIKit

extension WPTabBarController {
    @objc func observeAdaptiveTabBarTraits() {
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) {
            (controller: WPTabBarController, _: UITraitCollection) in
            controller.updateAdaptiveTabBarVisibility(animated: false)
        }
    }

    @objc func resetReaderContent() {
        let root = readerRootViewController
        root.content.onCollapseStateChanged = nil
        root.content.resetDetail()
        root.showSplitView(!shouldUseStaticReader && AccountHelper.isDotcomAvailable())
    }

    @objc func configureAdaptiveReader() {
        guard AccountHelper.isDotcomAvailable() else {
            readerNavigationController.navigationBar.prefersLargeTitles = false
            readerNavigationController.setViewControllers([ReaderLoggedOutViewController()], animated: false)
            return
        }
        readerPresenter?.prepareForAdaptiveTabBarPresentation(in: readerRootViewController.content)
    }

    @objc func resetNotificationsContent() {
        let content = notificationsRootViewController.content
        content.onCollapseStateChanged = nil
        content.onReturnToList = nil
        content.resetDetail()
    }

    @objc func configureAdaptiveNotifications() {
        let root = notificationsRootViewController
        root.showSplitView(notificationsViewController != nil)
        guard let notificationsViewController else { return }
        let content = root.content
        notificationsViewController.showAdaptiveDetail = { [weak content] in content?.showDetail($0) }
        content.onCollapseStateChanged = { [weak notificationsViewController] _ in
            // Auto-selection can show a column, which UIKit forbids inside split-view delegate callbacks.
            DispatchQueue.main.async {
                notificationsViewController?.updateSelectionForLayout()
            }
        }
        content.onReturnToList = { [weak content, weak notificationsViewController] in
            notificationsViewController?.didReturnToAdaptiveList()
            content?.resetDetail()
        }
        notificationsViewController.isAdaptiveDetailVisible = { [weak content] in
            content?.isShowingAlongsideDetail ?? false
        }
    }

    @objc func resetNotificationsNavigation() {
        notificationsRootViewController.content.resetDetail()
        notificationsNavigationController.popToRootViewController(animated: false)
    }

    @objc func updateAdaptiveContentSafeArea() {
        selectedAdaptiveContent?.updateTabBarSafeArea()
    }

    private var selectedAdaptiveContent: AdaptiveListDetailViewController? {
        selectedAppTab == .mySites
            ? mySitesCoordinator.adaptiveContent
            : (selectedViewController as? AdaptiveTabRootViewController)
                .flatMap { $0.showsSplitView ? $0.content : nil }
    }

    @objc(updateAdaptiveTabBarVisibilityAnimated:) func updateAdaptiveTabBarVisibility(animated: Bool) {
        // Resizing does not push the retained detail again, so UIKit does not reapply its preference.
        let requestsHiddenBar =
            selectedAdaptiveContent?.requestsHiddenBottomBar
            ?? (selectedViewController as? AdaptiveTabRootViewController)?.content.listNavigationController
            .requestsHiddenBottomBar
            ?? (selectedViewController as? UINavigationController)?.requestsHiddenBottomBar
            ?? false
        let isHidden = !isAppSidebarAvailable && requestsHiddenBar
        guard isTabBarHidden != isHidden else { return }
        setTabBarHidden(isHidden, animated: animated)
    }
}

extension UITabBarController {
    @objc var isAppSidebarAvailable: Bool {
        if #available(iOS 27, *) {
            return sidebar.isAvailable
        }
        // Earlier iPhone systems keep bottom tabs even in regular-width landscape.
        return UIDevice.isPad() && traitCollection.horizontalSizeClass != .compact
    }
}
