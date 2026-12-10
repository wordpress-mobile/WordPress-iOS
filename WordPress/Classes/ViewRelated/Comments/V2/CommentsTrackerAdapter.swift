import WordPressComments
import WordPressShared

/// Maps `CommentsTrackedEvent` to the app's real analytics events, attaching the
/// site segmentation (blog_id, site_type) that legacy `CommentAnalytics` adds via
/// the blog-associated track overload.
struct CommentsTrackerAdapter: CommentsTracker {
    /// Captured once at construction as a `Sendable` snapshot: `track(_:)`
    /// is a non-isolated protocol requirement.
    private let blogProperties: BlogAnalyticsProperties
    private let detailSource: String

    init(blogProperties: BlogAnalyticsProperties, detailSource: String = "sites") {
        self.blogProperties = blogProperties
        self.detailSource = detailSource
    }

    func track(_ event: CommentsTrackedEvent) {
        let (analyticsEvent, commentID, postID): (WPAnalyticsEvent, Int64, Int64) =
            switch event {
            case .detailViewed(let c, let p): (.commentViewed, c, p)
            case .liked(let c, let p): (.commentLiked, c, p)
            case .unliked(let c, let p): (.commentUnliked, c, p)
            case .approved(let c, let p): (.commentApproved, c, p)
            case .unapproved(let c, let p): (.commentUnApproved, c, p)
            case .spammed(let c, let p): (.commentSpammed, c, p)
            case .trashed(let c, let p): (.commentTrashed, c, p)
            case .repliedTo(let c, let p): (.commentRepliedTo, c, p)
            case .editorOpened(let c, let p): (.commentEditorOpened, c, p)
            case .edited(let c, let p): (.commentEdited, c, p)
            }
        let context = if case .detailViewed = event { detailSource } else { "sites" }
        WPAnalytics.track(
            analyticsEvent,
            properties: [
                "context": context,
                WPAppAnalyticsKeyPostID: postID,
                WPAppAnalyticsKeyCommentID: commentID
            ],
            blogProperties: blogProperties
        )
    }
}
