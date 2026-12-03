import UIKit

/// Keeps a tab and its columns alive when account changes replace their screens.
@objc final class AdaptiveTabRootViewController: UIViewController {
    let content: AdaptiveListDetailViewController
    private(set) var showsSplitView = false
    private var displayedController: UIViewController?

    @objc init(navigationController: UINavigationController) {
        content = AdaptiveListDetailViewController(list: navigationController)
        super.init(nibName: nil, bundle: nil)
        tabBarItem = navigationController.tabBarItem
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Posters and signed-out screens occupy the full tab, with the same list navigation controller.
    func showSplitView(_ enabled: Bool) {
        guard displayedController == nil || showsSplitView != enabled else { return }
        displayedController?.willMove(toParent: nil)
        displayedController?.view.removeFromSuperview()
        displayedController?.removeFromParent()
        showsSplitView = enabled
        let next: UIViewController
        if enabled {
            content.setViewController(content.listNavigationController, for: .primary)
            next = content
        } else {
            content.setViewController(nil, for: .primary)
            content.listNavigationController.additionalSafeAreaInsets.top = 0
            next = content.listNavigationController
        }
        addChild(next)
        view.addSubview(next.view)
        next.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            next.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            next.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            next.view.topAnchor.constraint(equalTo: view.topAnchor),
            next.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        next.didMove(toParent: self)
        displayedController = next
    }
}
