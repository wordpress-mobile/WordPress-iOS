import UIKit

final class AuthorizationHeaderBlockedCell: UITableViewCell {

    private lazy var cardView: DashboardAuthorizationHeaderBlockedCardView = {
        let view = DashboardAuthorizationHeaderBlockedCardView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        contentView.addSubview(cardView)
        contentView.pinSubviewToAllEdges(cardView)
    }

    func configure(with viewController: BlogDetailsViewController) {
        cardView.onLearnMoreTapped = { [weak viewController] in
            viewController?.showApplicationPasswords()
        }
    }
}
