import Foundation
import OHHTTPStubs
import OHHTTPStubsSwift
import Testing
import WordPressData
@testable import WordPress

@MainActor
@Suite("UserProfileSubscriptionService Tests", .serialized)
struct UserProfileSubscriptionServiceTests {
    private let siteID: Int64 = 42
    private let siteURL = "https://example.com/"

    // MARK: - Reading state

    @Test("The current user ID comes from the default WordPress.com account")
    func currentUserIDFromDefaultAccount() throws {
        let contextManager = ContextManager.forTesting()
        let service = makeService(contextManager: contextManager)
        let account = try #require(
            try WPAccount.lookupDefaultWordPressComAccount(in: contextManager.mainContext)
        )
        account.userID = NSNumber(value: 7)
        contextManager.saveContextAndWait(contextManager.mainContext)

        #expect(service.currentUserID == 7)
    }

    @Test("No current user ID without an account")
    func noCurrentUserIDWhenSignedOut() {
        let contextManager = ContextManager.forTesting()

        #expect(UserProfileSubscriptionService(coreDataStack: contextManager).currentUserID == nil)
    }

    @Test("The subscription state comes from the stored Reader subscriptions", arguments: [true, false])
    func isSubscribedReadsStoredSubscription(isFollowing: Bool) {
        let contextManager = ContextManager.forTesting()
        let topic = ReaderSiteTopic(context: contextManager.mainContext)
        topic.siteID = NSNumber(value: siteID)
        topic.following = isFollowing
        topic.path = "https://example.com/"
        contextManager.saveContextAndWait(contextManager.mainContext)

        let service = UserProfileSubscriptionService(coreDataStack: contextManager)

        #expect(service.isSubscribed(toSiteID: siteID) == isFollowing)
    }

    @Test("An unknown site reads as not subscribed")
    func isSubscribedForUnknownSite() {
        let service = UserProfileSubscriptionService(coreDataStack: ContextManager.forTesting())

        #expect(!service.isSubscribed(toSiteID: siteID))
    }

    // MARK: - Subscribing

    @Test("Subscribing to a site the account already subscribes to is not a failure")
    func subscribeToAlreadySubscribedSite() async throws {
        // The stored subscriptions can be behind the account, so the button can offer
        // "Subscribe" for a site that is already subscribed. Reporting the resulting
        // "already following" error would revert the button to the wrong state.
        let stub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/mine")) { _ in
            HTTPStubsResponse(jsonObject: ["is_following": true], statusCode: 200, headers: nil)
        }
        defer { HTTPStubs.removeStub(stub) }

        let service = makeService()

        await #expect(throws: Never.self) {
            try await service.subscribe(toSiteID: siteID, siteURL: siteURL)
        }
    }

    @Test("A rejected subscribe is reported")
    func subscribeFailureIsReported() async throws {
        let mineStub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/mine")) { _ in
            HTTPStubsResponse(jsonObject: ["is_following": false], statusCode: 200, headers: nil)
        }
        defer { HTTPStubs.removeStub(mineStub) }
        let newStub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/new")) { _ in
            HTTPStubsResponse(jsonObject: [String: Any](), statusCode: 403, headers: nil)
        }
        defer { HTTPStubs.removeStub(newStub) }

        let service = makeService()

        await #expect(throws: (any Error).self) {
            try await service.subscribe(toSiteID: siteID, siteURL: siteURL)
        }
    }

    @Test("A subscribe that landed but could not be cached is not a failure")
    func subscribeThatLandedButCouldNotBeCached() async throws {
        // `ReaderSiteService` fetches the site's topic after a successful follow and
        // reports that fetch's failure as a failed follow, which would revert the button
        // for a site the account does now subscribe to.
        var mineChecks = 0
        let mineStub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/mine")) { _ in
            mineChecks += 1
            // Not subscribed when the follow starts, subscribed once it has landed.
            return HTTPStubsResponse(
                jsonObject: ["is_following": mineChecks > 1],
                statusCode: 200,
                headers: nil
            )
        }
        defer { HTTPStubs.removeStub(mineStub) }
        let newStub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/new")) { _ in
            HTTPStubsResponse(jsonObject: [String: Any](), statusCode: 200, headers: nil)
        }
        defer { HTTPStubs.removeStub(newStub) }
        let siteInfoStub = stub(condition: pathStartsWith("/rest/v1.2/read/sites/")) { _ in
            HTTPStubsResponse(jsonObject: [String: Any](), statusCode: 500, headers: nil)
        }
        defer { HTTPStubs.removeStub(siteInfoStub) }

        let service = makeService()

        await #expect(throws: Never.self) {
            try await service.subscribe(toSiteID: siteID, siteURL: siteURL)
        }
        #expect(mineChecks == 2)
    }

    // MARK: - Unsubscribing

    @Test("Unsubscribing from a site the account does not subscribe to is not a failure")
    func unsubscribeFromSiteNotSubscribedTo() async throws {
        // The counterpart of "already following" on the way out: the stored subscriptions
        // can be ahead of the account, and reporting this would strand the button on
        // "Subscribed" for a site the account does not subscribe to.
        let stub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/mine/delete")) { _ in
            HTTPStubsResponse(
                jsonObject: ["error": "are_not_subscribed", "message": "You are not subscribed"],
                statusCode: 400,
                headers: nil
            )
        }
        defer { HTTPStubs.removeStub(stub) }

        let service = makeService()

        await #expect(throws: Never.self) {
            try await service.unsubscribe(fromSiteID: siteID, siteURL: siteURL)
        }
    }

    @Test("Unsubscribing falls back to the URL when the site ID is refused")
    func unsubscribeFallsBackToURL() async throws {
        // Unfollowing a deleted site by ID answers 403, so the Reader unfollows by URL.
        let byIDStub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/mine/delete")) { _ in
            HTTPStubsResponse(
                jsonObject: ["error": "authorization_required", "message": "Forbidden"],
                statusCode: 403,
                headers: nil
            )
        }
        defer { HTTPStubs.removeStub(byIDStub) }
        var unfollowedByURL = false
        let byURLStub = stub(condition: isPath("/rest/v1.1/read/following/mine/delete")) { _ in
            unfollowedByURL = true
            return HTTPStubsResponse(jsonObject: ["subscribed": false], statusCode: 200, headers: nil)
        }
        defer { HTTPStubs.removeStub(byURLStub) }

        let service = makeService()

        await #expect(throws: Never.self) {
            try await service.unsubscribe(fromSiteID: siteID, siteURL: siteURL)
        }
        #expect(unfollowedByURL)
    }

    @Test("Unsubscribing succeeds")
    func unsubscribeSucceeds() async throws {
        let stub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/mine/delete")) { _ in
            HTTPStubsResponse(jsonObject: [String: Any](), statusCode: 200, headers: nil)
        }
        defer { HTTPStubs.removeStub(stub) }

        let service = makeService()

        await #expect(throws: Never.self) {
            try await service.unsubscribe(fromSiteID: siteID, siteURL: siteURL)
        }
    }

    @Test("Unsubscribing updates the cached posts stored under the site's own URL")
    func unsubscribeUpdatesCachedPostsUnderADifferentScheme() async throws {
        // The Likes API gives the liker's blog URL as `http://` for a site the Reader has
        // cached under `https://`, and the cached posts are matched on the URL they were
        // stored with. Matching none of them is silent, and leaves the post detail header
        // offering "Subscribed" for a site the account no longer subscribes to.
        let contextManager = ContextManager.forTesting()
        let topic = ReaderSiteTopic(context: contextManager.mainContext)
        topic.siteID = NSNumber(value: siteID)
        topic.siteURL = "https://example.com"
        topic.path = "https://example.com"
        topic.following = true
        let post = ReaderPost(context: contextManager.mainContext)
        post.siteID = NSNumber(value: siteID)
        post.blogURL = "https://example.com"
        post.isFollowing = true
        contextManager.saveContextAndWait(contextManager.mainContext)

        let stub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/mine/delete")) { _ in
            HTTPStubsResponse(jsonObject: [String: Any](), statusCode: 200, headers: nil)
        }
        defer { HTTPStubs.removeStub(stub) }

        let service = makeService(contextManager: contextManager)

        try await service.unsubscribe(fromSiteID: siteID, siteURL: "http://example.com")

        // The cached posts are updated on a background context, after the request settles.
        let postID = post.objectID
        func isPostFollowing() -> Bool {
            contextManager.performQuery { context in
                (try? context.existingObject(with: postID))
                    .flatMap { ($0 as? ReaderPost)?.isFollowing } ?? true
            }
        }
        for _ in 0..<100 where isPostFollowing() {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(!isPostFollowing())
    }

    @Test("A rejected unsubscribe is reported")
    func unsubscribeFailureIsReported() async throws {
        let stub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/mine/delete")) { _ in
            HTTPStubsResponse(jsonObject: [String: Any](), statusCode: 500, headers: nil)
        }
        defer { HTTPStubs.removeStub(stub) }

        let service = makeService()

        await #expect(throws: (any Error).self) {
            try await service.unsubscribe(fromSiteID: siteID, siteURL: siteURL)
        }
    }

    // MARK: - Helpers

    /// A service backed by a signed-in WordPress.com account, so its requests are made.
    private func makeService(
        contextManager: ContextManager = ContextManager.forTesting()
    ) -> UserProfileSubscriptionService {
        AccountService(coreDataStack: contextManager)
            .createOrUpdateAccount(withUsername: "testuser", authToken: "authtoken")
        return UserProfileSubscriptionService(coreDataStack: contextManager)
    }
}
