import Foundation
import Testing
@testable import WordPress
@testable import WordPressData

@MainActor
@Suite("UserProfileSubscriptionViewModel Tests")
struct UserProfileSubscriptionViewModelTests {
    private let contextManager = ContextManager.forTesting()

    // MARK: - When the button shows at all

    @Test("No button for a liker with no preferred blog")
    func noButtonWithoutPreferredBlog() {
        let user = makeUser(blog: nil)

        #expect(UserProfileSubscriptionViewModel(user: user, service: FakeService()) == nil)
    }

    @Test("No button for a liker whose blog has no WordPress.com ID")
    func noButtonWithoutBlogID() {
        // A self-hosted or non-WordPress.com author is known only by URL.
        let user = makeUser(blog: (id: 0, url: "https://example.com", name: "Example"))

        #expect(UserProfileSubscriptionViewModel(user: user, service: FakeService()) == nil)
    }

    @Test("No button for a liker whose blog has no URL")
    func noButtonWithoutBlogURL() {
        let user = makeUser(blog: (id: 99, url: "", name: "Example"))

        #expect(UserProfileSubscriptionViewModel(user: user, service: FakeService()) == nil)
    }

    @Test("No button without a WordPress.com account to subscribe with")
    func noButtonWhenSignedOut() {
        let service = FakeService()
        service.currentUserID = nil

        #expect(UserProfileSubscriptionViewModel(user: makeUser(), service: service) == nil)
    }

    @Test("No button on the account's own profile")
    func noButtonOnOwnProfile() {
        let service = FakeService()
        service.currentUserID = 10

        #expect(UserProfileSubscriptionViewModel(user: makeUser(userID: 10), service: service) == nil)
    }

    @Test("A liker the API gave no ID for still gets a button")
    func buttonForLikerWithoutAnID() {
        // Both a missing liker ID and a missing account ID read as 0. Matching them would
        // hide the button on somebody else's profile.
        let service = FakeService()
        service.currentUserID = 0

        #expect(UserProfileSubscriptionViewModel(user: makeUser(userID: 0), service: service) != nil)
    }

    // MARK: - Initial state

    @Test("The button opens on the stored subscription state", arguments: [true, false])
    func initialState(isSubscribed: Bool) throws {
        let service = FakeService()
        if isSubscribed {
            service.subscribedSiteIDs = [99]
        }

        let viewModel = try #require(UserProfileSubscriptionViewModel(user: makeUser(), service: service))

        #expect(viewModel.isSubscribed == isSubscribed)
        #expect(viewModel.isEnabled)
    }

    // MARK: - Subscribing

    @Test("Subscribing flips the button before the request finishes")
    func subscribeIsOptimistic() async throws {
        let service = FakeService()
        let viewModel = try #require(UserProfileSubscriptionViewModel(user: makeUser(), service: service))

        viewModel.toggleSubscription()

        // The flip and the disable both land synchronously, before the request is sent.
        #expect(viewModel.isSubscribed)
        #expect(!viewModel.isEnabled)

        await viewModel.toggleTask?.value

        #expect(viewModel.isSubscribed)
        #expect(viewModel.isEnabled)
        #expect(service.subscribeCount == 1)
        #expect(service.unsubscribeCount == 0)
    }

    @Test("A failed subscribe reverts the button")
    func failedSubscribeReverts() async throws {
        let service = FakeService()
        service.error = TestError.requestFailed
        let viewModel = try #require(UserProfileSubscriptionViewModel(user: makeUser(), service: service))

        viewModel.toggleSubscription()
        await viewModel.toggleTask?.value

        #expect(!viewModel.isSubscribed)
        #expect(viewModel.isEnabled)
    }

    // MARK: - Unsubscribing

    @Test("Unsubscribing flips the button and sends the request")
    func unsubscribe() async throws {
        let service = FakeService()
        service.subscribedSiteIDs = [99]
        let viewModel = try #require(UserProfileSubscriptionViewModel(user: makeUser(), service: service))

        viewModel.toggleSubscription()

        #expect(!viewModel.isSubscribed)

        await viewModel.toggleTask?.value

        #expect(!viewModel.isSubscribed)
        #expect(service.unsubscribeCount == 1)
        #expect(service.subscribeCount == 0)
    }

    @Test("A failed unsubscribe reverts the button")
    func failedUnsubscribeReverts() async throws {
        let service = FakeService()
        service.subscribedSiteIDs = [99]
        service.error = TestError.requestFailed
        let viewModel = try #require(UserProfileSubscriptionViewModel(user: makeUser(), service: service))

        viewModel.toggleSubscription()
        await viewModel.toggleTask?.value

        #expect(viewModel.isSubscribed)
        #expect(viewModel.isEnabled)
    }

    // MARK: - In-flight taps

    @Test("A tap while a toggle is in flight is ignored")
    func secondTapIsIgnored() async throws {
        let service = FakeService()
        let viewModel = try #require(UserProfileSubscriptionViewModel(user: makeUser(), service: service))

        viewModel.toggleSubscription()
        // Would unsubscribe the site that is still being subscribed to.
        viewModel.toggleSubscription()

        await viewModel.toggleTask?.value

        #expect(viewModel.isSubscribed)
        #expect(service.subscribeCount == 1)
        #expect(service.unsubscribeCount == 0)
    }

    // MARK: - Refreshing

    @Test("Refreshing picks up a subscription made elsewhere")
    func refreshPicksUpAChangeElsewhere() throws {
        // The site row opens a Reader stream with its own Subscribe button for this site.
        let service = FakeService()
        let viewModel = try #require(UserProfileSubscriptionViewModel(user: makeUser(), service: service))
        #expect(!viewModel.isSubscribed)

        service.subscribedSiteIDs = [99]
        viewModel.refresh()

        #expect(viewModel.isSubscribed)
    }

    @Test("Refreshing leaves an in-flight toggle's optimistic state alone")
    func refreshDoesNotClobberAToggleInFlight() async throws {
        let service = FakeService()
        let viewModel = try #require(UserProfileSubscriptionViewModel(user: makeUser(), service: service))

        viewModel.toggleSubscription()
        // The store still reads "not subscribed" until the request settles.
        viewModel.refresh()

        #expect(viewModel.isSubscribed)

        await viewModel.toggleTask?.value

        #expect(viewModel.isSubscribed)
    }

    // MARK: - Site URL

    @Test("The site URL reaches the service, for the Reader's cached posts")
    func siteURLReachesTheService() async throws {
        let service = FakeService()
        let viewModel = try #require(UserProfileSubscriptionViewModel(user: makeUser(), service: service))

        viewModel.toggleSubscription()
        await viewModel.toggleTask?.value

        #expect(service.lastSiteURL == "https://example.com")
    }

    // MARK: - Helpers

    /// A liker with a subscribable WordPress.com blog unless `blog` says otherwise.
    private func makeUser(
        userID: Int64 = 10,
        blog: (id: Int64, url: String, name: String)? = (id: 99, url: "https://example.com", name: "Example")
    ) -> LikeUser {
        let user = LikeUser(context: contextManager.mainContext)
        user.userID = userID
        user.username = "liker"
        user.displayName = "Liker"
        user.avatarUrl = ""
        user.bio = ""
        user.dateLiked = Date(timeIntervalSince1970: 0)
        user.dateLikedString = ""
        user.dateFetched = Date(timeIntervalSince1970: 0)

        if let blog {
            let preferredBlog = LikeUserPreferredBlog(context: contextManager.mainContext)
            preferredBlog.blogID = blog.id
            preferredBlog.blogUrl = blog.url
            preferredBlog.blogName = blog.name
            preferredBlog.iconUrl = ""
            preferredBlog.user = user
            user.preferredBlog = preferredBlog
        }

        return user
    }
}

private enum TestError: Error {
    case requestFailed
}

/// Records the calls the view model makes and replays a queued outcome.
@MainActor
private final class FakeService: UserProfileSubscriptionServiceProtocol {
    var currentUserID: Int64? = 1
    var subscribedSiteIDs: Set<Int64> = []
    /// Thrown by both `subscribe` and `unsubscribe` when set.
    var error: Error?

    private(set) var subscribeCount = 0
    private(set) var unsubscribeCount = 0
    /// The site URL of the last call, which the Reader needs to key cached posts on.
    private(set) var lastSiteURL: String?

    func isSubscribed(toSiteID siteID: Int64) -> Bool {
        subscribedSiteIDs.contains(siteID)
    }

    func subscribe(toSiteID siteID: Int64, siteURL: String) async throws {
        subscribeCount += 1
        lastSiteURL = siteURL
        // Suspend at least once so the test can observe the in-flight state.
        await Task.yield()
        if let error {
            throw error
        }
        subscribedSiteIDs.insert(siteID)
    }

    func unsubscribe(fromSiteID siteID: Int64, siteURL: String) async throws {
        unsubscribeCount += 1
        lastSiteURL = siteURL
        await Task.yield()
        if let error {
            throw error
        }
        subscribedSiteIDs.remove(siteID)
    }
}
