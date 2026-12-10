import Combine
import Testing
import WordPressAPI
import WordPressAPIInternal
@testable import WordPressComments

@MainActor
struct CommentSwipeTests {
    @Test func actionsByStatusPermissionAndActivity() {
        typealias Row = (CommentListItem.Status, CommentModerationAction?, CommentModerationAction?)
        let rows: [Row] = [
            (.pending, .approve, .trash), (.approved, .unapprove, .trash),
            (.spam, .restore, nil), (.trash, .restore, nil), (.other("custom"), nil, nil)
        ]
        for (status, leading, trailing) in rows {
            for permission in [CommentModerationPermission.held, .notHeld, .unknown] {
                for inFlight in [false, true] {
                    let actions = CommentSwipeActions(status: status, permission: permission, inFlight: inFlight)
                    let enabled = permission == .held && !inFlight
                    #expect(actions.leading == (enabled ? leading : nil))
                    #expect(actions.trailing == (enabled ? trailing : nil))
                }
            }
        }
    }

    @MainActor
    private struct Lists {
        let service = FakeCommentsService()
        let notices = FakeNoticePresenter()
        let tracker = SpyCommentsTracker()
        let coordinator: CommentsModerationCoordinator
        let tab: CommentsListViewModel
        let all: CommentsListViewModel
        let search: CommentsSearchViewModel
        let row: CommentListItem

        init(status: CommentStatus = .hold, filter: CommentsListFilter = .pending) async {
            coordinator = CommentsModerationCoordinator(service: service, tracker: tracker)
            let events = coordinator.events.eraseToAnyPublisher()
            tab = CommentsListViewModel(filter: filter, service: service, changeEvents: events)
            all = CommentsListViewModel(filter: .all, service: service, changeEvents: events)
            search = CommentsSearchViewModel(service: service, changeEvents: events)
            row = makeItem(status: status, allowedMethods: moderatorMethods)
            let other = makeItem(id: 2, status: status, allowedMethods: moderatorMethods)
            let page = makePage(items: [row, other], hasNext: false)
            let activePage = filter == .trash ? makePage(items: [], hasNext: false) : page
            service.queuedResults = [.success(page), .success(activePage)]
            service.searchResults = [.success(activePage)]
            await tab.onAppear()
            await all.onAppear()
            await search.submit("hello")
        }

        func expectRowUntilBinResponse() {
            service.beforeBinResponse = { [weak tab, weak coordinator, row] in
                #expect(tab?.items.first == row)
                #expect(coordinator?.isMutating(id: row.id) == true)
            }
        }

        func swipe(_ action: CommentModerationAction, inSearch: Bool = false) async {
            let moderation = inSearch ? search.rowModeration : tab.rowModeration
            await moderation.perform(action, on: row, using: coordinator, noticePresenter: notices)
        }
    }

    @Test(arguments: [true, false], [true, false])
    func activeStatusChange(approve: Bool, inSearch: Bool) async {
        let lists = await Lists(status: approve ? .hold : .approved, filter: approve ? .pending : .approved)
        lists.service.fetchStatusResults = [.success(lists.row.status)]
        lists.service.setStatusResult = .success(makeDetail(status: approve ? .approved : .hold))
        await lists.swipe(approve ? .approve : .unapprove, inSearch: inSearch)

        let target: CommentListItem.Status = approve ? .approved : .pending
        #expect(lists.tab.items.map(\.id) == [2])
        #expect(lists.all.items.first?.status == target)
        #expect(lists.search.items.first?.status == target)
        #expect(lists.service.fetchStatusInvocations == [1])
        #expect(lists.service.setStatusInvocations.map(\.status) == [target])
        #expect(lists.service.fetchCommentInvocations.isEmpty)
        #expect(
            lists.tracker.trackedEvents == [
                approve ? .approved(commentID: 1, postID: 10) : .unapproved(commentID: 1, postID: 10)
            ]
        )
        #expect(lists.notices.presented.isEmpty)
    }

    @Test(arguments: [true, false])
    func staleRowReconcilesWithoutWriting(approve: Bool) async {
        let lists = await Lists(status: approve ? .hold : .approved, filter: approve ? .pending : .approved)
        lists.service.fetchStatusResults = [.success(approve ? .spam : .trash)]
        await lists.swipe(approve ? .approve : .unapprove)
        #expect(lists.service.setStatusInvocations.isEmpty)
        #expect(lists.tab.items.map(\.id) == [2])
        #expect(lists.all.items.map(\.id) == [2])
        #expect(lists.search.items.map(\.id) == [2])
        #expect(lists.tracker.trackedEvents.isEmpty)
        #expect(lists.notices.presented == [Strings.changedElsewhere])
    }

    @Test(arguments: [true, false], [true, false])
    func missingCommentAndOtherFailures(missing: Bool, onRead: Bool) async {
        let lists = await Lists()
        let error: WpApiError = missing ? .stub(code: .CommentInvalidId, statusCode: 403) : .stub(statusCode: 404)
        lists.service.fetchStatusResults = onRead ? [.failure(error)] : [.success(.pending)]
        lists.service.setStatusResult = .failure(error)
        await lists.swipe(.approve)
        #expect(lists.service.setStatusInvocations.isEmpty == onRead)
        let ids: [Int64] = missing ? [2] : [1, 2]
        #expect(lists.tab.items.map(\.id) == ids)
        #expect(lists.all.items.map(\.id) == ids)
        #expect(lists.search.items.map(\.id) == ids)
        #expect(lists.notices.presented == [Strings.moderationFailed])
    }

    @Test(arguments: [true, false], [true, false])
    func refusedWriteOnlyDisablesSwipedRowUntilReload(approve: Bool, inSearch: Bool) async throws {
        let lists = await Lists(status: approve ? .hold : .approved, filter: approve ? .pending : .approved)
        lists.service.fetchStatusResults = [.success(lists.row.status)]
        lists.service.setStatusResult = .failure(WpApiError.stub(statusCode: 403))
        await lists.swipe(approve ? .approve : .unapprove, inSearch: inSearch)
        #expect(lists.notices.presented == [Strings.moderationNotPermitted])
        #expect(lists.tab.permission(for: lists.row) == (inSearch ? .held : .notHeld))
        #expect(lists.search.permission(for: lists.row) == (inSearch ? .notHeld : .held))
        #expect(lists.all.permission(for: lists.row) == .held)
        #expect(lists.search.items.count == 2)
        try #require(lists.tab.items.count == 2)
        let other = lists.tab.items[1]
        #expect(lists.tab.permission(for: other) == .held && lists.search.permission(for: other) == .held)

        let page = makePage(items: [lists.row], hasNext: false)
        if inSearch {
            lists.service.searchResults = [.success(page)]
            await lists.search.refresh()
        } else {
            lists.service.queuedResults = [.success(page)]
            await lists.tab.refresh()
        }
        #expect(lists.search.permission(for: lists.row) == .held && lists.tab.permission(for: lists.row) == .held)
    }

    @Test(arguments: [true, false], [true, false])
    func failedWriteKeepsRow(approve: Bool, inSearch: Bool) async {
        let lists = await Lists(status: approve ? .hold : .approved, filter: approve ? .pending : .approved)
        lists.service.fetchStatusResults = [.success(lists.row.status)]
        lists.service.setStatusResult = .failure(FakeServiceError())
        await lists.swipe(approve ? .approve : .unapprove, inSearch: inSearch)
        #expect(lists.tab.items.first == lists.row && lists.search.items.first == lists.row)
        #expect(lists.search.permission(for: lists.row) == .held && lists.tab.permission(for: lists.row) == .held)
        #expect(lists.notices.presented == [Strings.moderationFailed])
    }

    enum TrashResult: CaseIterable { case success, disabled, confirmed, otherStatus, failedRead }

    @Test(arguments: TrashResult.allCases)
    func swipeTrash(result: TrashResult) async {
        let lists = await Lists(status: .approved, filter: .approved)
        switch result {
        case .success:
            break
        case .disabled:
            lists.service.trashError = WpApiError.stub(code: .TrashNotSupported, statusCode: 501)
        case .confirmed, .otherStatus, .failedRead:
            lists.service.trashError = WpApiError.stub(statusCode: 500)
            lists.service.fetchStatusResults = [
                result == .failedRead
                    ? .failure(FakeServiceError()) : .success(result == .confirmed ? .trash : .approved)
            ]
        }
        lists.expectRowUntilBinResponse()
        await lists.swipe(.trash)
        let succeeded = result == .success || result == .confirmed
        #expect(lists.service.trashInvocations == [1])
        #expect(lists.service.deleteInvocations.isEmpty && lists.service.setStatusInvocations.isEmpty)
        #expect(lists.tab.items.map(\.id) == (succeeded ? [2] : [1, 2]))
        let notices = succeeded ? [] : [result == .disabled ? Strings.trashNotSupported : Strings.moderationFailed]
        #expect(lists.notices.presented == notices)
        #expect(lists.tracker.trackedEvents == (succeeded ? [.trashed(commentID: 1, postID: 10)] : []))
    }

    @Test func restoreReloadsDestination() async {
        let lists = await Lists(status: .trash, filter: .trash)
        let approved = CommentsListViewModel(
            filter: .approved,
            service: lists.service,
            changeEvents: lists.coordinator.events.eraseToAnyPublisher()
        )
        lists.service.queuedResults = [.success(makePage(items: [], hasNext: false))]
        await approved.onAppear()
        let restored = makePage(items: [makeItem()], hasNext: false)
        lists.service.queuedResults = [.success(restored), .success(restored)]
        lists.service.fetchStatusResults = [.success(.trash)]
        lists.service.setStatusResult = .success(makeDetail())
        lists.expectRowUntilBinResponse()
        await lists.swipe(.restore)
        await waitUntil { approved.items.first?.id == 1 }
        #expect(approved.items.first?.status == .approved)
        #expect(lists.tab.items.map(\.id) == [2])
        #expect(lists.service.restoreInvocations.map(\.from) == [.trash])
        #expect(lists.tracker.trackedEvents.isEmpty && lists.notices.presented.isEmpty)
    }

    @Test(arguments: [true, false])
    func mutationsHoldIndependentSlots(writeSucceeds: Bool) async {
        let service = BlockingCommentsService()
        let coordinator = CommentsModerationCoordinator(service: service)
        let presenter = FakeNoticePresenter()
        let list = CommentsListViewModel(
            filter: .pending,
            service: service,
            changeEvents: coordinator.events.eraseToAnyPublisher()
        )
        let pending = makeItem(status: .hold, allowedMethods: moderatorMethods)
        async let load: Void = list.onAppear()
        await waitUntil { service.callCount == 1 }
        service.resolve(callIndex: 0, with: makePage(items: [pending], hasNext: false))
        await load
        service.blocksStatusRead = true
        async let swipe: Void = list.rowModeration.perform(
            .approve,
            on: pending,
            using: coordinator,
            noticePresenter: presenter
        )
        async let reply = coordinator.reply(to: makeDetail(id: 2), content: "reply", approveParent: false)
        async let edit = coordinator.editContent(on: makeDetail(id: 3), newContent: "edit")
        await waitUntil { service.statusReads == [pending.id] }
        #expect(coordinator.isMutating(id: pending.id))
        #expect(service.setStatusInvocations.isEmpty)
        service.resolveStatusRead(callIndex: 0, with: .pending)
        await waitUntil {
            service.setStatusInvocations.count == 1 && service.createReplyInvocations.count == 1
                && service.updateContentInvocations.count == 1
        }
        #expect(coordinator.inFlightIDs == [1, 2, 3])
        #expect(list.items.first == pending)
        await list.rowModeration.perform(.trash, on: pending, using: coordinator, noticePresenter: presenter)
        #expect(presenter.presented.isEmpty)
        if writeSucceeds {
            service.resolveSetStatus(callIndex: 0, with: makeDetail())
        } else {
            service.failSetStatus(callIndex: 0, with: FakeServiceError())
        }
        await swipe
        #expect(coordinator.inFlightIDs == [2, 3])
        #expect(list.items.isEmpty == writeSucceeds)
        if writeSucceeds {
            service.resolveCreateReply(callIndex: 0, with: makeDetail(id: 10))
        } else {
            service.failCreateReply(callIndex: 0, with: FakeServiceError())
        }
        _ = try? await reply
        #expect(coordinator.inFlightIDs == [3])
        if writeSucceeds {
            service.resolveUpdateContent(callIndex: 0, with: makeDetail(id: 3))
        } else {
            service.failUpdateContent(callIndex: 0, with: FakeServiceError())
        }
        _ = try? await edit
        #expect(coordinator.inFlightIDs.isEmpty)
    }
}
