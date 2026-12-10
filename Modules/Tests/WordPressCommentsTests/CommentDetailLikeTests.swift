import Testing
import WordPressAPI
@testable import WordPressComments

@MainActor
struct CommentDetailLikeTests {
    private let likes = FakeCommentLikeService()
    private let notice = FakeNoticePresenter()
    private let tracker = SpyCommentsTracker()
    private let service = FakeCommentsService()

    private func detail(status: CommentStatus = .approved, hasService: Bool = true) async -> CommentDetailViewModel {
        service.fetchCommentResult = .success(makeDetail(status: status))
        let vm = makeVM(
            service: service,
            likeService: hasService ? likes : nil,
            tracker: tracker,
            noticePresenter: notice
        )
        await vm.onAppear()
        return vm
    }

    private func loaded(liked: Bool) async -> CommentDetailViewModel {
        let vm = await detail()
        #expect(vm.showsLike && !vm.canLike && !vm.isLiked)
        await waitUntil { likes.calls == [.read] }
        likes.finish(0, with: .success(liked))
        await waitUntil { vm.canLike }
        #expect(vm.canLike && vm.isLiked == liked)
        return vm
    }

    @Test(arguments: [CommentStatus.approved, .hold, .spam, .trash])
    func noServiceHidesLike(_ status: CommentStatus) async {
        let vm = await detail(status: status, hasService: false)
        #expect(!vm.showsLike)
    }

    @Test(arguments: [CommentStatus.hold, .spam, .trash])
    func onlyApprovedCommentsReadLikeState(_ status: CommentStatus) async {
        let vm = await detail(status: status)
        #expect(!vm.showsLike)
        #expect(likes.calls.isEmpty)
    }

    @Test func failedReadHidesLikeUntilReload() async {
        let vm = await detail()
        await waitUntil { likes.calls == [.read] }
        likes.finish(0, with: .failure(FakeServiceError()))
        await waitUntil { !vm.showsLike }
        #expect(!vm.showsLike && notice.presented.isEmpty)
        await vm.retry()
        await waitUntil { likes.calls.count == 2 }
        likes.finish(1, with: .success(true))
        await waitUntil { vm.canLike }
        #expect(vm.isLiked)
    }

    @Test(arguments: [false, true])
    func toggleIgnoresDoubleTapAndTracksOnlyAfterConfirmation(initial: Bool) async {
        let vm = await loaded(liked: initial)
        vm.toggleLike()
        #expect(vm.isLiked == !initial && vm.canLike)
        vm.toggleLike()
        #expect(vm.isLiked == !initial)
        await waitUntil { likes.calls.count == 2 }
        #expect(likes.calls == [.read, initial ? .unlike : .like])
        #expect(likes.commentIDs == [1, 1])
        #expect(tracker.trackedEvents == [.detailViewed(commentID: 1, postID: 10)])
        likes.finish(1, with: .success(!initial))
        await waitUntil { tracker.trackedEvents.count == 2 }
        #expect(
            tracker.trackedEvents.last
                == (initial ? .unliked(commentID: 1, postID: 10) : .liked(commentID: 1, postID: 10))
        )
        #expect(vm.isLiked == !initial && notice.presented.isEmpty)
        #expect(vm.confirmedLikes == (initial ? 0 : 1))
    }

    @Test func nonModeratorCanLikeAnApprovedComment() async {
        let resolver = await makeResolvedSiteModerator(isSiteModerator: false)
        service.fetchCommentResult = .success(makeDetail(allowedMethods: ["GET"]))
        let vm = makeVM(service: service, likeService: likes, resolver: resolver)
        await vm.onAppear()
        await waitUntil { likes.calls == [.read] }
        likes.finish(0, with: .success(false))
        await waitUntil { vm.canLike }
        #expect(!vm.showsToolbar && vm.canLike)
        vm.toggleLike()
        await waitUntil { likes.calls == [.read, .like] }
        likes.finish(1, with: .success(true))
        await waitUntil { vm.confirmedLikes == 1 }
        #expect(vm.isLiked)
    }

    @Test func approvingStartsAReadAndEditingDoesNotRepeatIt() async throws {
        let coordinator = CommentsModerationCoordinator(service: service)
        service.fetchCommentResult = .success(makeDetail(status: .hold))
        service.setStatusResult = .success(makeDetail(status: .approved))
        let vm = makeVM(service: service, likeService: likes, coordinator: coordinator)
        await vm.onAppear()
        vm.perform(.approve)
        await waitUntil { likes.calls == [.read] }
        likes.finish(0, with: .success(true))
        await waitUntil { vm.canLike }
        service.updateContentResult = .success(makeEditedDetail(contentHTML: "<p>Updated</p>", contentRaw: "Updated"))
        let loaded = try #require(vm.loadedDetail)
        _ = try await coordinator.editContent(on: loaded, newContent: "Updated")
        #expect(vm.loadedDetail?.contentRaw == "Updated")
        #expect(vm.canLike && vm.isLiked && likes.calls == [.read])
    }

    @Test func refusedLikeShowsReturnedStateAndNotice() async {
        let vm = await loaded(liked: false)
        vm.toggleLike()
        await waitUntil { likes.calls.count == 2 }
        likes.finish(1, with: .success(false))
        await waitUntil { !notice.presented.isEmpty }
        #expect(notice.presented == [Strings.moderationFailed])
        #expect(vm.canLike && !vm.isLiked && vm.confirmedLikes == 0)
        #expect(tracker.trackedEvents.count == 1 && likes.calls.count == 2)
    }

    @Test(arguments: [false, true])
    func thrownWriteRevertsThenReadsOnce(readSucceeds: Bool) async {
        let vm = await loaded(liked: false)
        vm.toggleLike()
        await waitUntil { likes.calls.count == 2 }
        likes.loseWriteResponse(1)
        await waitUntil { likes.calls.count == 3 }
        #expect(notice.presented == [Strings.moderationFailed])
        #expect(!vm.isLiked && vm.canLike)
        #expect(likes.calls == [.read, .like, .read])
        #expect(likes.serverLikesComment)
        likes.finish(2, with: readSucceeds ? .success(likes.serverLikesComment) : .failure(FakeServiceError()))
        if readSucceeds { await waitUntil { vm.isLiked } }
        #expect(vm.canLike && vm.isLiked == readSucceeds)
        #expect(tracker.trackedEvents.count == 1 && vm.confirmedLikes == 0)
    }

    @Test func laterTapSupersedesQuietRead() async {
        let vm = await loaded(liked: false)
        vm.toggleLike()
        await waitUntil { likes.calls.count == 2 }
        likes.finish(1, with: .failure(FakeServiceError()))
        await waitUntil { likes.calls.count == 3 }
        vm.toggleLike()
        await waitUntil { likes.calls.count == 4 }
        likes.finish(2, with: .success(false))
        likes.finish(3, with: .success(true))
        await waitUntil { vm.confirmedLikes == 1 }
        #expect(vm.isLiked && tracker.trackedEvents.count == 2)
    }

    @Test func approvedSeedWaitsForFetchedApproval() async {
        let delayed = BlockingCommentsService()
        let vm = makeVM(seed: makeItem(id: 1, status: .approved), service: delayed, likeService: likes)
        #expect(vm.showsLike && !vm.canLike)
        let load = Task { await vm.onAppear() }
        await waitUntil { likes.calls == [.read] && delayed.fetchCommentInvocations.count == 1 }
        likes.finish(0, with: .success(true))
        await Task.yield()
        #expect(vm.showsLike && !vm.canLike && !vm.isLiked)
        vm.toggleLike()
        delayed.resolveFetch(callIndex: 0, with: makeDetail(status: .hold))
        await load.value
        #expect(!vm.showsLike && likes.calls == [.read])
    }

    @Test(arguments: [CommentListItem.Status.pending, .spam, .trash])
    func approvalReadsAgainAndIgnoresStaleRead(_ newStatus: CommentListItem.Status) async {
        let coordinator = CommentsModerationCoordinator(service: service)
        service.fetchCommentResult = .success(makeDetail(status: .hold))
        let vm = makeVM(service: service, likeService: likes, coordinator: coordinator)
        await vm.onAppear()
        coordinator.noteExternalStatus(id: 1, to: .approved)
        #expect(vm.showsLike && !vm.canLike)
        await waitUntil { likes.calls.count == 1 }
        coordinator.noteExternalStatus(id: 1, to: newStatus)
        #expect(!vm.showsLike)
        coordinator.noteExternalStatus(id: 1, to: .approved)
        await waitUntil { likes.calls.count == 2 }
        likes.finish(1, with: .success(false))
        await waitUntil { vm.canLike }
        likes.finish(0, with: .success(true))
        await Task.yield()
        #expect(vm.canLike && !vm.isLiked)
    }

    @Test func moderationAndLikeCanOverlap() async {
        let delayed = BlockingCommentsService()
        let coordinator = CommentsModerationCoordinator(service: delayed)
        service.fetchCommentResult = .success(makeDetail())
        let vm = makeVM(service: service, likeService: likes, coordinator: coordinator, tracker: tracker)
        await vm.onAppear()
        await waitUntil { likes.calls.count == 1 }
        likes.finish(0, with: .success(false))
        await waitUntil { vm.canLike }
        vm.perform(.unapprove)
        await waitUntil { delayed.setStatusInvocations.count == 1 }
        vm.toggleLike()
        await waitUntil { likes.calls.count == 2 }
        #expect(vm.isLiked && vm.pendingAction == .unapprove)
        delayed.resolveSetStatus(callIndex: 0, with: makeDetail(status: .hold))
        await waitUntil { !vm.showsLike }
        likes.finish(1, with: .success(true))
        await waitUntil { tracker.trackedEvents.count == 2 }
        #expect(!vm.showsLike && !vm.isLiked && vm.confirmedLikes == 0)
    }

    @Test func failureNoticeOutlivesDetail() async {
        var vm: CommentDetailViewModel? = await loaded(liked: false)
        vm?.toggleLike()
        vm = nil
        await waitUntil { likes.calls.count == 2 }
        likes.finish(1, with: .failure(FakeServiceError()))
        await waitUntil { likes.calls.count == 3 }
        likes.finish(2, with: .success(false))
        #expect(notice.presented == [Strings.moderationFailed])
    }
}
