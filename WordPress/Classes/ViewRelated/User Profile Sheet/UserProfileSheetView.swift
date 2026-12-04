import AsyncImageKit
import CoreData
import SwiftUI
import WordPressData
import WordPressSharedUI

/// The contents of the sheet shown for someone who liked a post or a comment.
///
/// ``UserProfileSheetViewController`` hosts this and owns the subscription view model, so
/// opening the site — a Reader stream, or a web view for a site the Reader cannot show —
/// stays with the view controller that can present it.
struct UserProfileSheetView: View {
    let user: LikeUser

    /// `nil` when there is no WordPress.com site this account can subscribe to, which
    /// leaves the Subscribe button out instead of showing a dead one.
    let subscriptionViewModel: UserProfileSubscriptionViewModel?

    let onSiteTapped: () -> Void

    /// The height the profile needs, for the popover on iPad to size itself to. Reported
    /// from the content rather than measured from the scroll view, which takes whatever
    /// height it is offered and so cannot answer how tall the profile is.
    var onContentHeightChange: (CGFloat) -> Void = { _ in }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                UserProfileUserInfoView(user: user)
                if let blog = user.preferredBlog {
                    siteSection(for: blog)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // For the grabber, and for the extra inset in the popover on iPad.
            .padding(.top, Constants.topInset)
            // Keeps the last row off the edge of the popover on iPad, which is sized to
            // exactly this content.
            .padding(.bottom, Constants.bottomInset)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                onContentHeightChange(height)
            }
        }
        // Scrolls only when the profile is taller than the sheet, which the medium detent
        // on iPhone can be at the largest text sizes or with a long bio. The popover on
        // iPad is sized to fit (see `preferredContentSize`), so it never scrolls.
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(.systemBackground))
        .environment(\.managedObjectContext, ContextManager.shared.mainContext)
    }

    @ViewBuilder
    private func siteSection(for blog: LikeUserPreferredBlog) -> some View {
        Text(Strings.siteSectionTitle)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Constants.horizontalMargin)
            .padding(.top, 15)
            .padding(.bottom, 5)

        Button(action: onSiteTapped) {
            UserProfileSiteView(blog: blog)
        }
        .buttonStyle(.plain)

        if let subscriptionViewModel {
            UserProfileSubscribeButton(viewModel: subscriptionViewModel)
                .padding(.horizontal, Constants.horizontalMargin)
                .padding(.vertical, 4)
        }
    }

    enum Constants {
        static let horizontalMargin: CGFloat = 20
        static let topInset: CGFloat = 24
        static let bottomInset: CGFloat = 16
    }

    enum Strings {
        static let siteSectionTitle = NSLocalizedString(
            "Site",
            comment: "Header for a single site, shown in Notification user profile."
        )
        .localizedUppercase
    }
}

// MARK: - User info

private struct UserProfileUserInfoView: View {
    let user: LikeUser

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                avatar
                VStack(alignment: .leading, spacing: 2) {
                    Text(user.displayName)
                        .font(Font(WPStyleGuide.serifFontForTextStyle(.title3, fontWeight: .semibold)))
                        .foregroundStyle(.primary)
                    Text(String(format: Strings.usernameFormat, user.username))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            if !user.bio.isEmpty {
                Text(user.bio)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, UserProfileSheetView.Constants.horizontalMargin)
        .padding(.vertical, 5)
    }

    private var avatar: some View {
        CachedAsyncImage(url: URL(string: user.avatarUrl)) { image in
            image.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            Image(uiImage: .gravatarPlaceholderImage).resizable()
        }
        .frame(width: Constants.avatarSize, height: Constants.avatarSize)
        .clipShape(.circle)
    }

    private enum Constants {
        static let avatarSize: CGFloat = 56
    }

    private enum Strings {
        static let usernameFormat = NSLocalizedString(
            "@%1$@",
            comment:
                "Label displaying the user's username preceded by an '@' symbol. %1$@ is a placeholder for the username."
        )
    }
}

// MARK: - Site

private struct UserProfileSiteView: View {
    let blog: LikeUserPreferredBlog

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(blog.blogName)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Text(blog.blogUrl)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
        .padding(.horizontal, UserProfileSheetView.Constants.horizontalMargin)
        .padding(.vertical, 10)
    }

    private var icon: some View {
        CachedAsyncImage(url: URL(string: blog.iconUrl)) { image in
            image.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            Image(uiImage: .siteIconPlaceholderImage).resizable()
        }
        .frame(width: Constants.iconSize, height: Constants.iconSize)
        .clipShape(.rect(cornerRadius: 4))
    }

    private enum Constants {
        static let iconSize: CGFloat = 40
    }
}

// MARK: - Subscribe button

/// Hosts the Reader's Subscribe button, so its title, wording and styling match every
/// other Subscribe button in the app.
private struct UserProfileSubscribeButton: View {
    @ObservedObject var viewModel: UserProfileSubscriptionViewModel

    /// The Reader's stored subscription for this site. The sheet stays up while the site
    /// row presents a Reader stream for the same site, and that stream has its own
    /// Subscribe button, so without this the button here would keep showing the state
    /// from when the sheet was opened.
    @FetchRequest private var siteTopics: FetchedResults<ReaderSiteTopic>

    init(viewModel: UserProfileSubscriptionViewModel) {
        self.viewModel = viewModel

        let request = NSFetchRequest<ReaderSiteTopic>(
            entityName: ReaderSiteTopic.classNameWithoutNamespaces()
        )
        request.predicate = NSPredicate(format: "siteID = %@", NSNumber(value: viewModel.siteID))
        request.sortDescriptors = []
        request.fetchLimit = 1
        _siteTopics = FetchRequest(fetchRequest: request)
    }

    var body: some View {
        ReaderFollowButton(
            isFollowing: viewModel.isSubscribed,
            isEnabled: viewModel.isEnabled,
            size: .compact
        ) {
            viewModel.toggleSubscription()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: siteTopics.first?.following) {
            viewModel.refresh()
        }
    }
}
