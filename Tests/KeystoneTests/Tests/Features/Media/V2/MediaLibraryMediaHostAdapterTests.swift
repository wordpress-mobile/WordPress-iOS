import Foundation
import Testing
import WordPressData
@testable import WordPress

@MainActor
@Suite("MediaLibraryMediaHostAdapter")
struct MediaLibraryMediaHostAdapterTests {
    @Test func requiresOriginalImageFilesIsTrueOnlyForPrivateAtomicSites() {
        let contextManager = ContextManager.forTesting()
        let context = contextManager.mainContext

        let privateAtomic = BlogBuilder(context, dotComID: 246_482_522)
            .isHostedAtWPcom()
            .with(atomic: true)
            .with(siteName: "Private Atomic")
            .with(siteVisibility: .private)
            .with(url: "https://atomicarts0.com")
            .withAnAccount(username: "alice", authToken: "token-atomic")
            .build()

        let privateSimple = BlogBuilder(context, dotComID: 256_210_517)
            .isHostedAtWPcom()
            .with(atomic: false)
            .with(siteName: "Private Simple")
            .with(siteVisibility: .private)
            .with(url: "https://private.wordpress.com")
            .withAnAccount(username: "alice", authToken: "token-simple")
            .build()

        let publicAtomic = BlogBuilder(context, dotComID: 246_482_523)
            .isHostedAtWPcom()
            .with(atomic: true)
            .with(siteName: "Public Atomic")
            .with(siteVisibility: .public)
            .with(url: "https://public-atomic.example.com")
            .withAnAccount(username: "alice", authToken: "token-public")
            .build()

        let publicSelfHosted = BlogBuilder(context, dotComID: nil)
            .isNotHostedAtWPcom()
            .with(siteName: "Public Self-Hosted")
            .with(siteVisibility: .public)
            .with(url: "https://selfhosted.example.com")
            .build()

        let privateSelfHosted = BlogBuilder(context, dotComID: nil)
            .isNotHostedAtWPcom()
            .with(siteName: "Private Self-Hosted")
            .with(siteVisibility: .private)
            .with(url: "https://private-selfhosted.example.com")
            .build()

        contextManager.saveContextAndWait(context)

        #expect(privateAtomic.isPrivate)
        #expect(privateAtomic.isAtomic)
        #expect(privateSimple.isPrivate)
        #expect(!privateSimple.isAtomic)

        #expect(
            MediaLibraryMediaHostAdapter(blog: privateAtomic, coreDataStack: contextManager).requiresOriginalImageFiles
        )
        #expect(
            !MediaLibraryMediaHostAdapter(blog: privateSimple, coreDataStack: contextManager).requiresOriginalImageFiles
        )
        #expect(
            !MediaLibraryMediaHostAdapter(blog: publicAtomic, coreDataStack: contextManager).requiresOriginalImageFiles
        )
        #expect(
            !MediaLibraryMediaHostAdapter(blog: publicSelfHosted, coreDataStack: contextManager)
                .requiresOriginalImageFiles
        )
        #expect(
            !MediaLibraryMediaHostAdapter(blog: privateSelfHosted, coreDataStack: contextManager)
                .requiresOriginalImageFiles
        )
    }

    @Test func deletedBlogThrowsOnRequestAndAsset() async {
        let contextManager = ContextManager.forTesting()
        let context = contextManager.mainContext

        let blog = BlogBuilder(context, dotComID: 256_210_517)
            .isHostedAtWPcom()
            .with(siteName: "Private Simple")
            .with(siteVisibility: .private)
            .with(url: "https://private.wordpress.com")
            .withAnAccount(username: "alice", authToken: "token-1")
            .build()
        contextManager.saveContextAndWait(context)

        let adapter = MediaLibraryMediaHostAdapter(blog: blog, coreDataStack: contextManager)

        context.delete(blog)
        contextManager.saveContextAndWait(context)

        let url = URL(string: "https://private.wordpress.com/wp-content/uploads/photo.jpg")!
        await #expect(throws: MediaLibraryMediaHostAdapter.Error.self) {
            _ = try await adapter.authenticatedRequest(for: url)
        }
        await #expect(throws: MediaLibraryMediaHostAdapter.Error.self) {
            _ = try await adapter.authenticatedAsset(for: url)
        }
    }

    @Test func subsequentRequestsPickUpUpdatedAccountToken() async throws {
        let contextManager = ContextManager.forTesting()
        let context = contextManager.mainContext

        let blog = BlogBuilder(context, dotComID: 256_210_517)
            .isHostedAtWPcom()
            .with(siteName: "Private Simple")
            .with(siteVisibility: .private)
            .with(url: "https://private.wordpress.com")
            .withAnAccount(username: "alice", authToken: "token-1")
            .build()
        contextManager.saveContextAndWait(context)

        let adapter = MediaLibraryMediaHostAdapter(blog: blog, coreDataStack: contextManager)
        let url = URL(string: "https://private.wordpress.com/wp-content/uploads/photo.jpg")!

        let firstRequest = try await adapter.authenticatedRequest(for: url)
        #expect(firstRequest.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")

        blog.account?.authToken = "token-2"
        contextManager.saveContextAndWait(context)

        let secondRequest = try await adapter.authenticatedRequest(for: url)
        #expect(secondRequest.value(forHTTPHeaderField: "Authorization") == "Bearer token-2")
    }
}
