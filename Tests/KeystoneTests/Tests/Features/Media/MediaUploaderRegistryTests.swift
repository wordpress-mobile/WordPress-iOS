import Foundation
import CoreData
import Testing
import WordPressCore
import WordPressData
@testable import WordPressMediaLibrary
@testable import WordPress

@Suite("MediaUploaderRegistry", .serialized)
@MainActor
struct MediaUploaderRegistryTests {
    let contextManager = ContextManager.forTesting()
    var mainContext: NSManagedObjectContext { contextManager.mainContext }

    // WordPressSite(blog:) for a dotCom blog requires a non-nil dotComID and
    // account.authToken so it can construct the .dotCom case without hitting
    // the keychain.
    private func makeBlog(siteId: Int) -> Blog {
        let blog = ModelTestHelper.insertDotComBlog(context: mainContext)
        blog.dotComID = siteId as NSNumber
        blog.account?.authToken = "test-token"
        // TaggedManagedObjectID(blog) requires a permanent ID; save the
        // context so Core Data assigns one before the blog is keyed.
        contextManager.saveContextAndWait(mainContext)
        return blog
    }

    @Test("Returns the same uploader for the same blog")
    func sameBlogReturnsSameUploader() throws {
        let blog = makeBlog(siteId: 1)
        let registry = MediaUploaderRegistry(mainContext: mainContext)
        let first = try registry.uploader(for: blog)
        let second = try registry.uploader(for: blog)
        #expect(first === second)
    }

    @Test("tearDown removes only the targeted blog's uploader")
    func tearDownIsTargeted() async throws {
        let blogA = makeBlog(siteId: 1)
        let blogB = makeBlog(siteId: 2)
        let registry = MediaUploaderRegistry(mainContext: mainContext)
        _ = try registry.uploader(for: blogA)
        let bUploader = try registry.uploader(for: blogB)
        await registry.tearDown(blogID: TaggedManagedObjectID(blogA))
        let bAgain = try registry.uploader(for: blogB)
        #expect(bUploader === bAgain)
    }

    @Test("tearDownAll clears every uploader")
    func tearDownAllClears() async throws {
        let blogA = makeBlog(siteId: 1)
        let blogB = makeBlog(siteId: 2)
        let registry = MediaUploaderRegistry(mainContext: mainContext)
        let aFirst = try registry.uploader(for: blogA)
        _ = try registry.uploader(for: blogB)
        await registry.tearDownAll()
        let aSecond = try registry.uploader(for: blogA)
        #expect(aFirst !== aSecond)
    }

    @Test("Uploads use the factory's current client after the token changes")
    func uploadsFollowRotatedCredentials() async throws {
        let blog = makeBlog(siteId: 1)
        let registry = MediaUploaderRegistry(mainContext: mainContext)
        let uploader = try registry.uploader(for: blog)

        // Same Blog/WPAccount, new token (what the authtoken fixer in
        // AccountService.createOrUpdateAccountWithUserDetails does).
        blog.account?.authToken = "rotated-token"
        contextManager.saveContextAndWait(mainContext)

        let current = WordPressClientFactory.shared.instance(for: try WordPressSite(blog: blog))
        let uploadClient = try await nextUploadClient(of: uploader)
        #expect(uploadClient === current)
    }

    @Test("Uploads for a deleted blog fail with a site error")
    func deletedBlogFailsWithSiteUnavailable() async throws {
        let blog = makeBlog(siteId: 1)
        let registry = MediaUploaderRegistry(mainContext: mainContext)
        let uploader = try registry.uploader(for: blog)

        mainContext.delete(blog)
        contextManager.saveContextAndWait(mainContext)

        await #expect(throws: MediaUploadClientError.siteUnavailable) {
            try await nextUploadClient(of: uploader)
        }
    }

    /// The client the uploader would send its next upload through.
    private func nextUploadClient(of uploader: MediaUploader) async throws -> WordPressClient? {
        let transport = uploader.transport as? DefaultMediaUploadTransport
        return try await transport?.clientProvider()
    }

    @Test("Deleting a blog tears down its uploader")
    func blogDeletionTearsDownUploader() throws {
        let blogA = makeBlog(siteId: 1)
        let blogB = makeBlog(siteId: 2)
        let blogAID = TaggedManagedObjectID(blogA)
        let blogBID = TaggedManagedObjectID(blogB)
        let registry = MediaUploaderRegistry(mainContext: mainContext)
        _ = try registry.uploader(for: blogA)
        _ = try registry.uploader(for: blogB)

        mainContext.delete(blogA)
        contextManager.saveContextAndWait(mainContext)

        #expect(!registry.hasUploader(blogID: blogAID))
        #expect(registry.hasUploader(blogID: blogBID))
    }

    @Test("Deleting a blog on a background context tears down its uploader")
    func backgroundBlogDeletionTearsDownUploader() async throws {
        let blogID = TaggedManagedObjectID(makeBlog(siteId: 1))
        let registry = MediaUploaderRegistry(mainContext: mainContext)
        _ = try registry.uploader(for: try mainContext.existingObject(with: blogID))
        // Nothing on the main context holds the Blog any more, as after the
        // user leaves Media for another site.
        mainContext.reset()

        try await contextManager.performAndSave { context in
            context.delete(try context.existingObject(with: blogID))
        }

        #expect(try await uploaderIsTornDown(blogID, in: registry))
    }

    @Test("Deleting the account tears down its blogs' uploaders")
    func accountDeletionTearsDownUploaders() async throws {
        let blogID = TaggedManagedObjectID(makeBlog(siteId: 1))
        let registry = MediaUploaderRegistry(mainContext: mainContext)
        _ = try registry.uploader(for: try mainContext.existingObject(with: blogID))
        mainContext.reset()

        // As on logout: the account is deleted on a background context and
        // its blogs go with it by cascade.
        let request = NSFetchRequest<WPAccount>(entityName: WPAccount.entityName())
        let account = try #require(try mainContext.fetch(request).first)
        let accountID = TaggedManagedObjectID(account)
        try await contextManager.performAndSave { context in
            context.delete(try context.existingObject(with: accountID))
        }

        #expect(try await uploaderIsTornDown(blogID, in: registry))
    }

    @Test("An unsaved blog deletion keeps its uploader")
    func unsavedBlogDeletionKeepsUploader() throws {
        let blog = makeBlog(siteId: 1)
        let blogID = TaggedManagedObjectID(blog)
        let registry = MediaUploaderRegistry(mainContext: mainContext)
        _ = try registry.uploader(for: blog)

        mainContext.delete(blog)
        mainContext.processPendingChanges()

        #expect(registry.hasUploader(blogID: blogID))
    }

    /// Background saves reach the main context through an asynchronous
    /// merge, so poll instead of checking once.
    private func uploaderIsTornDown(
        _ blogID: TaggedManagedObjectID<Blog>,
        in registry: MediaUploaderRegistry
    ) async throws -> Bool {
        for _ in 0..<50 {
            if !registry.hasUploader(blogID: blogID) {
                return true
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        return false
    }
}
