import Testing
import UIKit

@testable import WordPress

@MainActor
struct CreateButtonCoordinatorTests {
    @Test func showCreateSheetPresentsActionSheetWhenIdle() {
        let host = SpyPresentingViewController()
        let coordinator = CreateButtonCoordinator(host, actions: makeMultipleActions(), source: "my_site")

        coordinator.showCreateSheet()

        #expect(host.presentedControllers.count == 1)
        #expect(host.presentedControllers.first is CreateButtonActionSheet)
    }

    @Test func showCreateSheetIgnoresTapWhenAlreadyPresenting() {
        let host = SpyPresentingViewController()
        host.stubPresentedViewController = UIViewController()
        let coordinator = CreateButtonCoordinator(host, actions: makeMultipleActions(), source: "my_site")

        coordinator.showCreateSheet()

        #expect(host.presentedControllers.isEmpty)
    }

    @Test func showCreateSheetIgnoresTapWhenTransitionIsInProgress() {
        let host = SpyPresentingViewController()
        host.stubTransitionCoordinator = TransitionCoordinatorStub()
        let coordinator = CreateButtonCoordinator(host, actions: makeMultipleActions(), source: "my_site")

        coordinator.showCreateSheet()

        #expect(host.presentedControllers.isEmpty)
    }

    @Test func showCreateSheetRunsSingleActionDirectly() {
        let host = SpyPresentingViewController()
        host.stubPresentedViewController = UIViewController()
        var didRunAction = false
        let action = PostAction(handler: { didRunAction = true }, source: "posts")
        let coordinator = CreateButtonCoordinator(host, actions: [action], source: "posts")

        coordinator.showCreateSheet()

        #expect(didRunAction)
        #expect(host.presentedControllers.isEmpty)
    }

    private func makeMultipleActions() -> [ActionSheetItem] {
        [
            PostAction(handler: {}, source: "my_site"),
            PageAction(handler: {}, source: "my_site")
        ]
    }
}

private final class SpyPresentingViewController: UIViewController {
    var stubPresentedViewController: UIViewController?
    var stubTransitionCoordinator: UIViewControllerTransitionCoordinator?
    var presentedControllers: [UIViewController] = []

    override var presentedViewController: UIViewController? {
        stubPresentedViewController
    }

    override var transitionCoordinator: UIViewControllerTransitionCoordinator? {
        stubTransitionCoordinator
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

private final class TransitionCoordinatorStub: NSObject, UIViewControllerTransitionCoordinator {
    var isAnimated: Bool { true }
    var presentationStyle: UIModalPresentationStyle { .popover }
    var initiallyInteractive: Bool { false }
    var isInterruptible: Bool { true }
    var isInteractive: Bool { false }
    var isCancelled: Bool { false }
    var transitionDuration: TimeInterval { 0.3 }
    var percentComplete: CGFloat { 0.5 }
    var completionVelocity: CGFloat { 1 }
    var completionCurve: UIView.AnimationCurve { .easeInOut }
    var containerView: UIView { UIView() }
    var targetTransform: CGAffineTransform { .identity }

    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? { nil }
    func view(forKey key: UITransitionContextViewKey) -> UIView? { nil }
    func animate(
        alongsideTransition animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
        completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)?
    ) -> Bool { false }
    func animateAlongsideTransition(
        in view: UIView?,
        animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
        completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)?
    ) -> Bool { false }
    func notifyWhenInteractionEnds(_ handler: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}
    func notifyWhenInteractionChanges(_ handler: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}
}
