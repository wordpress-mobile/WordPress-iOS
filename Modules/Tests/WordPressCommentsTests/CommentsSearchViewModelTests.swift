import Combine
import Testing
import WordPressAPI
import WordPressAPIInternal
@testable import WordPressComments

@MainActor
struct CommentsSearchViewModelTests {
    @Test(arguments: ["  abc\n", "a", "0", " A  B "])
    func submitsTrimmedQueries(text: String) async {
        let service = FakeCommentsService()
        service.searchResults = [.success(makePage(items: [], hasNext: false))]
        let model = CommentsSearchViewModel(service: service)
        #expect(model.state == .prompt)
        await model.submit(text)
        #expect(service.searchRequests.first?.query == text.trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(model.state == .loaded)
        #expect(model.items.isEmpty)
        #expect(!model.canLoadMore)
    }

    @Test func emptySubmissionsAreIgnoredAndExplicitResubmissionReloads() async {
        let service = FakeCommentsService()
        service.searchResults = [
            .success(makePage(items: [makeItem(id: 1)], hasNext: true)),
            .success(makePage(items: [makeItem(id: 2)], hasNext: false))
        ]
        let model = CommentsSearchViewModel(service: service)
        await model.refresh()
        await model.retry()
        await model.loadMore()
        await model.submit(" \n")
        #expect(service.searchRequests.isEmpty)
        await model.submit("abc")
        #expect(model.items.map(\.id) == [1])
        #expect(model.canLoadMore)
        await model.submit(" ")
        #expect(service.searchRequests.count == 1)
        #expect(model.items.map(\.id) == [1])
        await model.submit("abc")
        #expect(model.items.map(\.id) == [2])
        #expect(service.searchRequests.map(\.query) == ["abc", "abc"])
    }

    @Test func duplicateInFlightSubmissionIsSuppressed() async {
        let service = BlockingCommentsService()
        let model = CommentsSearchViewModel(service: service)
        async let first: Void = model.submit("abc")
        await waitUntil { service.searchRequests.count == 1 }
        #expect(model.state == .loading)
        await model.submit(" abc ")
        #expect(service.searchRequests.count == 1)
        service.resolveSearch(callIndex: 0, with: .success(makePage(items: [makeItem(id: 1)], hasNext: false)))
        await first
        #expect(model.submittedQuery == "abc")
        #expect(model.items.map(\.id) == [1])
    }

    @Test(arguments: [false, true])
    func oldCompletionCannotChangeNewSubmission(fails: Bool) async {
        let service = BlockingCommentsService()
        let model = CommentsSearchViewModel(service: service)
        async let old: Void = model.submit("old")
        await waitUntil { service.searchRequests.count == 1 }
        async let new: Void = model.submit("new")
        await waitUntil { service.searchRequests.count == 2 }
        service.resolveSearch(callIndex: 1, with: .failure(FakeServiceError()))
        await new
        service.resolveSearch(
            callIndex: 0,
            with: fails ? .failure(FakeServiceError()) : .success(makePage(items: [makeItem(id: 1)], hasNext: true))
        )
        await old
        #expect(model.state == .failed)
        #expect(model.items.isEmpty)
        #expect(model.submittedQuery == "new")
        #expect(!model.canLoadMore)
    }

    @Test(arguments: [false, true])
    func cancelInvalidatesLateCompletion(fails: Bool) async {
        let service = BlockingCommentsService()
        let model = CommentsSearchViewModel(service: service)
        async let first: Void = model.submit("abc")
        await waitUntil { service.searchRequests.count == 1 }
        model.cancel()
        service.resolveSearch(
            callIndex: 0,
            with: fails ? .failure(FakeServiceError()) : .success(makePage(items: [makeItem(id: 1)], hasNext: true))
        )
        await first
        #expect(model.submittedQuery == nil)
        #expect(model.state == .prompt)
        #expect(model.items.isEmpty)
        #expect(!model.canLoadMore)
    }

    @Test func paginationDeduplicatesAndRetainsSubmittedQueryAndContinuation() async {
        let service = FakeCommentsService()
        let token = CommentsPageToken(params: .init(page: 7, perPage: 3, search: "abc", order: .desc, status: .all))
        service.searchResults = [
            .success(CommentsPage(items: [makeItem(id: 1), makeItem(id: 1)], nextPage: token)),
            .failure(FakeServiceError()),
            .success(makePage(items: [makeItem(id: 1), makeItem(id: 2), makeItem(id: 2)], hasNext: false))
        ]
        let model = CommentsSearchViewModel(service: service)
        await model.submit("abc")
        await model.loadMore()
        #expect(model.loadMoreFailed)
        #expect(model.items.map(\.id) == [1])
        await model.loadMore()
        #expect(service.searchRequests.count == 2)
        await model.retry()
        #expect(service.searchRequests.map(\.query) == ["abc", "abc", "abc"])
        #expect(service.searchRequests[1].nextPage == token)
        #expect(service.searchRequests[2].nextPage == token)
        #expect(model.items.map(\.id) == [1, 2])
        #expect(!model.canLoadMore)
        await model.loadMore()
        #expect(service.searchRequests.count == 3)
    }

    @Test(arguments: [false, true])
    func canceledPaginationRemainsRetryable(wrappedError: Bool) async {
        let service = BlockingCommentsService()
        let model = CommentsSearchViewModel(service: service)
        async let first: Void = model.submit("abc")
        await waitUntil { service.searchRequests.count == 1 }
        service.resolveSearch(callIndex: 0, with: .success(makePage(items: [makeItem(id: 1)], hasNext: true)))
        await first
        let token = model.nextPage

        let more = Task { await model.loadMore() }
        await waitUntil { service.searchRequests.count == 2 }
        more.cancel()
        service.resolveSearch(
            callIndex: 1,
            with: .failure(wrappedError ? FakeServiceError() : CancellationError())
        )
        await more.value
        #expect(model.items.map(\.id) == [1])
        #expect(!model.isLoadingMore)
        #expect(!model.loadMoreFailed)
        #expect(model.canLoadMore)
        #expect(model.nextPage == token)

        async let retry: Void = model.loadMore()
        await waitUntil { service.searchRequests.count == 3 }
        #expect(service.searchRequests[2].nextPage == token)
        service.resolveSearch(callIndex: 2, with: .success(makePage(items: [makeItem(id: 2)], hasNext: false)))
        await retry
        #expect(model.items.map(\.id) == [1, 2])
        #expect(!model.canLoadMore)
    }

    @Test func firstPageRetryAndResubmitUseSubmittedAndDraftQueriesRespectively() async {
        let service = FakeCommentsService()
        service.searchResults = [
            .failure(FakeServiceError()), .failure(FakeServiceError()), .success(makePage(items: [], hasNext: false))
        ]
        let model = CommentsSearchViewModel(service: service)
        await model.submit("abc")
        await model.retry()
        #expect(model.state == .failed)
        await model.submit("xyz")
        #expect(service.searchRequests.map(\.query) == ["abc", "abc", "xyz"])
        #expect(model.state == .loaded)
    }

    @Test(arguments: [false, true])
    func refreshInvalidatesPaginationAndRetainsRowsOnFailure(fails: Bool) async {
        let service = BlockingCommentsService()
        let model = CommentsSearchViewModel(service: service)
        async let first: Void = model.submit("abc")
        await waitUntil { service.searchRequests.count == 1 }
        service.resolveSearch(callIndex: 0, with: .success(makePage(items: [makeItem(id: 1)], hasNext: true)))
        await first
        async let more: Void = model.loadMore()
        await waitUntil { service.searchRequests.count == 2 }
        await model.loadMore()
        #expect(service.searchRequests.count == 2)
        async let refresh: Void = model.refresh()
        await waitUntil { service.searchRequests.count == 3 }
        #expect(model.items.map(\.id) == [1])
        #expect(model.state == .refreshing)
        service.resolveSearch(
            callIndex: 1,
            with: fails ? .failure(FakeServiceError()) : .success(makePage(items: [makeItem(id: 2)], hasNext: true))
        )
        await more
        #expect(model.state == .refreshing)
        #expect(!model.isLoadingMore)
        #expect(!model.loadMoreFailed)
        #expect(model.items.map(\.id) == [1])
        service.resolveSearch(callIndex: 2, with: .failure(FakeServiceError()))
        await refresh
        #expect(model.state == .refreshFailed)
        #expect(model.items.map(\.id) == [1])
        await model.loadMore()
        #expect(service.searchRequests.count == 3)
        async let retry: Void = model.retry()
        await waitUntil { service.searchRequests.count == 4 }
        service.resolveSearch(callIndex: 3, with: .success(makePage(items: [makeItem(id: 3)], hasNext: false)))
        await retry
        #expect(model.items.map(\.id) == [3])
        #expect(model.state == .loaded)
        #expect(service.searchRequests.allSatisfy { $0.query == "abc" })
        #expect(service.searchRequests[3].nextPage == nil)
    }

    @Test func eventsReconcileLoadedAndDelayedRowsWithoutRefetching() async {
        let service = BlockingCommentsService()
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(service: service, changeEvents: events.eraseToAnyPublisher())
        async let first: Void = model.submit("abc")
        await waitUntil { service.searchRequests.count == 1 }
        events.send(.statusChanged(id: 1, to: .pending))
        events.send(.contentChanged(id: 1, contentHTML: "<p>Edited</p>", contentRaw: nil))
        events.send(.deleted(id: 2))
        service.resolveSearch(
            callIndex: 0,
            with: .success(makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: true))
        )
        await first
        #expect(model.items.map(\.id) == [1])
        #expect(model.items.first?.status == .pending)
        #expect(model.items.first?.snippet == "Edited")
        async let more: Void = model.loadMore()
        await waitUntil { service.searchRequests.count == 2 }
        events.send(.statusChanged(id: 1, to: .approved))
        events.send(.statusChanged(id: 3, to: .spam))
        events.send(.statusChanged(id: 4, to: .trash))
        events.send(.statusChanged(id: 5, to: .other("post-trashed")))
        events.send(.replyCreated(parentID: 1, reply: makeItem(id: 99)))
        service.resolveSearch(
            callIndex: 1,
            with: .success(makePage(items: (1...6).map { makeItem(id: Int64($0)) }, hasNext: true))
        )
        await more
        #expect(model.items.map(\.id) == [1, 6])
        #expect(model.items.first?.status == .approved)
        #expect(model.items.first?.snippet == "Edited")
        #expect(service.searchRequests.count == 2)
        events.send(.deleted(id: 6))
        #expect(model.items.map(\.id) == [1])
        async let refresh: Void = model.refresh()
        await waitUntil { service.searchRequests.count == 3 }
        events.send(.contentChanged(id: 1, contentHTML: "Fresh edit", contentRaw: nil))
        events.send(.statusChanged(id: 3, to: .trash))
        service.resolveSearch(
            callIndex: 2,
            with: .success(makePage(items: [makeItem(id: 1), makeItem(id: 2), makeItem(id: 3)], hasNext: false))
        )
        await refresh
        #expect(model.items.map(\.id) == [1, 2])
        #expect(model.items.first?.snippet == "Fresh edit")
    }

    @Test(arguments: [false, true])
    func refreshDuringFirstLoadDiscardsOldResponseAndExposesRefreshFailure(fails: Bool) async {
        let service = BlockingCommentsService()
        let model = CommentsSearchViewModel(service: service)
        async let first: Void = model.submit("abc")
        await waitUntil { service.searchRequests.count == 1 }
        async let refresh: Void = model.refresh()
        await waitUntil { service.searchRequests.count == 2 }
        service.resolveSearch(callIndex: 1, with: .failure(FakeServiceError()))
        await refresh
        service.resolveSearch(
            callIndex: 0,
            with: fails ? .failure(FakeServiceError()) : .success(makePage(items: [makeItem(id: 1)], hasNext: true))
        )
        await first
        #expect(model.state == .refreshFailed)
        #expect(model.items.isEmpty)
        #expect(!model.canLoadMore)
    }

    @Test func emptyPageWithContinuationDoesNotEndPagination() async {
        let service = FakeCommentsService()
        service.searchResults = [
            .success(makePage(items: [], hasNext: true)),
            .success(makePage(items: [makeItem(id: 1)], hasNext: false))
        ]
        let model = CommentsSearchViewModel(service: service)
        await model.submit("abc")
        #expect(model.canLoadMore)
        await model.loadMore()
        #expect(model.items.map(\.id) == [1])
        #expect(!model.canLoadMore)
    }

    @Test func missingCommentOnFetchKeepsResultButModerationRemovesIt() async {
        let service = FakeCommentsService()
        service.searchResults = [.success(makePage(items: [makeItem(id: 1)], hasNext: false))]
        service.fetchCommentResult = .failure(WpApiError.stub(code: .CommentInvalidId, statusCode: 404))
        service.setStatusResult = .failure(WpApiError.stub(code: .CommentInvalidId, statusCode: 404))
        let coordinator = CommentsModerationCoordinator(service: service)
        let model = CommentsSearchViewModel(service: service, changeEvents: coordinator.events.eraseToAnyPublisher())
        await model.submit("abc")
        let detail = makeVM(service: service, coordinator: coordinator)
        await detail.onAppear()
        #expect(model.items.map(\.id) == [1])
        _ = try? await coordinator.perform(.approve, on: makeDetail(status: .hold))
        #expect(model.items.isEmpty)
        #expect(service.searchRequests.count == 1)
    }

    @Test func searchParametersUseCoreApprovedAndPendingScope() {
        let params = CommentsListFilter.all.firstPageParams(search: "A  B")
        #expect(params.search == "A  B")
        #expect(params.status == .all)
        #expect(params.perPage == 20)
        #expect(params.order == .desc)
        #expect(params.orderby == .dateGmt)
    }

    @Test(
        arguments: [CommentListItem.Status.spam, .trash],
        [CommentListItem.Status.approved, .pending]
    )
    func restorationReloadsSubmittedQuery(
        bin: CommentListItem.Status,
        restored: CommentListItem.Status
    ) async {
        let service = FakeCommentsService()
        service.searchResults = [
            .success(makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: false)),
            .success(
                makePage(
                    items: [
                        makeItem(id: 1, status: restored == .pending ? .hold : .approved), makeItem(id: 2)
                    ],
                    hasNext: false
                )
            )
        ]
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        await model.submit(" banana ")
        events.send(.statusChanged(id: 1, to: bin))
        #expect(model.items.map(\.id) == [2])
        events.send(.statusChanged(id: 1, to: restored))
        await waitUntil { model.state == .loaded && model.items.count == 2 }
        #expect(model.items.map(\.id) == [1, 2])
        #expect(model.items.first?.status == restored)
        #expect(service.searchRequests.map(\.query) == ["banana", "banana"])
        #expect(service.searchRequests.last?.nextPage == nil)
    }

    @Test func restorationUsesServerQueryMembership() async {
        let service = FakeCommentsService()
        service.searchResults = [
            .success(makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: false)),
            .success(makePage(items: [makeItem(id: 2)], hasNext: false))
        ]
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(service: service, changeEvents: events.eraseToAnyPublisher())
        await model.submit("banana")
        events.send(.statusChanged(id: 1, to: .trash))
        events.send(.contentChanged(id: 1, contentHTML: "apple", contentRaw: nil))
        events.send(.statusChanged(id: 1, to: .approved))
        await waitUntil { model.state == .loaded && service.searchRequests.count == 2 }
        #expect(model.items.map(\.id) == [2])
        #expect(service.searchRequests.map(\.query) == ["banana", "banana"])
    }

    @Test func restorationsBeforeWorkerStartsShareOneReload() async {
        let service = FakeCommentsService()
        let page = makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: false)
        service.searchResults = [.success(page), .success(page)]
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        await model.submit("banana")
        events.send(.statusChanged(id: 1, to: .trash))
        events.send(.statusChanged(id: 2, to: .spam))
        events.send(.statusChanged(id: 1, to: .approved))
        events.send(.statusChanged(id: 2, to: .approved))
        #expect(model.state == .refreshing)
        await waitUntil { model.state == .loaded }
        #expect(service.searchRequests.count == 2)
        #expect(model.items.map(\.id) == [1, 2])
    }

    @Test(arguments: [false, true], [Int64(1), 2])
    func restorationInvalidatesInFlightPagination(fails: Bool, restoredID: Int64) async {
        let service = BlockingCommentsService()
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        async let first: Void = model.submit("banana")
        await waitUntil { service.searchRequests.count == 1 }
        service.resolveSearch(
            callIndex: 0,
            with: .success(makePage(items: [makeItem(id: 1)], hasNext: true))
        )
        await first
        async let more: Void = model.loadMore()
        await waitUntil { service.searchRequests.count == 2 }
        events.send(.statusChanged(id: restoredID, to: .trash))
        events.send(.statusChanged(id: restoredID, to: .approved))
        #expect(!model.canLoadMore)
        #expect(!model.isLoadingMore)
        #expect(model.nextPage == nil)
        service.resolveSearch(
            callIndex: 1,
            with: fails
                ? .failure(FakeServiceError())
                : .success(makePage(items: [makeItem(id: 99)], hasNext: true))
        )
        await more
        await waitUntil { service.searchRequests.count == 3 }
        #expect(model.state == .refreshing)
        #expect(model.items.map(\.id) == (restoredID == 1 ? [] : [1]))
        #expect(!model.loadMoreFailed)
        service.resolveSearch(
            callIndex: 2,
            with: .success(makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: false))
        )
        await waitUntil { model.state == .loaded }
        #expect(model.items.map(\.id) == [1, 2])
    }

    @Test func restorationDuringReloadRequiresFreshPage() async {
        let service = BlockingCommentsService()
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        async let first: Void = model.submit("banana")
        await waitUntil { service.searchRequests.count == 1 }
        service.resolveSearch(
            callIndex: 0,
            with: .success(makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: false))
        )
        await first
        events.send(.statusChanged(id: 1, to: .trash))
        events.send(.statusChanged(id: 2, to: .spam))
        events.send(.statusChanged(id: 1, to: .approved))
        await waitUntil { service.searchRequests.count == 2 }
        events.send(.statusChanged(id: 2, to: .approved))
        service.resolveSearch(
            callIndex: 1,
            with: .success(makePage(items: [makeItem(id: 1), makeItem(id: 99)], hasNext: false))
        )
        await waitUntil { service.searchRequests.count == 3 }
        #expect(model.state == .refreshing)
        #expect(!model.items.contains { $0.id == 99 })
        service.resolveSearch(
            callIndex: 2,
            with: .success(makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: false))
        )
        await waitUntil { model.state == .loaded }
        #expect(model.items.map(\.id) == [1, 2])
        #expect(service.searchRequests.count == 3)
    }

    @Test(arguments: ["cancel", "submit", "refresh"])
    func explicitSearchActionTakesOverQueuedRestoration(action: String) async {
        let service = BlockingCommentsService()
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        async let first: Void = model.submit("banana")
        await waitUntil { service.searchRequests.count == 1 }
        service.resolveSearch(
            callIndex: 0,
            with: .success(makePage(items: [makeItem(id: 1)], hasNext: false))
        )
        await first
        events.send(.statusChanged(id: 1, to: .trash))
        events.send(.statusChanged(id: 1, to: .approved))
        if action == "cancel" {
            model.cancel()
            for _ in 0..<10 { await Task.yield() }
            #expect(service.searchRequests.count == 1)
            #expect(model.state == .prompt)
            #expect(model.submittedQuery == nil)
        } else {
            // The call starts synchronously before the queued worker can run.
            // Resolving its request from another task lets this await own the reset.
            let resolve = Task {
                await waitUntil { service.searchRequests.count == 2 }
                service.resolveSearch(
                    callIndex: 1,
                    with: .success(makePage(items: [makeItem(id: 2)], hasNext: false))
                )
            }
            if action == "submit" {
                await model.submit("apple")
            } else {
                await model.refresh()
            }
            await resolve.value
            #expect(service.searchRequests.count == 2)
            #expect(service.searchRequests[1].query == (action == "submit" ? "apple" : "banana"))
            #expect(model.items.map(\.id) == [2])
        }
    }

    @Test(arguments: ["cancel", "submit", "refresh"])
    func explicitSearchActionTakesOverInFlightRestoration(action: String) async {
        let service = BlockingCommentsService()
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        async let first: Void = model.submit("banana")
        await waitUntil { service.searchRequests.count == 1 }
        service.resolveSearch(
            callIndex: 0,
            with: .success(makePage(items: [makeItem(id: 1)], hasNext: false))
        )
        await first
        events.send(.statusChanged(id: 1, to: .trash))
        events.send(.statusChanged(id: 1, to: .approved))
        await waitUntil { service.searchRequests.count == 2 }
        if action == "cancel" {
            model.cancel()
        } else {
            let resolve = Task {
                await waitUntil { service.searchRequests.count == 3 }
                service.resolveSearch(
                    callIndex: 2,
                    with: .success(makePage(items: [makeItem(id: 2)], hasNext: false))
                )
            }
            if action == "submit" {
                await model.submit("apple")
            } else {
                await model.refresh()
            }
            await resolve.value
        }
        service.resolveSearch(
            callIndex: 1,
            with: .success(makePage(items: [makeItem(id: 99)], hasNext: true))
        )
        for _ in 0..<10 { await Task.yield() }
        #expect(service.searchRequests.count == (action == "cancel" ? 2 : 3))
        #expect(model.items.map(\.id) == (action == "cancel" ? [] : [2]))
        #expect(model.state == (action == "cancel" ? .prompt : .loaded))
        #expect(
            model.submittedQuery == (action == "cancel" ? nil : (action == "submit" ? "apple" : "banana"))
        )
    }

    @Test func obsoleteWorkerCannotReleaseNewRestorationWorker() async {
        let service = BlockingCommentsService()
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        async let first: Void = model.submit("banana")
        await waitUntil { service.searchRequests.count == 1 }
        service.resolveSearch(
            callIndex: 0,
            with: .success(makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: false))
        )
        await first
        events.send(.statusChanged(id: 1, to: .trash))
        events.send(.statusChanged(id: 1, to: .approved))
        await waitUntil { service.searchRequests.count == 2 }
        async let manual: Void = model.refresh()
        await waitUntil { service.searchRequests.count == 3 }
        events.send(.statusChanged(id: 2, to: .spam))
        events.send(.statusChanged(id: 2, to: .approved))
        await waitUntil { service.searchRequests.count == 4 }
        service.resolveSearch(
            callIndex: 1,
            with: .success(makePage(items: [makeItem(id: 98)], hasNext: false))
        )
        for _ in 0..<10 { await Task.yield() }
        // Another restoration must invalidate the existing worker, not create a parallel one.
        events.send(.statusChanged(id: 3, to: .trash))
        events.send(.statusChanged(id: 3, to: .approved))
        for _ in 0..<10 { await Task.yield() }
        #expect(service.searchRequests.count == 4)
        service.resolveSearch(
            callIndex: 2,
            with: .success(makePage(items: [makeItem(id: 97)], hasNext: false))
        )
        await manual
        service.resolveSearch(
            callIndex: 3,
            with: .success(makePage(items: [makeItem(id: 96)], hasNext: false))
        )
        await waitUntil { service.searchRequests.count == 5 }
        #expect(model.state == .refreshing)
        #expect(!model.items.contains { $0.id >= 96 })
        service.resolveSearch(
            callIndex: 4,
            with: .success(
                makePage(items: [makeItem(id: 1), makeItem(id: 2), makeItem(id: 3)], hasNext: false)
            )
        )
        await waitUntil { model.state == .loaded }
        #expect(model.items.map(\.id) == [1, 2, 3])
    }

    @Test func failedRestorationReloadStopsAndCanRetry() async {
        let service = FakeCommentsService()
        service.searchResults = [
            .success(makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: true)),
            .failure(FakeServiceError()),
            .success(makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: false))
        ]
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        await model.submit("banana")
        events.send(.statusChanged(id: 1, to: .trash))
        events.send(.statusChanged(id: 1, to: .approved))
        await waitUntil { model.state == .refreshFailed }
        events.send(.statusChanged(id: 1, to: .approved))
        for _ in 0..<10 { await Task.yield() }
        #expect(service.searchRequests.count == 2)
        #expect(model.items.map(\.id) == [2])
        #expect(!model.canLoadMore)
        await model.retry()
        #expect(service.searchRequests.count == 3)
        #expect(model.state == .loaded)
        #expect(model.items.map(\.id) == [1, 2])
    }

    @Test func automaticReloadKeepsDeletionAndConcurrentEventOverlays() async {
        let service = BlockingCommentsService()
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        async let first: Void = model.submit("banana")
        await waitUntil { service.searchRequests.count == 1 }
        service.resolveSearch(
            callIndex: 0,
            with: .success(makePage(items: (1...4).map { makeItem(id: Int64($0)) }, hasNext: false))
        )
        await first
        events.send(.deleted(id: 1))
        events.send(.statusChanged(id: 2, to: .trash))
        events.send(.statusChanged(id: 2, to: .approved))
        await waitUntil { service.searchRequests.count == 2 }
        events.send(.statusChanged(id: 1, to: .trash))
        events.send(.statusChanged(id: 1, to: .approved))
        events.send(.statusChanged(id: 3, to: .spam))
        events.send(.contentChanged(id: 4, contentHTML: "Fresh text", contentRaw: nil))
        service.resolveSearch(
            callIndex: 1,
            with: .success(makePage(items: (1...4).map { makeItem(id: Int64($0)) }, hasNext: false))
        )
        await waitUntil { model.state == .loaded }
        #expect(model.items.map(\.id) == [2, 4])
        #expect(model.items.last?.snippet == "Fresh text")
        #expect(service.searchRequests.count == 2)
    }

    @Test func restorationRecoversSecondPageThroughFreshContinuation() async {
        let service = FakeCommentsService()
        service.searchResults = [
            .success(makePage(items: [makeItem(id: 1)], hasNext: true)),
            .success(makePage(items: [makeItem(id: 2)], hasNext: false)),
            .success(makePage(items: [makeItem(id: 1)], hasNext: true)),
            .success(makePage(items: [makeItem(id: 1), makeItem(id: 2)], hasNext: false))
        ]
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        await model.submit("banana")
        await model.loadMore()
        #expect(model.items.map(\.id) == [1, 2])
        events.send(.statusChanged(id: 2, to: .trash))
        events.send(.statusChanged(id: 2, to: .approved))
        await waitUntil { model.state == .loaded && service.searchRequests.count == 3 }
        #expect(model.items.map(\.id) == [1])
        #expect(model.canLoadMore)
        await model.loadMore()
        #expect(model.items.map(\.id) == [1, 2])
        #expect(service.searchRequests[2].nextPage == nil)
        #expect(service.searchRequests[3].nextPage != nil)
    }

    @Test func onlyKnownBinRestorationSchedulesReload() async {
        let service = FakeCommentsService()
        service.searchResults = [.success(makePage(items: [makeItem(id: 1)], hasNext: false))]
        let events = PassthroughSubject<CommentChangeEvent, Never>()
        let model = CommentsSearchViewModel(
            service: service,
            changeEvents: events.eraseToAnyPublisher()
        )
        events.send(.statusChanged(id: 1, to: .trash))
        events.send(.statusChanged(id: 1, to: .approved))
        await model.submit("banana")
        events.send(.statusChanged(id: 1, to: .pending))
        events.send(.statusChanged(id: 1, to: .approved))
        events.send(.statusChanged(id: 2, to: .approved))
        events.send(.statusChanged(id: 3, to: .other("post-trashed")))
        events.send(.statusChanged(id: 3, to: .approved))
        events.send(.deleted(id: 4))
        events.send(.statusChanged(id: 4, to: .approved))
        for _ in 0..<10 { await Task.yield() }
        #expect(service.searchRequests.count == 1)
        #expect(model.state == .loaded)
        #expect(model.items.map(\.id) == [1])
    }
}
