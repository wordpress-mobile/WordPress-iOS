import Testing
import WordPressComments
@testable import WordPress

@MainActor
struct CommentsNotificationLikeServiceTests {
    @Test func successfulWritesRefreshOnlyTheirOriginatingNotification() async throws {
        let service = Service()
        var refreshed: [String] = []
        let first = NotificationCommentLikeService(service: service, onChange: { refreshed.append("first-site-note") })
        let second = NotificationCommentLikeService(
            service: service,
            onChange: { refreshed.append("second-site-note") }
        )

        #expect(try await first.isLiked(commentID: 7) == false)
        #expect(refreshed.isEmpty)
        #expect(try await first.like(commentID: 7))
        #expect(refreshed == ["first-site-note"])
        #expect(try await second.unlike(commentID: 7) == false)
        #expect(refreshed == ["first-site-note", "second-site-note"])
        #expect(service.writes == [7, 7])
    }

    @Test func failedWritesDoNotRefreshNotification() async {
        let service = Service()
        service.fails = true
        var refreshed = false
        let wrapper = NotificationCommentLikeService(service: service, onChange: { refreshed = true })

        await #expect(throws: Failure.self) { try await wrapper.like(commentID: 7) }
        await #expect(throws: Failure.self) { try await wrapper.unlike(commentID: 7) }
        #expect(!refreshed)
    }

    private struct Failure: Error {}

    private final class Service: CommentLikeService {
        var fails = false
        var writes: [Int64] = []

        func isLiked(commentID: Int64) async throws -> Bool { false }

        func like(commentID: Int64) async throws -> Bool {
            writes.append(commentID)
            if fails { throw Failure() }
            return true
        }

        func unlike(commentID: Int64) async throws -> Bool {
            writes.append(commentID)
            if fails { throw Failure() }
            return false
        }
    }
}
