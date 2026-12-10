import Testing
import WordPressAPIInternal
@testable import WordPressComments

@MainActor
struct CommentDetailSiteContextTests {
    @Test func deliversEveryConfirmedMutationChangeOnce() async throws {
        let service = FakeCommentsService()
        let context = makeDetailContext(service: service)
        var changes: [CommentDetailChange] = []
        let onChange: @MainActor (CommentDetailChange) -> Void = { changes.append($0) }
        let comment = makeDetail(id: 1)
        service.setStatusResult = .success(makeDetail(id: 1, status: .hold))
        try await context.coordinator.perform(.unapprove, on: comment, onChange: onChange)
        try await context.coordinator.perform(.delete, on: comment, onChange: onChange)
        service.createReplyResult = .success(makeDetail(id: 3))
        _ = try await context.coordinator.reply(to: comment, content: "Reply", approveParent: false, onChange: onChange)
        service.updateContentResult = .success(makeEditedDetail(contentHTML: "Updated", contentRaw: "Updated"))
        _ = try await context.coordinator.editContent(on: comment, newContent: "Updated", onChange: onChange)
        #expect(changes == [.statusChanged(to: .pending), .deleted, .replyCreated, .contentChanged])
    }

    @Test func failedWriteOnlyDeliversConfirmedState() async {
        let service = FakeCommentsService()
        let context = makeDetailContext(service: service)
        var changes: [CommentDetailChange] = []
        let onChange: @MainActor (CommentDetailChange) -> Void = { changes.append($0) }
        let comment = makeDetail()
        service.setStatusResult = .failure(FakeServiceError())
        _ = try? await context.coordinator.perform(.approve, on: comment, onChange: onChange)
        #expect(changes.isEmpty)
        service.setStatusResult = .failure(WpApiError.stub(code: .CommentFailedEdit))
        service.fetchStatusResults = [.success(.pending)]
        _ = try? await context.coordinator.perform(.approve, on: comment, onChange: onChange)
        #expect(changes == [.statusChanged(to: .pending)])
        service.trashError = WpApiError.stub(code: .AlreadyTrashed, statusCode: 410)
        _ = try? await context.coordinator.perform(.trash, on: comment, onChange: onChange)
        #expect(changes == [.statusChanged(to: .pending), .statusChanged(to: .trash)])
        service.deleteError = WpApiError.stub(code: .CommentInvalidId, statusCode: 404)
        _ = try? await context.coordinator.perform(.delete, on: comment, onChange: onChange)
        #expect(changes == [.statusChanged(to: .pending), .statusChanged(to: .trash), .deleted])
    }

    @Test func seedlessDetailLoadsAndWebActionIsOptional() async {
        let service = FakeCommentsService()
        service.fetchCommentResult = .success(makeDetail(id: 42))
        let context = makeDetailContext(service: service)
        let detail = context.makeViewModel(id: 42, seed: nil)
        await detail.onAppear()
        #expect(detail.loadedDetail?.id == 42)
        service.fetchCommentResult = .failure(FakeServiceError())
        await detail.retry()
        #expect(detail.content == .failed)
        #expect(detail.viewOnWeb == nil)
        var opened = false
        let failed = context.makeViewModel(id: 43, seed: nil, viewOnWeb: { opened = true })
        await failed.onAppear()
        #expect(failed.content == .failed)
        failed.viewOnWeb?()
        #expect(opened)
    }

    @Test func composerRetainsOriginatingHandlerForReplyAndEdit() async {
        let service = FakeCommentsService()
        let coordinator = CommentsModerationCoordinator(service: service)
        var changes: [CommentDetailChange] = []
        let onChange: @MainActor (CommentDetailChange) -> Void = { changes.append($0) }
        service.createReplyResult = .success(makeDetail(id: 2))
        let reply = CommentComposerViewModel(
            mode: .reply(parent: makeDetail(), approveParent: false),
            coordinator: coordinator,
            draftStore: FakeCommentDraftStore(),
            onChange: onChange
        )
        reply.text = "A reply"
        _ = await reply.send()
        service.updateContentResult = .success(makeEditedDetail(contentHTML: "Changed", contentRaw: "Changed"))
        let edit = CommentComposerViewModel(
            mode: .edit(comment: makeDetail(editContext: true)),
            coordinator: coordinator,
            draftStore: FakeCommentDraftStore(),
            onChange: onChange
        )
        edit.text = "Changed"
        _ = await edit.send()
        #expect(changes == [.replyCreated, .contentChanged])
    }

    @Test func reopenedDetailWaitsForSharedRestore() async throws {
        let service = BlockingCommentsService()
        service.blocksStatusRead = true
        let coordinator = CommentsModerationCoordinator(service: service)
        let context = CommentDetailContext(
            service: service,
            capabilities: FakeCommentsCapabilities(),
            coordinator: coordinator,
            draftStore: FakeCommentDraftStore(),
            titleResolver: makeResolver(),
            tracker: nil,
            noticePresenter: FakeNoticePresenter(),
            makeContentRenderer: { FakeContentRenderer() },
            openURL: { _ in }
        )
        var changes: [CommentDetailChange] = []
        var otherChanges: [CommentDetailChange] = []
        let mutation = Task {
            try await coordinator.perform(.restore, on: makeDetail(status: .trash), onChange: { changes.append($0) })
        }
        await waitUntil { service.statusReads.count == 1 }
        service.resolveStatusRead(callIndex: 0, with: .trash)
        await waitUntil { service.restoreInvocations.count == 1 }
        let reopened = context.makeViewModel(id: 1, seed: nil, onChange: { otherChanges.append($0) })
        let load = Task { await reopened.onAppear() }
        await Task.yield()
        #expect(!reopened.isToolbarEnabled)
        reopened.perform(.restore)
        #expect(service.restoreInvocations.count == 1)
        service.resolveRestore(callIndex: 0, with: makeDetail())
        _ = try await mutation.value
        await waitUntil { service.fetchCommentInvocations.count == 1 }
        service.resolveFetch(callIndex: 0, with: makeDetail())
        await load.value
        #expect(service.restoreInvocations.count == 1)
        #expect(reopened.loadedDetail?.status == .approved)
        #expect(changes == [.statusChanged(to: .approved)])
        #expect(otherChanges.isEmpty)
    }
}
