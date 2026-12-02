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
            try await service.subscribe(toSiteID: siteID)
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
            try await service.subscribe(toSiteID: siteID)
        }
    }

    // MARK: - Unsubscribing

    @Test("Unsubscribing succeeds")
    func unsubscribeSucceeds() async throws {
        let stub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/mine/delete")) { _ in
            HTTPStubsResponse(jsonObject: [String: Any](), statusCode: 200, headers: nil)
        }
        defer { HTTPStubs.removeStub(stub) }

        let service = makeService()

        await #expect(throws: Never.self) {
            try await service.unsubscribe(fromSiteID: siteID)
        }
    }

    @Test("A rejected unsubscribe is reported")
    func unsubscribeFailureIsReported() async throws {
        let stub = stub(condition: isPath("/rest/v1.1/sites/\(siteID)/follows/mine/delete")) { _ in
            HTTPStubsResponse(jsonObject: [String: Any](), statusCode: 500, headers: nil)
        }
        defer { HTTPStubs.removeStub(stub) }

        let service = makeService()

        await #expect(throws: (any Error).self) {
            try await service.unsubscribe(fromSiteID: siteID)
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
