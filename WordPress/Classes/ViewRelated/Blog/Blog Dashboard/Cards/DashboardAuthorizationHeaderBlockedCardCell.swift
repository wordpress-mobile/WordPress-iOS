import SwiftUI
import UIKit
import WordPressData

final class DashboardAuthorizationHeaderBlockedCardCell: UICollectionViewCell, Reusable {

    private lazy var cardView: DashboardAuthorizationHeaderBlockedCardView = {
        let view = DashboardAuthorizationHeaderBlockedCardView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private var blog: Blog?
    private weak var presenterViewController: BlogDashboardViewController?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupViews()
    }

    private func setupViews() {
        contentView.addSubview(cardView)
        contentView.pinSubviewToAllEdges(cardView, priority: UILayoutPriority(999))

        cardView.onLearnMoreTapped = { [weak self] in
            self?.presentApplicationPasswords()
        }
    }

    private func presentApplicationPasswords() {
        guard let blog, let presenterViewController else {
            return
        }

        let view = ApplicationPasswordRequiredView.applicationPasswords(
            for: blog,
            presentingViewController: presenterViewController
        )
        let hostingController = UIHostingController(rootView: view)
        if let navigationController = presenterViewController.navigationController {
            navigationController.pushViewController(hostingController, animated: true)
        } else {
            let navigationController = UINavigationController(rootViewController: hostingController)
            hostingController.navigationItem.leftBarButtonItem = UIBarButtonItem(
                systemItem: .close,
                primaryAction: UIAction { [weak navigationController] _ in
                    navigationController?.dismiss(animated: true)
                }
            )
            presenterViewController.present(navigationController, animated: true)
        }
    }
}

extension DashboardAuthorizationHeaderBlockedCardCell: BlogDashboardCardConfigurable {
    func configure(blog: Blog, viewController: BlogDashboardViewController?, apiResponse: BlogDashboardRemoteEntity?) {
        self.blog = blog
        self.presenterViewController = viewController
    }
}
