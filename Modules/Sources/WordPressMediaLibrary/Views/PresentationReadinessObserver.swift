import SwiftUI
import UIKit

/// Holds a weak reference to the UIKit probe controller embedded behind
/// `MediaLibraryView` so async view tasks can check whether UIKit can safely
/// present a sheet from this screen.
@MainActor
final class PresentationReadinessProbe: ObservableObject {
    weak var viewController: PresentationReadinessViewController?

    var blockingReason: PresentationBlockingReason? {
        guard let viewController else {
            return .notMounted
        }
        return viewController.blockingReason
    }

    var isReadyToPresentSheet: Bool {
        blockingReason == nil
    }
}

enum PresentationBlockingReason: Equatable {
    case notMounted
    case notAppeared
    case noWindow
    case activeTransition
    case notTopOfNavigationStack
    case presentedViewControllerInWindow

    var logDescription: String {
        switch self {
        case .notMounted: "probe_not_mounted"
        case .notAppeared: "not_appeared"
        case .noWindow: "no_window"
        case .activeTransition: "active_transition"
        case .notTopOfNavigationStack: "not_top_of_navigation_stack"
        case .presentedViewControllerInWindow: "presented_view_controller_in_window"
        }
    }
}

/// Zero-size UIKit bridge attached behind `MediaLibraryView` to report
/// appearance, active transitions, and window-wide modal presentations.
struct PresentationReadinessObserver: UIViewControllerRepresentable {
    let probe: PresentationReadinessProbe

    func makeUIViewController(context: Context) -> PresentationReadinessViewController {
        let controller = PresentationReadinessViewController()
        probe.viewController = controller
        return controller
    }

    func updateUIViewController(_ controller: PresentationReadinessViewController, context: Context) {
        probe.viewController = controller
    }
}

@MainActor
final class PresentationReadinessViewController: UIViewController {
    private var hasAppeared = false

    override func loadView() {
        let probeView = UIView()
        probeView.isUserInteractionEnabled = false
        probeView.backgroundColor = .clear
        view = probeView
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        hasAppeared = false
    }

    /// Returns `nil` when this view controller is on screen with no transition
    /// in flight and nothing presented anywhere in its window.
    var blockingReason: PresentationBlockingReason? {
        guard hasAppeared else {
            return .notAppeared
        }
        guard let window = viewIfLoaded?.window,
            let rootViewController = window.rootViewController
        else {
            return .noWindow
        }
        guard !hasActiveTransition else {
            return .activeTransition
        }
        guard isTopOfNavigationStackIfEmbedded else {
            return .notTopOfNavigationStack
        }
        guard !Self.hasPresentedViewController(in: rootViewController) else {
            return .presentedViewControllerInWindow
        }
        return nil
    }

    private var selfAndAncestors: UnfoldFirstSequence<UIViewController> {
        sequence(first: self, next: { $0.parent })
    }

    private var hasActiveTransition: Bool {
        selfAndAncestors.contains { controller in
            controller.transitionCoordinator != nil
                || controller.isBeingPresented
                || controller.isBeingDismissed
                || controller.isMovingToParent
                || controller.isMovingFromParent
        }
    }

    private var isTopOfNavigationStackIfEmbedded: Bool {
        guard let navigationController else {
            return true
        }
        guard let topViewController = navigationController.topViewController else {
            return false
        }
        return selfAndAncestors.contains { $0 === topViewController }
    }

    static func hasPresentedViewController(in controller: UIViewController) -> Bool {
        if controller.presentedViewController != nil {
            return true
        }
        return visibleChildren(of: controller).contains { hasPresentedViewController(in: $0) }
    }

    private static func visibleChildren(of controller: UIViewController) -> [UIViewController] {
        if let tabBarController = controller as? UITabBarController {
            return tabBarController.selectedViewController.map { [$0] } ?? []
        }
        if let navigationController = controller as? UINavigationController {
            return navigationController.topViewController.map { [$0] } ?? []
        }
        if let splitViewController = controller as? UISplitViewController {
            if splitViewController.isCollapsed {
                if let compact = splitViewController.viewController(for: .compact) {
                    return [compact]
                }
                return Array(splitViewController.viewControllers.prefix(1))
            }
            let columns: [UISplitViewController.Column] = [.primary, .supplementary, .secondary]
            let visible = columns.compactMap { splitViewController.viewController(for: $0) }
            return visible.isEmpty ? splitViewController.viewControllers : visible
        }
        return controller.children
    }
}
