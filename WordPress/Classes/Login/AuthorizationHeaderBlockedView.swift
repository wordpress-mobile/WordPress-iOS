import SwiftUI
import WordPressShared
import WordPressUI

struct AuthorizationHeaderBlockedView: View {
    let isRetrying: Bool
    let onRetry: () -> Void

    @ScaledMetric(relativeTo: .title) private var iconSize: CGFloat = 56
    @ScaledMetric(relativeTo: .title) private var maxWidthCompact: CGFloat = 320
    @ScaledMetric(relativeTo: .title) private var maxWidthRegular: CGFloat = 420
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: iconSize).weight(.medium))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    Text(Strings.title)
                        .font(.title2.weight(.medium))
                        .multilineTextAlignment(.center)

                    VStack(spacing: 12) {
                        Text(Strings.problemDescription)
                        Text(Strings.actionGuidance)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                }

                Button(action: onRetry) {
                    ZStack {
                        Text(SharedStrings.Button.retry)
                            .opacity(isRetrying ? 0 : 1)
                        if isRetrying {
                            ProgressView()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRetrying)
            }
            .frame(maxWidth: horizontalSizeClass == .compact ? maxWidthCompact : maxWidthRegular)
            .padding()
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical, alignment: .center)
        }
    }
}

private enum Strings {
    static let title = NSLocalizedString(
        "applicationPassword.authorizationHeaderBlocked.title",
        value: "Application Passwords Blocked",
        comment:
            "Title shown when a site's server blocks the HTTP Authorization header needed for application passwords."
    )

    static let problemDescription = NSLocalizedString(
        "applicationPassword.authorizationHeaderBlocked.problemDescription",
        value:
            "Your site's server is blocking the HTTP Authorization header that WordPress needs for application passwords, which prevents some features from working.",
        comment: "Explanation of why application passwords are not working on the user's site."
    )

    static let actionGuidance = NSLocalizedString(
        "applicationPassword.authorizationHeaderBlocked.actionGuidance",
        value:
            "Ask your hosting provider to allow the Authorization header for WordPress REST API requests. Once it's fixed, return here and tap Retry.",
        comment: "Guidance telling the user what to ask their hosting provider and how to retry afterwards."
    )
}

#Preview {
    AuthorizationHeaderBlockedView(isRetrying: false, onRetry: {})
}

#Preview("Retrying") {
    AuthorizationHeaderBlockedView(isRetrying: true, onRetry: {})
}
