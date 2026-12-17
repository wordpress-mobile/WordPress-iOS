import DesignSystem
import SwiftUI
import UIKit
import WordPressUI

final class DashboardAuthorizationHeaderBlockedCardView: UIView {
    var onLearnMoreTapped: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupViews()
    }

    private func setupViews() {
        // Same card surface as `BlogDashboardCardFrameView` and `DashboardExtensiveLoggingCardView`.
        backgroundColor = .secondarySystemGroupedBackground
        layer.masksToBounds = true
        layer.cornerRadius = DesignConstants.radius(.large)

        let content = UIHostingView(
            view: CardContent { [weak self] in
                self?.onLearnMoreTapped?()
            }
        )
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        pinSubviewToAllEdges(content)
    }
}

private struct CardContent: View {
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Circle()
                    .fill(.orange)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(Strings.title)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(.primary)
                    Text(Strings.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text(Strings.learnMore)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color(UIAppColor.primary))
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

private enum Strings {
    static let title = NSLocalizedString(
        "dashboard.authorizationHeaderBlocked.title",
        value: "Application Passwords Blocked",
        comment: "Title for the card warning that the site's server blocks application passwords."
    )

    static let subtitle = NSLocalizedString(
        "dashboard.authorizationHeaderBlocked.subtitle",
        value: "Some features may be limited",
        comment: "Subtitle for the card warning that the site's server blocks application passwords."
    )

    static let learnMore = NSLocalizedString(
        "dashboard.authorizationHeaderBlocked.learnMore",
        value: "Learn More",
        comment: "Button label on the blocked application passwords card that opens details and retry."
    )
}

#Preview {
    CardContent(onTap: {})
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding()
}
