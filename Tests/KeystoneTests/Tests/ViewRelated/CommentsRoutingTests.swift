import Foundation
import Testing
import WordPressComments
import WordPressData

@testable import WordPress

struct CommentsRoutingTests {
    @Test(arguments: [false, true], [false, true])
    func flagOffOpensLegacy(hasAccount: Bool, credentialsResolve: Bool) {
        #expect(
            CommentsRouting.route(isEnabled: false, hasAccount: hasAccount, credentialsResolve: credentialsResolve)
                == .legacy
        )
    }

    @Test func accountOpensV2WhenCredentialsResolve() {
        #expect(CommentsRouting.route(isEnabled: true, hasAccount: true, credentialsResolve: true) == .v2)
    }

    @Test func accountOpensLegacyWhenCredentialsDoNotResolve() {
        #expect(CommentsRouting.route(isEnabled: true, hasAccount: true, credentialsResolve: false) == .legacy)
    }

    @Test(arguments: [false, true])
    func selfHostedAlwaysUsesApplicationPasswordView(credentialsResolve: Bool) {
        #expect(
            CommentsRouting.route(isEnabled: true, hasAccount: false, credentialsResolve: credentialsResolve)
                == .applicationPasswordRequired
        )
    }

    @Test(arguments: [
        ("https://example.com", CommentsRouting.LinkDestination.webView),
        ("HTTP://example.com", .webView),
        ("mailto:hello@example.com", .system),
        ("tel:5550100", .system)
    ])
    func linkDestination(address: String, expected: CommentsRouting.LinkDestination) throws {
        let url = try #require(URL(string: address))
        #expect(CommentsRouting.destination(for: url) == expected)
    }

    @MainActor
    @Test(arguments: [false, true])
    func accountDraftSurvivesSwitchToDirectAccess(hasUserID: Bool) throws {
        let contextManager = ContextManager.forTesting()
        let siteURL = "https://\(UUID().uuidString.lowercased()).example.com"
        let blog = BlogBuilder(contextManager.mainContext)
            .with(url: siteURL)
            .withAnAccount(username: "wpcom-user")
            .with(username: "site-user")
            .with(restApiRootURL: "\(siteURL)/wp-json/")
            .build()
        blog.account?.userID = hasUserID ? 42 : nil
        contextManager.saveContextAndWait(contextManager.mainContext)
        defer { WordPressClientFactory.shared.evictInstance(for: TaggedManagedObjectID(blog)) }

        let proxy = try #require(CommentsRouting.makeDependencies(for: blog))
        proxy.draftStore.saveDraft("reply", commentID: 7)
        defer { proxy.draftStore.deleteDraft(commentID: 7) }

        let accountStore = UserDefaultsCommentDraftStore(
            siteURL: try blog.getUrl(),
            wpComUser: hasUserID ? "42" : "wpcom-user"
        )
        #expect(accountStore.loadDraft(commentID: 7) == "reply")

        try blog.setApplicationToken("test-password")
        defer { try? blog.deleteApplicationToken() }
        let direct = try #require(CommentsRouting.makeDependencies(for: blog))
        #expect(proxy.client !== direct.client)
        #expect(direct.draftStore.loadDraft(commentID: 7) == "reply")
    }
}
