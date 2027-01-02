import Foundation
import Testing
import WordPressAPI
@testable import WordPressComments

/// The detail screen's comment moderation permission: where it comes from and
/// what it shows.
@MainActor
struct CommentDetailPermissionTests {
    struct SourceCase: CustomTestStringConvertible, Sendable {
        let name: String
        let header: [String]?
        let hint: [String]?
        /// Nil for a screen opened without a row; `.some(nil)` for a row
        /// without a hint.
        let row: [String]??
        let isSiteModerator: Bool
        let showsToolbar: Bool

        var testDescription: String { name }
    }

    nonisolated static let sourceCases: [SourceCase] = [
        .init(
            name: "header beats hint",
            header: ["GET"],
            hint: moderatorMethods,
            row: .some(moderatorMethods),
            isSiteModerator: true,
            showsToolbar: false
        ),
        .init(
            name: "header grants over hint",
            header: moderatorMethods,
            hint: ["GET"],
            row: .some(["GET"]),
            isSiteModerator: false,
            showsToolbar: true
        ),
        .init(
            name: "hint beats row",
            header: nil,
            hint: ["GET"],
            row: .some(moderatorMethods),
            isSiteModerator: true,
            showsToolbar: false
        ),
        .init(
            name: "hint grants over row",
            header: nil,
            hint: moderatorMethods,
            row: .some(["GET"]),
            isSiteModerator: false,
            showsToolbar: true
        ),
        .init(
            name: "row beats site value",
            header: nil,
            hint: nil,
            row: .some(["GET"]),
            isSiteModerator: true,
            showsToolbar: false
        ),
        .init(
            name: "row grants over site value",
            header: nil,
            hint: nil,
            row: .some(moderatorMethods),
            isSiteModerator: false,
            showsToolbar: true
        ),
        .init(
            name: "unhinted row falls back to site moderator",
            header: nil,
            hint: nil,
            row: .some(nil),
            isSiteModerator: true,
            showsToolbar: true
        ),
        .init(
            name: "unhinted row falls back to not a site moderator",
            header: nil,
            hint: nil,
            row: .some(nil),
            isSiteModerator: false,
            showsToolbar: false
        ),
        .init(
            name: "no row falls back to site value",
            header: nil,
            hint: nil,
            row: nil,
            isSiteModerator: true,
            showsToolbar: true
        )
    ]

    @Test(arguments: sourceCases)
    func firstSourceWithAnAnswerWins(_ testCase: SourceCase) async {
        let service = FakeCommentsService()
        service.fetchCommentResult = .success(
            makeDetail(
                id: 1,
                status: .approved,
                editContext: testCase.isSiteModerator,
                allowedMethods: testCase.hint,
                allowHeader: testCase.header
            )
        )
        let seed = testCase.row.map { makeItem(id: 1, status: .approved, allowedMethods: $0) }
        let vm = makeVM(
            seed: seed,
            service: service,
            resolver: await makeResolvedSiteModerator(isSiteModerator: testCase.isSiteModerator)
        )

        await vm.onAppear()

        #expect(vm.showsToolbar == testCase.showsToolbar)
    }

    @Test func rowGrantingPermissionShowsToolbarBeforeFetch() async {
        let service = BlockingCommentsService()
        let vm = makeVM(
            seed: makeItem(id: 1, status: .hold, allowedMethods: moderatorMethods),
            service: service,
            resolver: await makeResolvedSiteModerator(isSiteModerator: false)
        )

        #expect(vm.toolbarModel == .pending)
        #expect(!vm.isToolbarEnabled)

        async let appear: Void = vm.onAppear()
        await waitUntil { !service.fetchCommentInvocations.isEmpty }
        #expect(vm.toolbarModel == .pending)
        service.resolveFetch(callIndex: 0, with: makeDetail(id: 1, status: .hold, allowHeader: moderatorMethods))
        await appear
        #expect(vm.isToolbarEnabled)
    }

    @Test func noRowShowsNoModerationActionsUntilFetch() async {
        let service = BlockingCommentsService()
        let vm = makeVM(
            seed: nil,
            service: service,
            resolver: await makeResolvedSiteModerator(isSiteModerator: true)
        )

        async let appear: Void = vm.onAppear()
        await waitUntil { !service.fetchCommentInvocations.isEmpty }
        #expect(vm.toolbarModel == .hidden)
        #expect(!vm.showsEdit)
        #expect(!vm.showsReply)

        service.resolveFetch(callIndex: 0, with: makeDetail(id: 1, status: .hold, editContext: true))
        await appear
        #expect(vm.toolbarModel == .pending)
        #expect(vm.showsEdit)
    }

    @Test func permissionWithoutSiteModeratorGetsStatusActionsButNoEdit() async {
        let service = FakeCommentsService()
        service.fetchCommentResult = .success(makeDetail(id: 1, status: .approved, allowHeader: moderatorMethods))
        service.numberOfRepliesResult = .success(2)
        let vm = makeVM(
            seed: makeItem(id: 1, status: .approved, allowedMethods: moderatorMethods),
            service: service,
            resolver: await makeResolvedSiteModerator(isSiteModerator: false)
        )

        // Before the fetch: no Edit, because only a site moderator gets edit
        // context.
        #expect(vm.toolbarModel == .approved)
        #expect(!vm.showsEdit)

        await vm.onAppear()

        #expect(service.fetchCommentInvocations.map(\.allowsEditContext) == [false])
        #expect(vm.toolbarModel == .approved)
        #expect(vm.toolbarModel.menuAction == .unapprove)
        #expect(vm.isToolbarEnabled)
        #expect(vm.showsReply)
        #expect(!vm.showsEdit)
        #expect(vm.loadedDetail?.authorEmail == nil)
        #expect(vm.loadedDetail?.authorIP == nil)
        // The reply count that feeds the Trash confirmation follows the
        // permission, not the site moderator value.
        #expect(vm.trashConfirmation == .withReplies)
    }

    @Test func siteModeratorKeepsEverything() async {
        let service = FakeCommentsService()
        service.fetchCommentResult = .success(
            makeDetail(id: 1, status: .approved, editContext: true, allowHeader: moderatorMethods)
        )
        service.numberOfRepliesResult = .success(0)
        let vm = makeVM(
            seed: makeItem(id: 1, status: .approved, allowedMethods: moderatorMethods),
            service: service,
            resolver: await makeResolvedSiteModerator(isSiteModerator: true)
        )

        #expect(vm.showsEdit)
        await vm.onAppear()

        #expect(service.fetchCommentInvocations.map(\.allowsEditContext) == [true])
        #expect(vm.toolbarModel == .approved)
        #expect(vm.toolbarModel.menuAction == .unapprove)
        #expect(vm.showsReply)
        #expect(vm.canEdit)
        #expect(vm.loadedDetail?.authorEmail == "author@example.com")
        #expect(vm.trashConfirmation == .none)
    }

    @Test func failedSiteModeratorLookupStillResolvesPermissionFromFetch() async {
        let capabilities = FakeCommentsCapabilities()
        capabilities.error = FakeServiceError()
        let service = FakeCommentsService()
        service.fetchCommentResult = .success(makeDetail(id: 1, status: .hold, allowHeader: moderatorMethods))
        let vm = makeVM(seed: nil, service: service, capabilities: capabilities)

        await vm.onAppear()

        #expect(service.fetchCommentInvocations.map(\.allowsEditContext) == [false])
        #expect(vm.toolbarModel == .pending)
        #expect(vm.isToolbarEnabled)
        #expect(!vm.showsEdit)
    }

    @Test func notHeldShowsReplyAndShareOnApprovedComment() async {
        let service = FakeCommentsService()
        service.fetchCommentResult = .success(makeDetail(id: 1, status: .approved, allowHeader: ["GET"]))
        let vm = makeVM(
            seed: makeItem(id: 1, status: .approved, allowedMethods: ["GET"]),
            service: service,
            resolver: await makeResolvedSiteModerator(isSiteModerator: false)
        )

        await vm.onAppear()

        #expect(vm.toolbarModel == .hidden)
        #expect(vm.toolbarModel.menuAction == nil)
        #expect(!vm.showsEdit)
        #expect(vm.shareLink == URL(string: "https://example.com/?p=10#comment-1"))
        #expect(vm.canReply)
        vm.replyTapped()
        #expect(vm.composer?.showsApproveNote == false)
        // No reply count without the permission.
        #expect(service.numberOfRepliesInvocations.isEmpty)
        #expect(vm.trashConfirmation == .generic)
    }

    @Test(arguments: [CommentStatus.hold, .spam, .trash, .custom("private")])
    func nonApprovedCommentNeedsPermissionForReply(status: CommentStatus) async {
        let service = FakeCommentsService()
        service.fetchCommentResult = .success(makeDetail(status: status, allowHeader: ["GET"]))
        let vm = makeVM(service: service)
        await vm.onAppear()

        #expect(!vm.showsReply)
        vm.replyTapped()
        #expect(vm.composer == nil)
    }

    @Test(arguments: [UInt32(401), 403, 500])
    func failedParentApprovalShowsOneNotice(statusCode: UInt32) async throws {
        let service = FakeCommentsService()
        service.fetchStatusResults = [.success(.pending)]
        service.createReplyResult = .success(makeDetail(id: 99))
        service.setStatusResult = .failure(WpApiError.stub(statusCode: statusCode))
        let notices = FakeNoticePresenter()
        let vm = await makeLoadedVM(
            coordinator: CommentsModerationCoordinator(service: service),
            noticePresenter: notices
        )
        vm.replyTapped()
        let composer = try #require(vm.composer)
        #expect(composer.showsApproveNote)
        composer.text = "hi"
        vm.composerClosed(await composer.send())

        #expect(service.createReplyInvocations.count == 1)
        #expect(notices.presented == ["Reply sent, but the comment couldn't be approved."])
        #expect(vm.showsToolbar == (statusCode == 500))
        #expect(vm.showsReply == (statusCode == 500))
    }

    @Test(arguments: [CommentListItem.Status.spam, .trash, .approved, nil])
    func skipApprovalUnlessParentIsStillPending(currentStatus: CommentListItem.Status?) async throws {
        let service = FakeCommentsService()
        service.createReplyResult = .success(makeDetail(id: 99))
        service.fetchStatusResults = [currentStatus.map { .success($0) } ?? .failure(FakeServiceError())]
        let coordinator = CommentsModerationCoordinator(service: service)
        let recorder = EventRecorder(coordinator)
        let notices = FakeNoticePresenter()
        let vm = await makeLoadedVM(
            coordinator: coordinator,
            noticePresenter: notices
        )
        vm.replyTapped()
        let composer = try #require(vm.composer)
        composer.text = "hi"
        vm.composerClosed(await composer.send())

        #expect(service.fetchStatusInvocations == [1])
        #expect(service.setStatusInvocations.isEmpty)
        #expect(!recorder.events.contains(.deleted(id: 1)))
        #expect(vm.header?.status == (currentStatus ?? .pending))
        #expect(notices.presented == ["Reply sent."])
    }

    @Test func fetchOverridesRowWithoutCorrectingTheList() async {
        let service = FakeCommentsService()
        service.fetchCommentResult = .success(makeDetail(id: 1, status: .approved, allowHeader: ["GET"]))
        let coordinator = CommentsModerationCoordinator(service: FakeCommentsService())
        var events: [CommentChangeEvent] = []
        let subscription = coordinator.events.sink { events.append($0) }
        defer { subscription.cancel() }
        let vm = makeVM(
            seed: makeItem(id: 1, status: .approved, allowedMethods: moderatorMethods),
            service: service,
            resolver: await makeResolvedSiteModerator(isSiteModerator: true),
            coordinator: coordinator
        )
        #expect(vm.showsToolbar)

        await vm.onAppear()

        #expect(!vm.showsToolbar)
        #expect(events.isEmpty)
    }

    @Test(arguments: [UInt32(401), 403])
    func refusedActionShowsPermissionNoticeAndRemovesToolbar(statusCode: UInt32) async {
        let coordinatorService = FakeCommentsService()
        coordinatorService.setStatusResult = .failure(WpApiError.stub(code: .CannotEdit, statusCode: statusCode))
        let coordinator = CommentsModerationCoordinator(service: coordinatorService)
        let notices = FakeNoticePresenter()
        let vm = await makeLoadedVM(status: .approved, coordinator: coordinator, noticePresenter: notices)
        #expect(vm.showsToolbar)
        #expect(vm.showsEdit)

        vm.perform(.spam)
        await waitUntil { vm.pendingAction == nil }

        #expect(notices.presented == ["You don't have permission to do that."])
        #expect(!vm.showsToolbar)
        #expect(vm.toolbarModel.menuAction == nil)
        #expect(!vm.showsEdit)
        #expect(vm.canReply)
        #expect(vm.shareLink != nil)
    }

    @Test func refusedTrashShowsPermissionNoticeAfterStatusProbe() async {
        let coordinatorService = FakeCommentsService()
        coordinatorService.trashError = WpApiError.stub(code: .CannotDelete, statusCode: 403)
        coordinatorService.fetchStatusResults = [.success(.approved)]
        let coordinator = CommentsModerationCoordinator(service: coordinatorService)
        let notices = FakeNoticePresenter()
        let vm = await makeLoadedVM(status: .approved, coordinator: coordinator, noticePresenter: notices)

        vm.perform(.trash)
        await waitUntil { vm.pendingAction == nil }

        #expect(notices.presented == ["You don't have permission to do that."])
        #expect(!vm.showsToolbar)
    }

    @Test func otherFailuresKeepGenericNoticeAndToolbar() async {
        let coordinatorService = FakeCommentsService()
        coordinatorService.setStatusResult = .failure(WpApiError.stub(statusCode: 500))
        let coordinator = CommentsModerationCoordinator(service: coordinatorService)
        let notices = FakeNoticePresenter()
        let vm = await makeLoadedVM(status: .approved, coordinator: coordinator, noticePresenter: notices)

        vm.perform(.spam)
        await waitUntil { vm.pendingAction == nil }

        #expect(notices.presented == ["That action couldn't be completed. Please try again."])
        #expect(vm.showsToolbar)
    }
}
