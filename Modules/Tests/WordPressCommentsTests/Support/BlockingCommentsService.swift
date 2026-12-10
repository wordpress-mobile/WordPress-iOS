import Foundation
import WordPressAPI
@testable import WordPressComments

/// A service whose list, fetch, and status calls suspend until the test
/// resolves them by index, so a test can interleave in-flight calls
/// deterministically (for example a `loadMore` with a `refresh`, two detail
/// appearances, or a moderation request still in flight).
@MainActor
final class BlockingCommentsService: CommentsServiceProtocol {
    private var continuations: [CheckedContinuation<CommentsPage, Error>] = []
    private var fetchContinuations: [CheckedContinuation<CommentDetail, Error>] = []
    private var setStatusContinuations: [CheckedContinuation<CommentDetail, Error>] = []
    private(set) var setStatusInvocations: [(id: Int64, status: CommentListItem.Status)] = []
    private(set) var callCount = 0
    private(set) var fetchCommentInvocations: [(id: Int64, allowsEditContext: Bool)] = []
    /// When nil, `numberOfReplies` blocks like the other calls.
    var numberOfRepliesResult: Result<Int, Error>? = .success(0)
    private var numberOfRepliesContinuations: [CheckedContinuation<Int, Error>] = []
    private(set) var numberOfRepliesInvocations: [Int64] = []

    private var createReplyContinuations: [CheckedContinuation<CommentDetail, Error>] = []
    private(set) var createReplyInvocations: [(postID: Int64, parentID: Int64, content: String)] = []
    /// When set, `createReply` returns immediately instead of blocking, for
    /// tests that only need the call's timing relative to a blocked `setStatus`.
    var createReplyResult: Result<CommentDetail, Error>?

    private var updateContentContinuations: [CheckedContinuation<CommentDetail, Error>] = []
    private(set) var updateContentInvocations: [(id: Int64, content: String)] = []
    /// Not blocking when set, for the same reason as `createReplyResult`.
    var updateContentResult: Result<CommentDetail, Error>?

    private(set) var searchRequests: [(query: String, nextPage: CommentsPageToken?)] = []
    private var searchContinuations: [CheckedContinuation<CommentsPage, Error>] = []

    func searchComments(query: String, nextPage: CommentsPageToken?) async throws -> CommentsPage {
        searchRequests.append((query, nextPage))
        return try await withCheckedThrowingContinuation { searchContinuations.append($0) }
    }

    func resolveSearch(callIndex: Int, with result: Result<CommentsPage, Error>) {
        searchContinuations[callIndex].resume(with: result)
    }

    func listComments(filter: CommentsListFilter, nextPage: CommentsPageToken?) async throws -> CommentsPage {
        callCount += 1
        return try await withCheckedThrowingContinuation { continuations.append($0) }
    }

    func resolve(callIndex: Int, with page: CommentsPage) {
        continuations[callIndex].resume(returning: page)
    }

    func fetchComment(id: Int64, allowsEditContext: Bool) async throws -> CommentDetail {
        fetchCommentInvocations.append((id, allowsEditContext))
        return try await withCheckedThrowingContinuation { fetchContinuations.append($0) }
    }

    var blocksStatusRead = false
    private(set) var statusReads: [Int64] = []
    private var statusContinuations: [CheckedContinuation<CommentListItem.Status, Error>] = []

    func resolveStatusRead(callIndex: Int, with status: CommentListItem.Status) {
        statusContinuations[callIndex].resume(returning: status)
    }

    func fetchStatus(id: Int64) async throws -> CommentListItem.Status {
        guard blocksStatusRead else { throw FakeServiceError() }
        statusReads.append(id)
        return try await withCheckedThrowingContinuation { statusContinuations.append($0) }
    }

    func setStatus(id: Int64, _ status: CommentListItem.Status) async throws -> CommentDetail {
        setStatusInvocations.append((id, status))
        return try await withCheckedThrowingContinuation { setStatusContinuations.append($0) }
    }

    private var restoreContinuations: [CheckedContinuation<CommentDetail, Error>] = []
    private(set) var restoreInvocations: [Int64] = []

    func restore(id: Int64, from bin: CommentListItem.Status) async throws -> CommentDetail {
        restoreInvocations.append(id)
        return try await withCheckedThrowingContinuation { restoreContinuations.append($0) }
    }

    func resolveRestore(callIndex: Int, with detail: CommentDetail) {
        restoreContinuations[callIndex].resume(returning: detail)
    }

    func resolveSetStatus(callIndex: Int, with detail: CommentDetail) {
        setStatusContinuations[callIndex].resume(returning: detail)
    }

    func failSetStatus(callIndex: Int, with error: Error) {
        setStatusContinuations[callIndex].resume(throwing: error)
    }

    func trash(id: Int64) async throws {
        throw FakeServiceError()
    }

    func delete(id: Int64) async throws {
        throw FakeServiceError()
    }

    func numberOfReplies(for id: Int64) async throws -> Int {
        numberOfRepliesInvocations.append(id)
        if let numberOfRepliesResult { return try numberOfRepliesResult.get() }
        return try await withCheckedThrowingContinuation { numberOfRepliesContinuations.append($0) }
    }

    func resolveNumberOfReplies(callIndex: Int, with count: Int) {
        numberOfRepliesContinuations[callIndex].resume(returning: count)
    }

    func resolveFetch(callIndex: Int, with detail: CommentDetail) {
        fetchContinuations[callIndex].resume(returning: detail)
    }

    func createReply(postID: Int64, parentID: Int64, content: String) async throws -> CommentDetail {
        createReplyInvocations.append((postID, parentID, content))
        if let createReplyResult { return try createReplyResult.get() }
        return try await withCheckedThrowingContinuation { createReplyContinuations.append($0) }
    }

    func resolveCreateReply(callIndex: Int, with detail: CommentDetail) {
        createReplyContinuations[callIndex].resume(returning: detail)
    }

    func failCreateReply(callIndex: Int, with error: Error) {
        createReplyContinuations[callIndex].resume(throwing: error)
    }

    func updateContent(id: Int64, content: String) async throws -> CommentDetail {
        updateContentInvocations.append((id, content))
        if let updateContentResult { return try updateContentResult.get() }
        return try await withCheckedThrowingContinuation { updateContentContinuations.append($0) }
    }

    func resolveUpdateContent(callIndex: Int, with detail: CommentDetail) {
        updateContentContinuations[callIndex].resume(returning: detail)
    }

    func failUpdateContent(callIndex: Int, with error: Error) {
        updateContentContinuations[callIndex].resume(throwing: error)
    }
}
