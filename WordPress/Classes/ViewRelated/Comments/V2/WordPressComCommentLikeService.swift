import WordPressAPI
import WordPressComments

struct WordPressComCommentLikeService: CommentLikeService {
    let siteID: UInt64
    let client: WPComApiClient

    func isLiked(commentID: Int64) async throws -> Bool {
        try await client.readerLikes.getCommentLikeState(wpComSiteId: siteID, commentId: commentID).data.iLike
    }

    func like(commentID: Int64) async throws -> Bool {
        try await client.readerLikes.likeComment(wpComSiteId: siteID, commentId: commentID).data.iLike
    }

    func unlike(commentID: Int64) async throws -> Bool {
        try await client.readerLikes.unlikeComment(wpComSiteId: siteID, commentId: commentID).data.iLike
    }
}
