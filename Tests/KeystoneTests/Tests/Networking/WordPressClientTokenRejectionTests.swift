import Foundation
import Testing
import WordPressAPI
import WordPressCore
@testable import WordPress
@testable import WordPressData

/// Rejections of the WordPress.com token that a client sends through the WordPress.com proxy.
@MainActor
struct WordPressClientTokenRejectionTests {
    private let contextManager = ContextManager.forTesting()

    @Test func rejectionClearsTheTokenTheClientSent() async throws {
        let blog = try makeBlog(accountToken: "rejected-token")
        let account = try #require(blog.account)

        await notifyRejection(clientToken: "rejected-token", blog: blog)

        #expect(account.authToken == nil)
    }

    @Test func rejectionKeepsATokenStoredAfterTheClientWasCreated() async throws {
        // A sign-in stored a new token while a request with the previous one was in flight.
        let blog = try makeBlog(accountToken: "new-token")
        let account = try #require(blog.account)

        await notifyRejection(clientToken: "old-token", blog: blog)

        #expect(account.authToken == "new-token")
    }

    // MARK: - Helpers

    /// The account uses a test keychain that only this instance reads, so the tests keep the instance.
    private func makeBlog(accountToken: String) throws -> Blog {
        let blog = BlogBuilder(contextManager.mainContext)
            .withAnAccount(authToken: accountToken)
            .build()
        try contextManager.mainContext.save()
        return blog
    }

    private func notifyRejection(clientToken: String, blog: Blog) async {
        let site = WordPressSite(
            blogId: TaggedManagedObjectID(blog),
            siteURL: URL(string: "https://example.wordpress.com")!,
            flavor: .dotCom(.init(siteId: 1, oAuthToken: clientToken, applicationPassword: nil))
        )

        await AppNotifier(site: site, coreDataStack: contextManager)
            .requestedWithInvalidAuthentication(requestUrl: "https://public-api.wordpress.com/wp/v2/sites/1/posts")
    }
}
