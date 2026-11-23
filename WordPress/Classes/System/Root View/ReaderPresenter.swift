import Combine
import Foundation
import SwiftUI
import UIKit
import WordPressData
import WordPressUI

/// Manages top-level Reader navigation.
public final class ReaderPresenter: NSObject, SplitViewDisplayable {
    private let sidebarViewModel: ReaderSidebarViewModel

    // The view controllers used during split view presentation.
    let sidebar: ReaderSidebarViewController
    let supplementary: UINavigationController
    var secondary: UINavigationController

    /// The navigation controller for the main content when shown using tabs.
    private var mainNavigationController = UINavigationController()

    private var viewContext: NSManagedObjectContext {
        ContextManager.shared.mainContext
    }

    private var selectionObserver: AnyCancellable?
    private var menuRefreshObserver: AnyCancellable?
    private var pendingTopic: (screen: ReaderStaticScreen, placeholder: UIViewController)?
    private(set) var adaptiveContent: AdaptiveListDetailViewController?

    /// Disabled for programmatic setup, like the initial screen or syncing tabs when the
    /// iPad split view collapses. A push still animating then prevents it from expanding again.
    private var isNavigationAnimated = true
    private var isHandlingDeepLink = false

    public convenience override init() {
        self.init(viewModel: ReaderSidebarViewModel())
    }

    weak var splitViewController: UISplitViewController?

    init(viewModel: ReaderSidebarViewModel) {
        sidebarViewModel = viewModel
        secondary = UINavigationController()
        sidebar = ReaderSidebarViewController(viewModel: sidebarViewModel)
        sidebar.navigationItem.largeTitleDisplayMode = .automatic
        supplementary = AdaptiveColumnNavigationController(rootViewController: sidebar)
        supplementary.navigationBar.prefersLargeTitles = true

        super.init()
    }

    // TODO: (reader) update to allow seamless transitions between split view and tabs
    /// Replaces the screens in the Reader tab's `navigationController` with the Reader's first screen.
    @objc(prepareForTabBarPresentationInNavigationController:)
    public func prepareForTabBarPresentation(in navigationController: UINavigationController) {
        guard AccountHelper.isDotcomAvailable() else {
            navigationController.navigationBar.prefersLargeTitles = false
            navigationController.setViewControllers([ReaderLoggedOutViewController()], animated: false)
            return
        }

        sidebarViewModel.isCompact = true
        sidebarViewModel.restoreSelection(defaultValue: nil)
        mainNavigationController = navigationController
        mainNavigationController.navigationBar.prefersLargeTitles = true
        mainNavigationController.setViewControllers([sidebar], animated: false) // Loads sidebar lazily
        sidebar.navigationItem.backButtonDisplayMode = .minimal
        observeSelection()
    }

    @objc public func prepareForAdaptiveTabBarPresentation() -> UINavigationController {
        guard AccountHelper.isDotcomAvailable() else {
            return UINavigationController(rootViewController: ReaderLoggedOutViewController())
        }
        // Preserve the phone's menu landing screen when no feed has been saved.
        if !UIDevice.isPad() {
            sidebarViewModel.restoreSelection(defaultValue: nil)
        }
        let content = AdaptiveListDetailViewController(list: supplementary)
        adaptiveContent = content
        content.onCollapseStateChanged = { [weak self] in self?.sidebarViewModel.isCompact = $0 }
        sidebar.navigationItem.backButtonDisplayMode = .minimal
        menuRefreshObserver = sidebarViewModel.menuDidRefresh.sink { [weak self] in self?.retryPendingTopic() }
        observeSelection()
        return supplementary
    }

    // TODO: (reader) rework
    /// Returns the sidebar screen updated to act a a "Library" tab in the
    /// standalone Reader app.
    func prepareForLibraryPresentation() -> UIViewController {
        sidebarViewModel.isCompact = true
        sidebar.onViewDidLoad = { [weak self] in
            self?.observeSelection()
        }
        mainNavigationController = UINavigationController(rootViewController: sidebar) // Loads sidebar lazily
        mainNavigationController.navigationBar.prefersLargeTitles = true

        sidebar.title = SharedStrings.Reader.library
        sidebar.navigationItem.largeTitleDisplayMode = .always
        mainNavigationController.navigationBar.prefersLargeTitles = true

        return mainNavigationController
    }

    // MARK: - Navigation

    private func observeSelection() {
        // The initial screen is part of setting up the stack, so it isn't animated.
        // The publisher emits the current selection synchronously on subscription.
        isNavigationAnimated = false
        defer { isNavigationAnimated = true }

        // -warning: List occasionally sets the selection to `nil` when switching items.
        selectionObserver = sidebarViewModel.$selection
            .compactMap { $0 }
            .removeDuplicates { [weak self] in
                guard $0 == $1, let self else { return false }
                if let adaptiveContent {
                    guard !self.isHandlingDeepLink, self.pendingTopic == nil else { return false }
                    adaptiveContent.detailNavigationController.popToRootViewController(animated: isNavigationAnimated)
                    adaptiveContent.showDetailColumn()
                    return true
                }
                guard let splitViewController else { return false }
                self.popMainNavigationController(in: splitViewController)
                return true
            }
            .sink { [weak self] in self?.configure(for: $0) }
    }

    private func configure(for selection: ReaderSidebarItem) {
        show(makeViewController(for: selection))
        hideSupplementaryColumnIfNeeded()
    }

    private func makeViewController(for selection: ReaderSidebarItem) -> UIViewController {
        let source = ScreenTrackingSource(ScreenID.Reader.sidebar)

        let vc: UIViewController =
            switch selection {
            case .main(let screen):
                makeViewController(for: screen)
            case .allSubscriptions:
                makeAllSubscriptionsViewController(source: source)
            case .subscription(let objectID):
                makeViewController(withTopicID: objectID)
            case .list(let objectID):
                makeViewController(withTopicID: objectID)
            case .tag(let objectID):
                makeViewController(withTopicID: objectID)
            case .organization(let objectID):
                makeViewController(withTopicID: objectID)
            }

        vc.trackingContext.source = source

        return vc
    }

    private func popMainNavigationController(in splitViewController: UISplitViewController) {
        let secondaryVC = splitViewController.viewController(for: .secondary)
        (secondaryVC as? UINavigationController)?.popToRootViewController(animated: true)
        hideSupplementaryColumnIfNeeded()
    }

    private func hideSupplementaryColumnIfNeeded() {
        guard adaptiveContent == nil else { return }
        if sidebar.didAppear, let splitVC = sidebar.splitViewController, splitVC.splitBehavior == .overlay {
            DispatchQueue.main.async {
                splitVC.hide(.supplementary)
            }
        }
    }

    private func makeViewController<T: ReaderAbstractTopic>(
        withTopicID objectID: TaggedManagedObjectID<T>
    ) -> UIViewController {
        do {
            let topic = try viewContext.existingObject(with: objectID)
            return ReaderStreamViewController.controllerWithTopic(topic)
        } catch {
            wpAssertionFailure("tag missing", userInfo: ["error": "\(error)"])
            return makeErrorViewController()
        }
    }

    private func makeViewController(for screen: ReaderStaticScreen) -> UIViewController {
        switch screen {
        case .recent, .discover, .likes:
            if let topic = screen.topicType.flatMap(sidebarViewModel.getTopic) {
                if screen == .discover {
                    return ReaderDiscoverViewController(topic: topic)
                } else {
                    return ReaderStreamViewController.controllerWithTopic(topic)
                }
            } else {
                guard adaptiveContent != nil else { return makeErrorViewController() }
                let placeholder: UIViewController =
                    sidebarViewModel.isRefreshingMenu
                    ? UIHostingController(rootView: ProgressView()) : makeErrorViewController()
                pendingTopic = (screen, placeholder)
                return placeholder
            }
        case .saved:
            // Saved posts are kept in the WordPress.com account. The sidebar only lists Saved when
            // there's an account.
            return MainActor.assumeIsolated { ReaderSavedPostsViewController.makeIfAvailable() }
                ?? makeErrorViewController()
        case .search:
            return ReaderSearchViewController()
        case .subscrtipions:
            return makeAllSubscriptionsViewController()
        case .tags:
            return makeTagsViewController()
        case .lists:
            return makeListsViewController()
        }
    }

    private func retryPendingTopic() {
        guard let pendingTopic, let navigation = adaptiveContent?.detailNavigationController else { return }
        self.pendingTopic = nil
        guard let index = navigation.viewControllers.firstIndex(where: { $0 === pendingTopic.placeholder }) else {
            return
        }
        // Sign-in can create the tabs before menu topics arrive. Replace only the loading screen,
        // keeping any article opened by a deep link above it.
        let controller = makeViewController(for: .main(pendingTopic.screen))
        (controller as? ReaderStreamViewController)?.isNotificationsBarButtonEnabled = true
        var stack = navigation.viewControllers
        stack[index] = controller
        navigation.setViewControllers(stack, animated: false)
    }

    private func makeAllSubscriptionsViewController(source: ScreenTrackingSource? = nil) -> UIViewController {
        let view = ReaderSubscriptionsView { [weak self] selection in
            let streamVC = ReaderStreamViewController.controllerWithTopic(selection)
            streamVC.trackingContext.source = ScreenTrackingSource(
                ScreenID.Reader.subscriptions,
                component: ElementID.Reader.subscriptionCell
            )
            self?.push(streamVC)
        }
        let hostVC = UIHostingController(
            rootView:
                view
                .environment(\.managedObjectContext, viewContext)
                .environment(\.trackingContext, ScreenTrackingContext(source: source))
        )
        hostVC.title = SharedStrings.Reader.subscriptions
        if sidebarViewModel.isCompact {
            hostVC.navigationItem.largeTitleDisplayMode = .never
        }
        return hostVC
    }

    private func makeTagsViewController() -> UIViewController {
        let tagsVC = ReaderTagsTableViewController(style: .plain)
        tagsVC.title = SharedStrings.Reader.tags
        if sidebarViewModel.isCompact {
            tagsVC.navigationItem.largeTitleDisplayMode = .never
        }
        return tagsVC
    }

    private func makeListsViewController() -> UIViewController {
        let view = ReaderListsView() { [weak self] selection in
            let streamVC = ReaderStreamViewController.controllerWithTopic(selection)
            self?.push(streamVC)
        }
        .environment(\.managedObjectContext, viewContext)
        let hostVC = UIHostingController(rootView: view)
        hostVC.title = SharedStrings.Reader.lists
        if sidebarViewModel.isCompact {
            hostVC.navigationItem.largeTitleDisplayMode = .never
        }
        return hostVC
    }

    private func makeErrorViewController() -> UIViewController {
        UIHostingController(
            rootView: EmptyStateView(SharedStrings.Error.generic, systemImage: "exclamationmark.circle")
        )
    }

    /// Shows the given view controller by either displaying it in the `.secondary`
    /// column (split view) or pushing to the navigation stack.
    private func show(_ viewController: UIViewController) {
        if let adaptiveContent {
            guard !contentIsAlreadyDisplayed(viewController, in: adaptiveContent.detailNavigationController) else {
                return
            }
            (viewController as? ReaderStreamViewController)?.isNotificationsBarButtonEnabled = true
            if isHandlingDeepLink {
                // External navigation keeps the current feed in Back history.
                adaptiveContent.pushDetail(viewController, animated: isNavigationAnimated)
            } else {
                adaptiveContent.showDetail(viewController)
            }
        } else if let splitViewController {
            guard !self.contentIsAlreadyDisplayed(viewController, in: splitViewController, for: .secondary) else {
                Loggers.app.info("View controller for \(viewController.contentIdentifier) already presented – skipping show")
                return
            }
            (viewController as? ReaderStreamViewController)?.isNotificationsBarButtonEnabled = true

            let navigationVC = UINavigationController(rootViewController: viewController)
            splitViewController.setViewController(navigationVC, for: .secondary)
        } else {
            // Don't push a view controller on top of another with the same content
            guard !self.contentIsAlreadyDisplayed(viewController, in: mainNavigationController) else {
                Loggers.app.info("View controller for \(viewController.contentIdentifier) already presented – skipping show")
                return
            }

            mainNavigationController.safePushViewController(viewController, animated: isNavigationAnimated)
        }
    }

    /// Pushes the view controller to either the existing navigation stack in
    /// the `.secondary` column (split view) or to the main navigation stack.
    private func push(_ viewController: UIViewController) {
        if let adaptiveContent {
            guard !contentIsAlreadyDisplayed(viewController, in: adaptiveContent.detailNavigationController) else {
                return
            }
            adaptiveContent.pushDetail(viewController, animated: isNavigationAnimated)
        } else if let splitViewController {
            // Don't push a view controller on top of another with the same content
            guard !contentIsAlreadyDisplayed(viewController, in: splitViewController, for: .secondary) else {
                Loggers.app.info("View controller for \(viewController.contentIdentifier) already presented – skipping push")
                return
            }
            let navigationVC = splitViewController.viewController(for: .secondary) as? UINavigationController
            wpAssert(navigationVC != nil)
            navigationVC?.safePushViewController(viewController, animated: isNavigationAnimated)
        } else {
            // Don't push a view controller on top of another with the same content
            guard !self.contentIsAlreadyDisplayed(viewController, in: mainNavigationController) else {
                Loggers.app.info("View controller for \(viewController.contentIdentifier) already presented – skipping push")
                return
            }

            mainNavigationController.safePushViewController(viewController, animated: isNavigationAnimated)
        }
    }

    private func contentIsAlreadyDisplayed(_ viewController: UIViewController, in nav: UINavigationController) -> Bool {
        guard
            let current = nav.topViewController as? ContentIdentifiable,
            let new = viewController as? ContentIdentifiable
        else {
            return false
        }

        return current.contentIdentifier == new.contentIdentifier
    }

    private func contentIsAlreadyDisplayed(
        _ viewController: UIViewController,
        in split: UISplitViewController,
        for column: UISplitViewController.Column
    ) -> Bool {
        guard let top = split.viewController(for: column) else {
            return false
        }

        if let nav = top as? UINavigationController {
            return self.contentIsAlreadyDisplayed(viewController, in: nav)
        }

        guard let current = top as? ContentIdentifiable, let new = viewController as? ContentIdentifiable else {
            return false
        }

        return current.contentIdentifier == new.contentIdentifier
    }

    // MARK: - Deep Links (ReaderNavigationPath)

    func navigate(to path: ReaderNavigationPath, animated: Bool = true) {
        isNavigationAnimated = animated
        isHandlingDeepLink = true
        defer {
            isNavigationAnimated = true
            isHandlingDeepLink = false
        }

        let viewModel = sidebarViewModel

        switch path {
        case .recent:
            viewModel.selection = .main(.recent)
        case .discover:
            viewModel.selection = .main(.discover)
        case .likes:
            viewModel.selection = .main(.likes)
        case .search:
            viewModel.selection = .main(.search)
        case .subscriptions:
            viewModel.selection = .allSubscriptions
        case let .post(postID, siteID, isFeed):
            push(
                ReaderDetailViewController.controllerWithPostID(
                    NSNumber(value: postID),
                    siteID: NSNumber(value: siteID),
                    isFeed: isFeed
                )
            )
        case let .postURL(url):
            push(ReaderDetailViewController.controllerWithPostURL(url))
        case let .topic(topic):
            viewModel.selection = nil
            show(ReaderStreamViewController.controllerWithTopic(topic))
        case let .tag(slug):
            viewModel.selection = nil
            show(ReaderStreamViewController.controllerWithTagSlug(slug))
        case let .site(siteID, isFeed):
            viewModel.selection = nil
            show(ReaderStreamViewController.controllerWithSiteID(NSNumber(value: siteID), isFeed: isFeed))
        }
    }

    // MARK: - SplitViewDisplayable

    func displayed(in splitVC: UISplitViewController) {
        if secondary.viewControllers.isEmpty {
            observeSelection()
        }
    }
}

private extension UINavigationController {
    // TODO: fix when stack trace becomes available
    // A workaround for https://a8c.sentry.io/issues/3140539221.
    func safePushViewController(_ viewController: UIViewController, animated: Bool) {
        guard !children.contains(viewController) else {
            return wpAssertionFailure(
                "pushing the same view controller more than once",
                userInfo: ["viewController": "\(viewController)"]
            )
        }
        pushViewController(viewController, animated: animated)
    }
}

fileprivate extension UIViewController {
    /// Helper for logging – if a user hits a bug where we're not showing the content they expect, this should help debug it.
    /// Using a non-nil value makes the log lines easier to write.
    var contentIdentifier: String {
        (self as? ContentIdentifiable)?.contentIdentifier ?? "(unknown)"
    }
}
