import Foundation
import Testing
@testable import WordPressComments

@MainActor
struct CommentDetailContextTests {
    @Test func reviewSessionsAreIndependentOfHostAndPreviousSession() throws {
        let context = makeDetailContext(capabilities: FakeCommentsCapabilities())
        let batch = [makeItem(status: .hold)]
        let first = try #require(context.makeReviewSession(batch: batch))
        first.skip(id: batch[0].id)
        first.close()

        let second = try #require(context.makeReviewSession(batch: batch))
        #expect(first.id != second.id)
        #expect(second.batch.map(\.id) == batch.map(\.id))
        #expect(second.position == 0)
        #expect(second.outcomes.isEmpty)
        #expect(!second.isDismissed)
    }

    @Test func emptyReviewDoesNotCreateSession() {
        let context = makeDetailContext(capabilities: FakeCommentsCapabilities())
        #expect(context.makeReviewSession(batch: []) == nil)
    }

    @Test func makesDetailViewModelWithRequestedIdentityAndSeed() {
        let context = makeDetailContext(capabilities: FakeCommentsCapabilities())
        let seed = makeItem(id: 42, authorName: "Seed author")

        let viewModel = context.makeViewModel(id: 42, seed: seed)

        #expect(viewModel.commentID == 42)
        #expect(viewModel.header?.authorName == "Seed author")
    }

    @Test func makesRendererWithLinkHandler() throws {
        var opened: [URL] = []
        let context = makeDetailContext(openURL: { opened.append($0) })
        let url = try #require(URL(string: "https://example.com/comment"))

        context.makeRenderer().onLinkTapped?(url)

        #expect(opened == [url])
    }

    @Test func makeViewModelReusesCapabilityAndRetriesAfterFailure() async {
        let capabilities = FakeCommentsCapabilities()
        capabilities.error = FakeServiceError()
        let context = makeDetailContext(capabilities: capabilities)

        // Resolved while the list loads; the failure is not cached.
        await waitUntil { capabilities.invocations == 1 }
        capabilities.error = nil
        _ = context.makeViewModel(id: 1, seed: nil)
        await waitUntil { capabilities.invocations == 2 }

        // Once known, later detail screens reuse the answer.
        _ = context.makeViewModel(id: 2, seed: nil)
        for _ in 0..<10 { await Task.yield() }
        #expect(capabilities.invocations == 2)
    }
}
