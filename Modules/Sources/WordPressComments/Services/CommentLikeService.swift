@MainActor
public protocol CommentLikeService {
    func isLiked(commentID: Int64) async throws -> Bool
    func like(commentID: Int64) async throws -> Bool
    func unlike(commentID: Int64) async throws -> Bool
}
