import Testing

@testable import WordPress
@testable import WordPressData

@MainActor
struct PostSettingsRevisionTests {
    @Test(arguments: [false, true], [0, 1, 3])
    func preservesRevisions(isPage: Bool, revisionCount: Int) throws {
        let stack = ContextManager.forTesting()
        let context = stack.mainContext
        let post: AbstractPost = isPage ? PageBuilder(context).build() : PostBuilder(context).build()
        post.postID = nil
        post.status = .draft
        post.content = "Original content"

        var latest = post
        for _ in 0..<revisionCount {
            latest = latest.createRevision()
        }
        latest.content = "Editor content"
        stack.saveContextAndWait(context)
        let revisions = post.allRevisions

        var settings = PostSettings(from: latest)
        settings.status = .publish
        settings.slug = "publish-new-post"

        // A retry must work before Core Data processes the temporary deletion.
        for _ in 0..<2 {
            let parameters = settings.makeUpdateParameters(from: latest)

            #expect(parameters.status == Post.Status.publish.rawValue)
            #expect(parameters.slug == "publish-new-post")
            try #require(latest.revision == nil)
            #expect(post.latest() === latest)
            #expect(post.allRevisions == revisions)
            #expect(revisions.allSatisfy { !$0.isDeleted })
            #expect(latest.content == "Editor content")
            #expect(latest.status == .draft)
        }

        stack.saveContextAndWait(context)
        #expect(post.latest() === latest)
        #expect(post.allRevisions == revisions)
        #expect(latest.content == "Editor content")
    }
}
