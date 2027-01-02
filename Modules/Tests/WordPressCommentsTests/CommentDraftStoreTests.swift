import Foundation
import Testing
@testable import WordPressComments

@MainActor
struct CommentDraftStoreTests {
    private func makeStore(namespace: String = "site|user") -> UserDefaultsCommentDraftStore {
        let defaults = UserDefaults(suiteName: "CommentDraftStoreTests-\(UUID().uuidString)")!
        return UserDefaultsCommentDraftStore(namespace: namespace, defaults: defaults)
    }

    @Test func saveAndLoadRoundTrip() {
        let store = makeStore()
        store.saveDraft("hello", commentID: 7)
        let loaded = store.loadDraft(commentID: 7)
        #expect(loaded == "hello")
    }

    @Test func loadMissingReturnsNil() {
        let store = makeStore()
        let loaded = store.loadDraft(commentID: 1)
        #expect(loaded == nil)
    }

    @Test func deleteRemovesDraft() {
        let store = makeStore()
        store.saveDraft("hello", commentID: 3)
        store.deleteDraft(commentID: 3)
        let loaded = store.loadDraft(commentID: 3)
        #expect(loaded == nil)
    }

    @Test func draftsAreScopedByCommentID() {
        let store = makeStore()
        store.saveDraft("hello", commentID: 1)
        let loaded = store.loadDraft(commentID: 2)
        #expect(loaded == nil)
    }

    @Test func namespaceLowercasesSchemeAndHostButNotPath() {
        let namespace = UserDefaultsCommentDraftStore.namespace(
            siteURL: URL(string: "HTTPS://Example.COM/Blog")!,
            username: "Admin"
        )
        #expect(namespace == "https://example.com/Blog|Admin")
    }

    @Test func wordPressComDraftIsIsolatedFromOtherUsersOnTheSite() {
        let defaults = UserDefaults(suiteName: "CommentDraftStoreTests-\(UUID().uuidString)")!
        let url = URL(string: "https://example.com")!
        let first = UserDefaultsCommentDraftStore(siteURL: url, wpComUser: "42", defaults: defaults)
        let second = UserDefaultsCommentDraftStore(siteURL: url, wpComUser: "17", defaults: defaults)
        let selfHosted = UserDefaultsCommentDraftStore(siteURL: url, username: "42", defaults: defaults)

        first.saveDraft("reply", commentID: 1)
        #expect(first.loadDraft(commentID: 1) == "reply")
        #expect(second.loadDraft(commentID: 1) == nil)
        #expect(selfHosted.loadDraft(commentID: 1) == nil)
    }

    @Test func loadsExistingSelfHostedDraft() {
        let defaults = UserDefaults(suiteName: "CommentDraftStoreTests-\(UUID().uuidString)")!
        defaults.set("existing reply", forKey: "CommentsV2Draft.https://example.com/Blog|Admin.7")
        let store = UserDefaultsCommentDraftStore(
            siteURL: URL(string: "https://example.com/Blog")!,
            username: "Admin",
            defaults: defaults
        )
        #expect(store.loadDraft(commentID: 7) == "existing reply")
    }

    @Test func draftsAreScopedByNamespace() {
        let defaults = UserDefaults(suiteName: "CommentDraftStoreTests-\(UUID().uuidString)")!
        let store1 = UserDefaultsCommentDraftStore(namespace: "site1|user1", defaults: defaults)
        let store2 = UserDefaultsCommentDraftStore(namespace: "site2|user2", defaults: defaults)

        store1.saveDraft("draft1", commentID: 1)
        store2.saveDraft("draft2", commentID: 1)

        #expect(store1.loadDraft(commentID: 1) == "draft1")
        #expect(store2.loadDraft(commentID: 1) == "draft2")
    }
}
