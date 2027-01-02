import CoreData
import Foundation
import Testing
import WordPressData
import WordPressMediaLibrary

@testable import WordPress

@MainActor
struct MediaLibraryRoutingCapabilitiesTests {
    @Test func dotComBlogWithUploadFilesTrue_supportsUpload() {
        let context = ContextManager.forTesting().mainContext
        let blog = makeDotComBlog(in: context)
        blog.capabilities = [Blog.Capability.uploadFiles.rawValue: true]

        let capabilities = MediaLibraryRouting.capabilities(for: blog)

        #expect(capabilities.supportsUpload)
    }

    @Test func dotComBlogWithContributorCapabilities_doesNotSupportUpload() {
        let context = ContextManager.forTesting().mainContext
        let blog = makeDotComBlog(in: context)
        blog.capabilities = [
            Blog.Capability.uploadFiles.rawValue: false,
            Blog.Capability.editPosts.rawValue: true
        ]

        let capabilities = MediaLibraryRouting.capabilities(for: blog)

        #expect(!capabilities.supportsUpload)
    }

    @Test func dotComBlogWithoutUploadFilesKey_doesNotSupportUpload() {
        let context = ContextManager.forTesting().mainContext
        let blog = makeDotComBlog(in: context)
        blog.capabilities = [Blog.Capability.editPosts.rawValue: true]

        let capabilities = MediaLibraryRouting.capabilities(for: blog)

        #expect(!capabilities.supportsUpload)
    }

    @Test func dotComBlogWithEmptyCapabilitiesMap_doesNotSupportUpload() {
        let context = ContextManager.forTesting().mainContext
        let blog = makeDotComBlog(in: context)
        blog.capabilities = [:]

        let capabilities = MediaLibraryRouting.capabilities(for: blog)

        #expect(!capabilities.supportsUpload)
    }

    @Test func selfHostedBlogWithoutCapabilitiesMap_supportsUpload() {
        let context = ContextManager.forTesting().mainContext
        let blog = BlogBuilder(context, dotComID: nil)
            .isNotHostedAtWPcom()
            .with(url: "https://selfhosted.example.com")
            .with(username: "contrib")
            .build()
        #expect(blog.capabilities == nil)

        let capabilities = MediaLibraryRouting.capabilities(for: blog)

        #expect(capabilities.supportsUpload)
    }

    @Test func dotComAdminBlogs_onlySupportsUploadDiffersWhenUploadFilesChanges() {
        let context = ContextManager.forTesting().mainContext
        let canUploadBlog = makeDotComBlog(in: context, isAdmin: true)
        canUploadBlog.capabilities = [Blog.Capability.uploadFiles.rawValue: true]

        let cannotUploadBlog = makeDotComBlog(in: context, isAdmin: true)
        cannotUploadBlog.capabilities = [Blog.Capability.uploadFiles.rawValue: false]

        let canUpload = MediaLibraryRouting.capabilities(for: canUploadBlog)
        let cannotUpload = MediaLibraryRouting.capabilities(for: cannotUploadBlog)

        #expect(canUpload.supportsAltEditing)
        #expect(canUpload.supportsMetadataEditing)
        #expect(canUpload.supportsDeletion)
        #expect(canUpload.supportsUpload)

        #expect(cannotUpload.supportsAltEditing)
        #expect(cannotUpload.supportsMetadataEditing)
        #expect(cannotUpload.supportsDeletion)
        #expect(!cannotUpload.supportsUpload)
    }

    private func makeDotComBlog(
        in context: NSManagedObjectContext,
        isAdmin: Bool = false
    ) -> Blog {
        BlogBuilder(context)
            .isHostedAtWPcom()
            .with(isAdmin: isAdmin)
            .withAnAccount(username: "capabilities-\(UUID().uuidString)", authToken: "valid-token")
            .with(dotComID: 3001)
            .build()
    }
}
