import Testing
import WordPressComments
import WordPressShared
@testable import WordPress

@MainActor
struct CommentsTrackerAdapterTests {
    @Test func likeEventsIncludeTheCommentPostAndSite() {
        TestAnalyticsTracker.setup()
        defer { TestAnalyticsTracker.tearDown() }
        let adapter = CommentsTrackerAdapter(blogProperties: BlogAnalyticsProperties(dotComID: 73, isWPForTeams: true))
        adapter.track(.liked(commentID: 5, postID: 9))
        adapter.track(.unliked(commentID: 5, postID: 9))

        let events = TestAnalyticsTracker.tracked
        #expect(events.map(\.event) == ["comment_liked", "comment_unliked"])
        for event in events {
            #expect(event.properties["context"] as? String == "sites")
            #expect(event.properties["comment_id"] as? Int64 == 5)
            #expect(event.properties["post_id"] as? Int64 == 9)
            #expect(event.properties["blog_id"] as? Int == 73)
            #expect(event.properties["site_type"] as? String == WPAppAnalyticsValueSiteTypeP2)
        }
    }

    @Test func notificationsSourceAppliesOnlyToDetailViews() {
        TestAnalyticsTracker.setup()
        defer { TestAnalyticsTracker.tearDown() }
        let adapter = CommentsTrackerAdapter(
            blogProperties: BlogAnalyticsProperties(dotComID: 73, isWPForTeams: true),
            detailSource: "notifications"
        )
        adapter.track(.detailViewed(commentID: 5, postID: 9))
        adapter.track(.liked(commentID: 5, postID: 9))

        #expect(TestAnalyticsTracker.tracked[0].properties["context"] as? String == "notifications")
        #expect(TestAnalyticsTracker.tracked[1].properties["context"] as? String == "sites")
    }
}
