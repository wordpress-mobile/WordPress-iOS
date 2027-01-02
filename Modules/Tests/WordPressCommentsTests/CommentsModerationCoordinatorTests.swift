import Foundation
import Testing
import WordPressAPI
import WordPressAPIInternal
@testable import WordPressComments

@MainActor
struct CommentsModerationCoordinatorTests {
    @Test func noEventEmittedBeforeRequestResolves() async {
        let service = BlockingCommentsService()
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        async let performed: CommentChangeEvent? = coordinator.perform(.approve, on: makeDetail(id: 1, status: .hold))
        await waitUntil { !service.setStatusInvocations.isEmpty }

        // Still blocked on the continuation: nothing emitted until it resolves.
        #expect(recorder.events.isEmpty)

        service.resolveSetStatus(callIndex: 0, with: makeDetail(id: 1, status: .approved))
        _ = try? await performed
        #expect(recorder.events == [.statusChanged(id: 1, to: .approved)])
    }

    @Test func successEmitsLandedStatusFromResponse() async {
        let service = FakeCommentsService()
        // Restore probes first and finds the comment still in the bin, so it
        // issues the restore; it lands back on approved (the saved pre-trash
        // status), not the pending stand-in.
        service.fetchStatusResults = [.success(.spam)]
        service.setStatusResult = .success(makeDetail(id: 1, status: .approved))
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        try? await coordinator.perform(.restore, on: makeDetail(id: 1, status: .spam))

        #expect(recorder.events == [.statusChanged(id: 1, to: .approved)])
        #expect(service.restoreInvocations.map(\.from) == [.spam])
    }

    @Test func trashSuccessEmitsTrashEvent() async {
        let service = FakeCommentsService() // trash() succeeds when no error queued
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        try? await coordinator.perform(.trash, on: makeDetail(id: 1, status: .approved))

        #expect(recorder.events == [.statusChanged(id: 1, to: .trash)])
    }

    @Test func deleteSuccessEmitsDeletedEvent() async {
        let service = FakeCommentsService() // delete() succeeds when no error queued
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        try? await coordinator.perform(.delete, on: makeDetail(id: 1, status: .approved))

        #expect(recorder.events == [.deleted(id: 1)])
    }

    @Test func genuineFailureThrowsAndEmitsNothing() async {
        let service = FakeCommentsService()
        service.setStatusResult = .failure(FakeServiceError())
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: (any Error).self) {
            try await coordinator.perform(.approve, on: makeDetail(id: 1, status: .hold))
        }
        #expect(recorder.events.isEmpty)
    }

    @Test func commentFailedEditProbeMatchIsSuccess() async {
        let service = FakeCommentsService()
        service.setStatusResult = .failure(WpApiError.stub(code: .CommentFailedEdit))
        // The probe finds the comment already approved (an earlier timed-out
        // attempt landed, or another moderator made the same change).
        service.fetchStatusResults = [.success(.approved)]
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: Never.self) {
            try await coordinator.perform(.approve, on: makeDetail(id: 1, status: .hold))
        }
        #expect(recorder.events == [.statusChanged(id: 1, to: .approved)])
    }

    @Test func commentFailedEditProbeMismatchEmitsConfirmedStatusAndThrowsOriginalError() async {
        let service = FakeCommentsService()
        service.setStatusResult = .failure(WpApiError.stub(code: .CommentFailedEdit))
        // The probe finds a different status: the action genuinely failed.
        service.fetchStatusResults = [.success(.spam)]
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: WpApiError.self) {
            try await coordinator.perform(.approve, on: makeDetail(id: 1, status: .hold))
        }
        #expect(recorder.events == [.statusChanged(id: 1, to: .spam)])
    }

    @Test func commentFailedEditProbeFailureThrowsOriginalError() async {
        let service = FakeCommentsService()
        service.setStatusResult = .failure(WpApiError.stub(code: .CommentFailedEdit))
        // The probe itself fails: fall through to the original error, no event.
        service.fetchStatusResults = [.failure(FakeServiceError())]
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        var caught: Error?
        do {
            try await coordinator.perform(.approve, on: makeDetail(id: 1, status: .hold))
        } catch {
            caught = error
        }

        #expect((caught as? WpApiError)?.wpErrorCode == .CommentFailedEdit)
        #expect(recorder.events.isEmpty)
    }

    @Test func restoreProbeAlreadyActiveSkipsRequest() async {
        let service = FakeCommentsService()
        // The pre-restore probe finds the comment already active: an earlier
        // attempt landed (its response was lost). Restore is non-idempotent, so
        // it must NOT be reissued; the probed status is the outcome and no
        // restore request goes out.
        service.fetchStatusResults = [.success(.approved)]
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: Never.self) {
            try await coordinator.perform(.restore, on: makeDetail(id: 1, status: .spam))
        }
        #expect(recorder.events == [.statusChanged(id: 1, to: .approved)])
        #expect(service.fetchStatusInvocations == [1])
        #expect(service.restoreInvocations.isEmpty)
    }

    @Test func restoreProbeStillInBinIssuesRestore() async {
        let service = FakeCommentsService()
        // The probe proves the comment is still in the bin, so the restore is
        // safe to issue; it lands back on its saved pre-trash status.
        service.fetchStatusResults = [.success(.trash)]
        service.setStatusResult = .success(makeDetail(id: 1, status: .approved))
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: Never.self) {
            try await coordinator.perform(.restore, on: makeDetail(id: 1, status: .trash))
        }
        #expect(recorder.events == [.statusChanged(id: 1, to: .approved)])
        #expect(service.restoreInvocations.map(\.from) == [.trash])
    }

    @Test func restoreUsesProbedBinNotStaleHeader() async {
        let service = FakeCommentsService()
        // The tap captured spam, but the comment was moved to trash meanwhile.
        // The restore must target the probed bin (untrash), not the stale
        // header (unspam), so the right restore hooks run.
        service.fetchStatusResults = [.success(.trash)]
        service.setStatusResult = .success(makeDetail(id: 1, status: .approved))
        let coordinator = CommentsModerationCoordinator(service: service)

        try? await coordinator.perform(.restore, on: makeDetail(id: 1, status: .spam))

        #expect(service.restoreInvocations.map(\.from) == [.trash])
    }

    @Test func restoreProbeFailureDoesNotIssueRestore() async {
        let service = FakeCommentsService()
        // The pre-restore probe fails, so the comment's state is unconfirmed.
        // Issuing the restore anyway could downgrade an already-restored
        // comment, so it must not go out: the action fails instead.
        service.fetchStatusResults = [.failure(FakeServiceError())]
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: (any Error).self) {
            try await coordinator.perform(.restore, on: makeDetail(id: 1, status: .trash))
        }
        #expect(recorder.events.isEmpty)
        #expect(service.restoreInvocations.isEmpty)
    }

    @Test func trashAlreadyTrashedIsSuccess() async {
        let service = FakeCommentsService()
        service.trashError = WpApiError.stub(code: .AlreadyTrashed)
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: Never.self) {
            try await coordinator.perform(.trash, on: makeDetail(id: 1, status: .approved))
        }
        #expect(recorder.events == [.statusChanged(id: 1, to: .trash)])
        #expect(service.fetchStatusInvocations.isEmpty)
    }

    @Test(arguments: [UInt32(500), 410, nil])
    func failedTrashConfirmedByStatusSucceeds(statusCode: UInt32?) async throws {
        let service = FakeCommentsService()
        service.trashError =
            if statusCode == 500 {
                WpApiError.stub(code: .CustomError("no_response_body"), statusCode: 500)
            } else {
                WpApiError.stub(statusCode: statusCode)
            }
        service.fetchStatusResults = [.success(.trash)]
        let tracker = SpyCommentsTracker()
        let coordinator = CommentsModerationCoordinator(service: service, tracker: tracker)
        let recorder = EventRecorder(coordinator)

        try await coordinator.perform(.trash, on: makeDetail(id: 1, status: .approved))

        #expect(service.trashInvocations == [1])
        #expect(service.deleteInvocations.isEmpty)
        #expect(service.setStatusInvocations.isEmpty)
        #expect(service.fetchStatusInvocations == [1])
        #expect(recorder.events == [.statusChanged(id: 1, to: .trash)])
        #expect(tracker.trackedEvents == [.trashed(commentID: 1, postID: 10)])
    }

    @Test func failedTrashBroadcastsDifferentStatusAndThrowsOriginalError() async {
        let service = FakeCommentsService()
        service.trashError = FakeServiceError()
        service.fetchStatusResults = [.success(.approved)]
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: FakeServiceError.self) {
            try await coordinator.perform(.trash, on: makeDetail(id: 1, status: .hold))
        }
        #expect(service.fetchStatusInvocations == [1])
        #expect(recorder.events == [.statusChanged(id: 1, to: .approved)])
    }

    @Test(arguments: [true, false])
    func failedTrashStatusReadThrowsOriginalError(missing: Bool) async {
        let service = FakeCommentsService()
        service.trashError = FakeServiceError()
        service.fetchStatusResults = [
            .failure(
                WpApiError.stub(
                    code: missing ? .CommentInvalidId : .CustomError("rest_no_route"),
                    statusCode: 404
                )
            )
        ]
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: FakeServiceError.self) {
            try await coordinator.perform(.trash, on: makeDetail(id: 1))
        }
        #expect(service.fetchStatusInvocations == [1])
        #expect(recorder.events == (missing ? [.deleted(id: 1)] : []))
    }

    @Test func trashRefusalNeverRetriesOrDeletes() async {
        let service = FakeCommentsService()
        service.trashError = WpApiError.stub(code: .TrashNotSupported, statusCode: 501)
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: CommentModerationError.trashNotSupported) {
            try await coordinator.perform(.trash, on: makeDetail(id: 1))
        }
        #expect(service.trashInvocations == [1])
        #expect(service.fetchStatusInvocations.isEmpty)
        #expect(service.setStatusInvocations.isEmpty)
        #expect(service.deleteInvocations.isEmpty)
        #expect(recorder.events.isEmpty)
    }

    @Test func notFoundOnDeleteIsSuccessWithDeletedEvent() async {
        let service = FakeCommentsService()
        service.deleteError = WpApiError.stub(code: .CommentInvalidId, statusCode: 404)
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: Never.self) {
            try await coordinator.perform(.delete, on: makeDetail(id: 1, status: .approved))
        }
        #expect(recorder.events == [.deleted(id: 1)])
    }

    @Test func notFoundOnNonDeleteThrowsWithDeletedEvent() async {
        let service = FakeCommentsService()
        service.setStatusResult = .failure(WpApiError.stub(code: .CommentInvalidId, statusCode: 404))
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: (any Error).self) {
            try await coordinator.perform(.approve, on: makeDetail(id: 1, status: .hold))
        }
        #expect(recorder.events == [.deleted(id: 1)])
    }

    @Test func trashMissingCommentSkipsStatusRead() async {
        let service = FakeCommentsService()
        service.trashError = WpApiError.stub(code: .CommentInvalidId)
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        await #expect(throws: WpApiError.self) {
            try await coordinator.perform(.trash, on: makeDetail(id: 1))
        }
        #expect(service.fetchStatusInvocations.isEmpty)
        #expect(recorder.events == [.deleted(id: 1)])
    }

    @Test(arguments: ["rest_no_route", "unknown", nil])
    func otherNotFoundErrorsKeepComment(code: String?) async {
        let service = FakeCommentsService()
        let error =
            code.map { WpApiError.stub(code: .CustomError($0), statusCode: 404) }
            ?? WpApiError.stub(statusCode: 404)
        service.setStatusResult = .failure(error)
        service.updateContentResult = .failure(error)
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let comment = makeDetail(id: 1, status: .hold)

        await #expect(throws: WpApiError.self) {
            try await coordinator.perform(.approve, on: comment)
        }
        await #expect(throws: WpApiError.self) {
            try await coordinator.editContent(on: comment, newContent: "edited")
        }
        #expect(recorder.events.isEmpty)
    }

    @Test func secondPerformWhileInFlightIsIgnored() async {
        let service = BlockingCommentsService()
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)

        async let first: CommentChangeEvent? = coordinator.perform(.approve, on: makeDetail(id: 1, status: .hold))
        await waitUntil { !service.setStatusInvocations.isEmpty }

        // A second action while the first is in flight returns without a request.
        try? await coordinator.perform(.spam, on: makeDetail(id: 1, status: .hold))
        #expect(service.setStatusInvocations.count == 1)

        service.resolveSetStatus(callIndex: 0, with: makeDetail(id: 1, status: .approved))
        _ = try? await first
        #expect(recorder.events == [.statusChanged(id: 1, to: .approved)])
    }

    @Test func waitForPendingMutationSuspendsUntilSettled() async {
        let service = BlockingCommentsService()
        let coordinator = CommentsModerationCoordinator(service: service)

        async let performed: CommentChangeEvent? = coordinator.perform(.approve, on: makeDetail(id: 1, status: .hold))
        await waitUntil { !service.setStatusInvocations.isEmpty }

        async let waiterResumed: Bool = {
            await coordinator.waitForPendingMutation(id: 1)
            return true
        }()

        // Let the waiter reach its suspension point; the mutation is still in
        // flight, so it must not have resumed yet.
        await Task.yield()
        #expect(coordinator.isMutating(id: 1))

        service.resolveSetStatus(callIndex: 0, with: makeDetail(id: 1, status: .approved))
        #expect(await waiterResumed)
        _ = try? await performed
        #expect(!coordinator.isMutating(id: 1))
    }

    @Test func mappedSuccessStillFiresAnalytics() async {
        let spy = SpyCommentsTracker()
        let service = FakeCommentsService()
        service.setStatusResult = .failure(WpApiError.stub(code: .CommentFailedEdit))
        service.fetchStatusResults = [.success(.approved)]
        let coordinator = CommentsModerationCoordinator(service: service, tracker: spy)

        try? await coordinator.perform(.approve, on: makeDetail(id: 1, status: .hold))

        // A mapped success fires the same analytics event as a plain success.
        #expect(spy.trackedEvents == [.approved(commentID: 1, postID: 10)])
    }

    // MARK: - Reply chain

    @Test func replyEmitsReplyCreatedWithLandedStatus() async throws {
        let service = FakeCommentsService()
        let reply = makeDetail(id: 99, status: .approved)
        service.createReplyResult = .success(reply)
        let spy = SpyCommentsTracker()
        let coordinator = CommentsModerationCoordinator(service: service, tracker: spy)
        let recorder = EventRecorder(coordinator)
        let parent = makeDetail(id: 1, status: .approved)

        let outcome = try await coordinator.reply(to: parent, content: "hi", approveParent: false)

        #expect(outcome.reply == .created(.approved))
        #expect(recorder.events == [.replyCreated(parentID: 1, reply: CommentListItem(detail: reply))])
        #expect(spy.trackedEvents == [.repliedTo(commentID: 1, postID: 10)])
        #expect(!coordinator.isMutating(id: 1))
    }

    @Test func replyWithApproveParentInvokesSetStatus() async throws {
        let service = FakeCommentsService()
        let reply = makeDetail(id: 99, status: .approved)
        service.createReplyResult = .success(reply)
        service.fetchStatusResults = [.success(.pending)]
        service.setStatusResult = .success(makeDetail(id: 1, status: .approved))
        let spy = SpyCommentsTracker()
        let coordinator = CommentsModerationCoordinator(service: service, tracker: spy)
        let recorder = EventRecorder(coordinator)
        let parent = makeDetail(id: 1, status: .hold)

        let outcome = try await coordinator.reply(to: parent, content: "hi", approveParent: true)

        #expect(outcome.reply == .created(.approved))
        #expect(outcome.parentApproval == .approved)
        // The approve's statusChanged lands first so loaded list tabs update
        // the parent row in place before replyCreated inserts the reply row.
        #expect(
            recorder.events == [
                .statusChanged(id: 1, to: .approved),
                .replyCreated(parentID: 1, reply: CommentListItem(detail: reply))
            ]
        )
        // Regression test: a naive nested `perform(.approve, on: parent)` call
        // would be dropped by the `isMutating` guard the chain itself holds,
        // so `setStatus` must actually run via `runModeration` directly.
        #expect(service.setStatusInvocations.map(\.status) == [.approved])
        #expect(spy.trackedEvents == [.repliedTo(commentID: 1, postID: 10), .approved(commentID: 1, postID: 10)])
    }

    @Test func replySkipsApprovalAndReportsDeletedParentWhenStatusReadConfirmsDeletion() async throws {
        let service = FakeCommentsService()
        let reply = makeDetail(id: 99, status: .approved)
        service.createReplyResult = .success(reply)
        service.fetchStatusResults = [.failure(WpApiError.stub(code: .CommentInvalidId, statusCode: 404))]
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let parent = makeDetail(id: 1, status: .hold)

        let outcome = try await coordinator.reply(to: parent, content: "hi", approveParent: true)

        #expect(service.createReplyInvocations.count == 1)
        #expect(service.fetchStatusInvocations == [parent.id])
        #expect(service.setStatusInvocations.isEmpty)
        #expect(outcome == ReplyOutcome(reply: .created(.approved), parentApproval: .skipped))
        #expect(
            recorder.events == [
                .deleted(id: parent.id), .replyCreated(parentID: parent.id, reply: CommentListItem(detail: reply))
            ]
        )
    }

    @Test func replyCreateFailureThrowsWithoutEventsOrApprove() async {
        let service = FakeCommentsService()
        service.createReplyResult = .failure(FakeServiceError())
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let parent = makeDetail(id: 1, status: .hold)

        await #expect(throws: (any Error).self) {
            try await coordinator.reply(to: parent, content: "hi", approveParent: true)
        }

        #expect(recorder.events.isEmpty)
        #expect(service.setStatusInvocations.isEmpty)
    }

    @Test func replyDuplicateContinuesChainAndApproves() async throws {
        let service = FakeCommentsService()
        // comment_duplicate: an earlier send already landed server-side.
        service.createReplyResult = .failure(WpApiError.stub(code: .CommentDuplicate))
        service.fetchStatusResults = [.success(.pending)]
        service.setStatusResult = .success(makeDetail(id: 1, status: .approved))
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let parent = makeDetail(id: 1, status: .hold)

        let outcome = try await coordinator.reply(to: parent, content: "hi", approveParent: true)

        #expect(outcome.reply == .duplicate)
        #expect(outcome.parentApproval == .approved)
        // No reply row came back, so only the parent approval is broadcast.
        #expect(recorder.events == [.statusChanged(id: 1, to: .approved)])
        #expect(service.setStatusInvocations.map(\.status) == [.approved])
    }

    @Test func replyReportsApprovalFailureAfterOneCreate() async throws {
        let service = FakeCommentsService()
        let reply = makeDetail(id: 99, status: .approved)
        service.createReplyResult = .success(reply)
        service.fetchStatusResults = [.success(.pending)]
        service.setStatusResult = .failure(FakeServiceError())
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let parent = makeDetail(id: 1, status: .hold)

        let outcome = try await coordinator.reply(to: parent, content: "hi", approveParent: true)

        #expect(service.createReplyInvocations.count == 1)
        #expect(outcome.parentApproval == .failed(permissionRefused: false))
        #expect(outcome.reply == .created(.approved))
        #expect(recorder.events == [.replyCreated(parentID: 1, reply: CommentListItem(detail: reply))])
    }

    @Test func toolbarActionDuringReplyChainIsDropped() async throws {
        let service = BlockingCommentsService()
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let parent = makeDetail(id: 1, status: .approved)

        async let replyOutcome = coordinator.reply(to: parent, content: "hi", approveParent: false)
        await waitUntil { !service.createReplyInvocations.isEmpty }

        // The reply chain holds the slot, so a toolbar action is dropped by the
        // isMutating guard: no request, no event.
        try? await coordinator.perform(.trash, on: parent)
        #expect(recorder.events.isEmpty)
        #expect(coordinator.isMutating(id: 1))

        let reply = makeDetail(id: 99, status: .approved)
        service.resolveCreateReply(callIndex: 0, with: reply)
        let outcome = try await replyOutcome

        #expect(outcome.reply == .created(.approved))
        #expect(recorder.events == [.replyCreated(parentID: 1, reply: CommentListItem(detail: reply))])
    }

    @Test func replyAwaitsPendingMutationOnParent() async throws {
        let service = BlockingCommentsService()
        service.createReplyResult = .success(makeDetail(id: 99, status: .approved))
        let coordinator = CommentsModerationCoordinator(service: service)
        let parent = makeDetail(id: 1, status: .approved)

        let approve = Task { try? await coordinator.perform(.approve, on: parent) }
        await waitUntil { !service.setStatusInvocations.isEmpty }

        async let replyOutcome = coordinator.reply(to: parent, content: "hi", approveParent: false)
        // The reply call is suspended in waitForPendingMutation; the approve
        // is still blocked on its continuation, so createReply must not have
        // fired yet.
        await Task.yield()
        #expect(service.createReplyInvocations.isEmpty)

        service.resolveSetStatus(callIndex: 0, with: makeDetail(id: 1, status: .approved))
        let outcome = try await replyOutcome
        _ = await approve.value

        #expect(outcome.reply == .created(.approved))
        #expect(service.createReplyInvocations.count == 1)
    }

    // MARK: - Edit content

    @Test func editContentEmitsContentChangedAndReturnsDetail() async throws {
        let service = FakeCommentsService()
        service.updateContentResult = .success(makeEditedDetail(id: 1, contentHTML: "<p>x</p>", contentRaw: "x"))
        let spy = SpyCommentsTracker()
        let coordinator = CommentsModerationCoordinator(service: service, tracker: spy)
        let recorder = EventRecorder(coordinator)
        let comment = makeDetail(id: 1, status: .approved)

        let detail = try await coordinator.editContent(on: comment, newContent: "x")

        #expect(detail.contentHTML == "<p>x</p>")
        #expect(detail.contentRaw == "x")
        #expect(recorder.events == [.contentChanged(id: 1, contentHTML: "<p>x</p>", contentRaw: "x")])
        #expect(spy.trackedEvents == [.edited(commentID: 1, postID: 10)])
        #expect(!coordinator.isMutating(id: 1))
    }

    @Test func editContentFailureThrowsWithoutEventOrReconcile() async {
        let service = FakeCommentsService()
        service.updateContentResult = .failure(FakeServiceError())
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let comment = makeDetail(id: 1, status: .approved)

        await #expect(throws: (any Error).self) {
            try await coordinator.editContent(on: comment, newContent: "x")
        }

        #expect(recorder.events.isEmpty)
        // No reconcile: a failed edit is last-writer-wins, not refetched.
        #expect(service.fetchStatusInvocations.isEmpty)
    }

    @Test func editContentNotFoundThrowsWithDeletedEvent() async {
        let service = FakeCommentsService()
        service.updateContentResult = .failure(WpApiError.stub(code: .CommentInvalidId, statusCode: 404))
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let comment = makeDetail(id: 1, status: .approved)

        await #expect(throws: (any Error).self) {
            try await coordinator.editContent(on: comment, newContent: "x")
        }

        #expect(recorder.events == [.deleted(id: 1)])
    }

    @Test func editContentEmitsStatusCorrectionWhenServerStatusDiffers() async throws {
        let service = FakeCommentsService()
        // A concurrent moderator (or plugin) marked the comment as spam while
        // the editor was open; the edit response carries that landed status.
        var edited = makeEditedDetail(id: 1, contentHTML: "<p>x</p>", contentRaw: "x")
        edited.status = .spam
        service.updateContentResult = .success(edited)
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let comment = makeDetail(id: 1, status: .approved)

        let detail = try await coordinator.editContent(on: comment, newContent: "x")

        #expect(detail.status == .spam)
        #expect(
            recorder.events == [
                .contentChanged(id: 1, contentHTML: "<p>x</p>", contentRaw: "x"),
                .statusChanged(id: 1, to: .spam)
            ]
        )
    }

    @Test func editContentEmitsOnlyContentChangedWhenServerStatusMatches() async throws {
        let service = FakeCommentsService()
        service.updateContentResult = .success(makeEditedDetail(id: 1, contentHTML: "<p>x</p>", contentRaw: "x"))
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let comment = makeDetail(id: 1, status: .approved)

        _ = try await coordinator.editContent(on: comment, newContent: "x")

        #expect(recorder.events == [.contentChanged(id: 1, contentHTML: "<p>x</p>", contentRaw: "x")])
    }

    @Test func editSerializesWithStatusMutations() async throws {
        let service = BlockingCommentsService()
        service.updateContentResult = .success(makeEditedDetail(id: 5, contentHTML: "<p>y</p>", contentRaw: "y"))
        let coordinator = CommentsModerationCoordinator(service: service)
        let comment = makeDetail(id: 5, status: .approved)

        let spam = Task { try? await coordinator.perform(.spam, on: comment) }
        await waitUntil { !service.setStatusInvocations.isEmpty }

        async let editOutcome = coordinator.editContent(on: comment, newContent: "y")
        await Task.yield()
        #expect(service.updateContentInvocations.isEmpty)

        service.resolveSetStatus(callIndex: 0, with: makeDetail(id: 5, status: .spam))
        let detail = try await editOutcome
        _ = await spam.value

        #expect(detail.contentHTML == "<p>y</p>")
        #expect(service.updateContentInvocations.count == 1)
    }

    // Regression test for the atomic-slot-claim fix: two callers awaiting the
    // SAME in-flight mutation must not both resume and claim the slot. Three
    // overlapping `editContent` calls on one comment expose this precisely,
    // because with only two calls the single-waiter case behaves identically
    // whether or not the claim is atomic.
    @Test func secondAndThirdEditsWaitForSlotClaimAtomically() async throws {
        let service = BlockingCommentsService()
        let coordinator = CommentsModerationCoordinator(service: service)
        let comment = makeDetail(id: 7, status: .approved)

        async let first = coordinator.editContent(on: comment, newContent: "one")
        await waitUntil { !service.updateContentInvocations.isEmpty }

        async let second = coordinator.editContent(on: comment, newContent: "two")
        async let third = coordinator.editContent(on: comment, newContent: "three")
        // Let both late callers reach their re-checking wait loop. Neither can
        // have claimed the slot yet, so the invocation count must still be 1.
        for _ in 0..<5 { await Task.yield() }
        #expect(service.updateContentInvocations.count == 1)

        service.resolveUpdateContent(
            callIndex: 0,
            with: makeEditedDetail(id: 7, contentHTML: "<p>one</p>", contentRaw: "one")
        )

        // Exactly one of the two waiters claims the slot next. Under the bug,
        // both would resume and claim, jumping straight to 3; the fix must
        // land on 2 and hold there until that second mutation settles.
        await waitUntil { service.updateContentInvocations.count >= 2 }
        for _ in 0..<5 { await Task.yield() }
        #expect(service.updateContentInvocations.count == 2)

        service.resolveUpdateContent(
            callIndex: 1,
            with: makeEditedDetail(id: 7, contentHTML: "<p>two</p>", contentRaw: "two")
        )

        await waitUntil { service.updateContentInvocations.count >= 3 }
        service.resolveUpdateContent(
            callIndex: 2,
            with: makeEditedDetail(id: 7, contentHTML: "<p>three</p>", contentRaw: "three")
        )

        let firstResult = try await first
        let secondResult = try await second
        let thirdResult = try await third

        #expect(
            Set([firstResult.contentHTML, secondResult.contentHTML, thirdResult.contentHTML]) == [
                "<p>one</p>", "<p>two</p>", "<p>three</p>"
            ]
        )
    }

    @Test func reentryFetchAwaitsReplyChain() async throws {
        let service = BlockingCommentsService()
        let coordinator = CommentsModerationCoordinator(service: service)
        let parent = makeDetail(id: 5, status: .approved)

        async let replyOutcome = coordinator.reply(to: parent, content: "hi", approveParent: false)
        await waitUntil { !service.createReplyInvocations.isEmpty }

        async let waiterResumed: Bool = {
            await coordinator.waitForPendingMutation(id: 5)
            return true
        }()

        // Let the waiter reach its suspension point; the chain is still in
        // flight, so it must not have resumed yet.
        await Task.yield()
        #expect(coordinator.isMutating(id: 5))

        service.resolveCreateReply(callIndex: 0, with: makeDetail(id: 99, status: .approved))
        #expect(await waiterResumed)
        #expect(!coordinator.isMutating(id: 5))
        _ = try await replyOutcome
    }
}
