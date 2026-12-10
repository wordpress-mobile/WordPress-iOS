@testable import WordPressComments

@MainActor
final class FakeCommentLikeService: CommentLikeService {
    enum Operation: Equatable {
        case read, like, unlike
    }

    private(set) var calls: [Operation] = []
    private(set) var commentIDs: [Int64] = []
    private var pending: [CheckedContinuation<Bool, Error>?] = []

    func isLiked(commentID: Int64) async throws -> Bool {
        try await record(.read, commentID)
    }

    func like(commentID: Int64) async throws -> Bool {
        try await record(.like, commentID)
    }

    func unlike(commentID: Int64) async throws -> Bool {
        try await record(.unlike, commentID)
    }

    private func record(_ operation: Operation, _ commentID: Int64) async throws -> Bool {
        calls.append(operation)
        commentIDs.append(commentID)
        return try await withCheckedThrowingContinuation { pending.append($0) }
    }

    private(set) var serverLikesComment = false

    func loseWriteResponse(_ index: Int) {
        guard calls.indices.contains(index), calls[index] != .read else { return }
        serverLikesComment = calls[index] == .like
        finish(index, with: .failure(FakeServiceError()))
    }

    func finish(_ index: Int, with result: Result<Bool, Error>) {
        guard pending.indices.contains(index) else { return }
        pending[index]?.resume(with: result)
        pending[index] = nil
    }
}
