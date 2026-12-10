import SwiftUI
import UIKit
import WordPressComments
import WordPressCore
import WordPressData
import WordPressSharedUI
import WordPressUI

/// With Comments v2 enabled, blogs with a WordPress.com account open v2 directly
/// if their credentials resolve. Other blogs open v2 through the application
/// password view. An unresolved account or a disabled flag opens legacy Comments.
@MainActor
enum CommentsRouting {
    enum Route {
        case legacy
        case v2
        case applicationPasswordRequired
    }

    nonisolated static func route(isEnabled: Bool, hasAccount: Bool, credentialsResolve: Bool) -> Route {
        guard isEnabled else { return .legacy }
        guard hasAccount else { return .applicationPasswordRequired }
        return credentialsResolve ? .v2 : .legacy
    }

    enum LinkDestination {
        case webView
        case system
    }

    nonisolated static func destination(for url: URL) -> LinkDestination {
        switch url.scheme?.lowercased() {
        case "http", "https": .webView
        default: .system
        }
    }

    static func openURL(_ url: URL) {
        switch destination(for: url) {
        case .webView:
            openWebView(url)
        case .system:
            UIApplication.shared.open(url)
        }
    }

    static func openWebView(_ url: URL) {
        guard let presenter = UIApplication.shared.mainWindow?.topmostPresentedViewController else { return }
        let controller = WebViewControllerFactory.controllerAuthenticatedWithDefaultAccount(
            url: url,
            source: "comment_detail"
        )
        presenter.present(UINavigationController(rootViewController: controller), animated: true)
    }

    static func makeViewController(for blog: Blog, presenter: UIViewController) -> UIViewController? {
        makeView(for: blog, presenter: presenter)
            .map {
                CommentsHostingController.make(rootView: $0, openURL: openURL)
            }
    }

    static func makeView(for blog: Blog, presenter: UIViewController) -> AnyView? {
        let isEnabled = FeatureFlag.commentsV2.enabled
        let hasAccount = blog.account != nil
        let dependencies = isEnabled && hasAccount ? makeDependencies(for: blog) : nil
        switch route(isEnabled: isEnabled, hasAccount: hasAccount, credentialsResolve: dependencies != nil) {
        case .legacy:
            return nil
        case .v2:
            return dependencies.map { AnyView(comments(for: blog, client: $0.client, draftStore: $0.draftStore)) }
        case .applicationPasswordRequired:
            let view = ApplicationPasswordRequiredView(
                blog: blog,
                localizedFeatureName: NSLocalizedString(
                    "applicationPasswordRequired.feature.comments",
                    value: "Comments",
                    comment: "Feature name in the application password prompt for moderating comments."
                ),
                source: "comments",
                presentingViewController: presenter
            ) { client in
                if let draftStore = makeDraftStore(for: blog, siteURL: client.siteURL) {
                    comments(for: blog, client: client, draftStore: draftStore)
                }
            }
            return AnyView(view)
        }
    }

    static func makeDependencies(
        for blog: Blog
    ) -> (client: WordPressClient, draftStore: UserDefaultsCommentDraftStore)? {
        guard let dependencies = makeSiteDependencies(for: blog) else { return nil }
        return (WordPressClientFactory.shared.instance(for: dependencies.site), dependencies.draftStore)
    }

    static func makeSiteDependencies(
        for blog: Blog
    ) -> (site: WordPressSite, draftStore: UserDefaultsCommentDraftStore)? {
        guard let site = try? WordPressSite(blog: blog),
            let draftStore = makeDraftStore(for: blog, siteURL: site.siteURL)
        else { return nil }
        return (site, draftStore)
    }

    private static func makeDraftStore(for blog: Blog, siteURL: URL) -> UserDefaultsCommentDraftStore? {
        if let account = blog.account {
            return UserDefaultsCommentDraftStore(
                siteURL: siteURL,
                wpComUser: account.userID?.stringValue ?? account.username
            )
        }
        guard let username = blog.username else { return nil }
        return UserDefaultsCommentDraftStore(siteURL: siteURL, username: username)
    }

    static func likeService(for blog: Blog) -> WordPressComCommentLikeService? {
        guard let siteID = blog.dotComID?.int64Value, siteID > 0, AccountHelper.isDotcomAvailable() else {
            return nil
        }
        return WordPressComCommentLikeService(siteID: UInt64(siteID), client: WordPressDotComClient().api)
    }

    private static func comments(
        for blog: Blog,
        client: WordPressClient,
        draftStore: UserDefaultsCommentDraftStore
    ) -> CommentsView {
        CommentsView(
            client: client,
            likeService: likeService(for: blog),
            makeContentRenderer: { CommentsWebContentRendererAdapter() },
            tracker: CommentsTrackerAdapter(blogProperties: blog.analyticsProperties),
            noticePresenter: NoticePresenterAdapter(),
            draftStore: draftStore,
            openURL: openURL
        )
    }
}
