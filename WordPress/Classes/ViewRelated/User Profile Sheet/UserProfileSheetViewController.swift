import SwiftUI
import UIKit
import WordPressData
import WordPressUI

/// Hosts ``UserProfileSheetView``, and opens the site behind its site row.
///
/// The sheet is SwiftUI; this stays a view controller because opening the site presents
/// another one, and because the popover on iPad is sized from `preferredContentSize`.
class UserProfileSheetViewController: UIHostingController<UserProfileSheetView> {

    // MARK: - Properties

    private let user: LikeUser

    /// Backs the Subscribe button shown under the user's site. `nil` when there is no
    /// WordPress.com site this account can subscribe to, which leaves the button out.
    private let subscriptionViewModel: UserProfileSubscriptionViewModel?

    // Used for the `source` property in Stats when a Blog is previewed by URL (that is, in a WebView).
    var blogUrlPreviewedSource: String?

    private lazy var mainContext = {
        ContextManager.shared.mainContext
    }()

    private lazy var contentCoordinator: ContentCoordinator = {
        DefaultContentCoordinator(controller: self, context: mainContext)
    }()

    // MARK: - Init

    init(user: LikeUser) {
        self.user = user
        let subscriptionViewModel = UserProfileSubscriptionViewModel(user: user)
        self.subscriptionViewModel = subscriptionViewModel

        // The site row presents from this controller, so its action can only be given once
        // `self` exists, which is why the root view is set twice.
        let placeholder = UserProfileSheetView(
            user: user,
            subscriptionViewModel: subscriptionViewModel,
            onSiteTapped: {}
        )
        super.init(rootView: placeholder)

        rootView = UserProfileSheetView(
            user: user,
            subscriptionViewModel: subscriptionViewModel
        ) { [weak self] in
            self?.showSite()
        }
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - View

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        // Sizes the popover on iPad to the profile. Only set on a change, because setting
        // it lays out again.
        let size = sizeThatFits(
            in: CGSize(
                width: view.bounds.width,
                height: UIView.layoutFittingCompressedSize.height
            )
        )
        if preferredContentSize != size {
            preferredContentSize = size
        }
    }
}

// MARK: - Private Extension

private extension UserProfileSheetViewController {

    func showSite() {
        WPAnalytics.track(.userProfileSheetSiteShown)

        guard let blog = user.preferredBlog else {
            return
        }

        guard blog.blogID > 0 else {
            showSiteWebView(withUrl: blog.blogUrl)
            return
        }

        showSiteTopicWithID(NSNumber(value: blog.blogID))
    }

    func showSiteTopicWithID(_ siteID: NSNumber) {
        let controller = ReaderStreamViewController.controllerWithSiteID(siteID, isFeed: false)
        controller.statSource = ReaderStreamViewController.StatSource.notif_like_list_user_profile
        let navController = UINavigationController(rootViewController: controller)
        present(navController, animated: true)
    }

    func showSiteWebView(withUrl url: String?) {
        guard let urlString = url,
            !urlString.isEmpty,
            let siteURL = URL(string: urlString)
        else {
            Loggers.app.error("User Profile: Error creating URL from site string.")
            return
        }

        WPAnalytics.track(.blogUrlPreviewed, properties: ["source": blogUrlPreviewedSource as Any])
        contentCoordinator.displayWebViewWithURL(siteURL, source: blogUrlPreviewedSource ?? "user_profile_sheet")
    }
}
