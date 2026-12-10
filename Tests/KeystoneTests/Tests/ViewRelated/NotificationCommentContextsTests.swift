import Foundation
import OHHTTPStubs
import OHHTTPStubsSwift
import Testing

@testable import WordPress
@testable import WordPressData

@MainActor
@Suite(.serialized)
struct NotificationCommentContextsTests {
    @Test func sameTransportPreservesContextAndCredentialLossDiscardsIt() throws {
        let contextManager = ContextManager.forTesting()
        let blog = makeBlog(in: contextManager)
        defer { cleanUp(blog) }
        let contexts = NotificationCommentContextCache<Marker>()
        let original = try #require(contexts.value(for: blog) { _, _ in Marker() })
        #expect(original === contexts.value(for: blog) { _, _ in Marker() })

        blog.account?.authToken = nil
        #expect(contexts.value(for: blog) { _, _ in Marker() } == nil)

        blog.account?.authToken = "test-token"
        let restored = try #require(contexts.value(for: blog) { _, _ in Marker() })
        #expect(original !== restored)
        #expect(restored === contexts.value(for: blog) { _, _ in Marker() })
    }

    @Test func transportChangeReplacesContext() throws {
        let contextManager = ContextManager.forTesting()
        let blog = makeBlog(in: contextManager)
        defer { cleanUp(blog) }
        let contexts = NotificationCommentContextCache<Marker>()
        let proxy = try #require(contexts.value(for: blog) { _, _ in Marker() })
        try blog.setApplicationToken("test-application-password")
        defer { try? blog.deleteApplicationToken() }

        let direct = try #require(contexts.value(for: blog) { _, _ in Marker() })
        #expect(proxy !== direct)
        #expect(direct === contexts.value(for: blog) { _, _ in Marker() })

        try blog.deleteApplicationToken()
        let proxyAgain = try #require(contexts.value(for: blog) { _, _ in Marker() })
        #expect(direct !== proxyAgain)
        #expect(proxyAgain === contexts.value(for: blog) { _, _ in Marker() })
    }

    private func makeBlog(in contextManager: ContextManager) -> Blog {
        let url = "https://\(UUID().uuidString.lowercased()).example.com"
        let blog = BlogBuilder(contextManager.mainContext, dotComID: 123)
            .with(url: url)
            .withAnAccount(username: UUID().uuidString, authToken: "test-token")
            .with(username: "test-user")
            .with(restApiRootURL: "\(url)/wp-json/")
            .build()
        blog.account?.uuid = UUID().uuidString
        contextManager.saveContextAndWait(contextManager.mainContext)
        return blog
    }

    private func cleanUp(_ blog: Blog) {
        blog.account?.authToken = nil
    }

    private final class Marker {}
}
