import Combine
import Foundation
import Testing
@testable import WordPressMediaLibrary

@MainActor
@Suite("MediaLibraryViewModel load and paging")
struct MediaLibraryViewModelLoadTests {
    @Test func loadFetchesEveryPageInOrderAndMarksComplete() async {
        let items = (1...5).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        let fixture = MediaLibraryTestFixture(serverItems: items, pageSize: 2)

        await fixture.viewModel.load()

        #expect(fixture.viewModel.items.map(\.id) == [1, 2, 3, 4, 5])
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.error == nil)
    }

    @Test func loadStopsWhenPageAddsNoItemEvenIfServerReportsMorePages() async {
        let items = (1...6).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        let fixture = MediaLibraryTestFixture(serverItems: items, pageSize: 2)
        fixture.list.emptyPages = [2]

        await fixture.viewModel.load()

        #expect(fixture.viewModel.items.map(\.id) == [1, 2])
        #expect(fixture.viewModel.isLoadComplete)
    }

    @Test func storedListShowsBeforeFirstPageArrives() async throws {
        let fixture = MediaLibraryTestFixture(
            serverItems: [
                .loaded(.imageFixture(id: 10)),
                .loaded(.imageFixture(id: 11))
            ]
        )
        fixture.list.seedStoredItems([
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 2))
        ])
        fixture.list.holdRefresh = true

        let loadTask = Task { await fixture.viewModel.load() }
        try await fixture.list.waitForHeldRefresh()

        #expect(fixture.viewModel.items.map(\.id) == [1, 2])
        #expect(!fixture.viewModel.shouldDisplayInitialLoading)
        #expect(!fixture.viewModel.isLoadComplete)

        fixture.list.releaseRefresh()
        await loadTask.value

        #expect(fixture.viewModel.items.map(\.id) == [10, 11])
        #expect(fixture.viewModel.isLoadComplete)
    }

    @Test func firstPageFailureOnEmptyGridShowsErrorAndStaysIncomplete() async {
        let fixture = MediaLibraryTestFixture(serverItems: [.loaded(.imageFixture(id: 1))])
        fixture.list.refreshErrorsByCall[1] = FakeMediaBackendError.injected("network down")

        await fixture.viewModel.load()

        #expect(fixture.viewModel.items.isEmpty)
        #expect(fixture.viewModel.errorToDisplay() != nil)
        #expect(!fixture.viewModel.isLoadComplete)
        #expect(!fixture.viewModel.shouldDisplayInitialLoading)
        #expect(!fixture.viewModel.shouldDisplayEmpty)
    }

    @Test func laterPageFailureWithItemsShowingShowsNoErrorAndStaysIncomplete() async {
        let items = (1...4).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        let fixture = MediaLibraryTestFixture(serverItems: items, pageSize: 2)
        fixture.list.loadNextPageErrorsByCall[1] = FakeMediaBackendError.injected("page 2 failed")

        await fixture.viewModel.load()

        #expect(fixture.viewModel.items.map(\.id) == [1, 2])
        #expect(fixture.viewModel.errorToDisplay() == nil)
        #expect(!fixture.viewModel.isLoadComplete)
    }

    @Test func loadIfNeededSkipsAfterCompleteLoadAndRetriesAfterFailure() async {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 2))
        ])
        fixture.list.refreshErrorsByCall[1] = FakeMediaBackendError.injected("transient failure")

        await fixture.viewModel.loadIfNeeded()
        #expect(!fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.items.isEmpty)

        // Failed load leaves `isLoadComplete` false, so `loadIfNeeded` runs again.
        await fixture.viewModel.loadIfNeeded()
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.items.map(\.id) == [1, 2])

        // Complete load skips subsequent `loadIfNeeded`.
        fixture.backend.serverItems = [.loaded(.imageFixture(id: 99))]
        await fixture.viewModel.loadIfNeeded()
        #expect(fixture.viewModel.items.map(\.id) == [1, 2])
    }

    @Test func emptyLibraryShowsEmptyAndFilterEmptyWaitsForLoadCompletion() async throws {
        let emptyFixture = MediaLibraryTestFixture(serverItems: [])
        #expect(emptyFixture.viewModel.shouldDisplayInitialLoading)
        #expect(!emptyFixture.viewModel.shouldDisplayEmpty)

        await emptyFixture.viewModel.load()
        #expect(emptyFixture.viewModel.shouldDisplayEmpty)
        #expect(!emptyFixture.viewModel.shouldDisplayFilterEmpty)

        let filteredFixture = MediaLibraryTestFixture(
            serverItems: [
                .loaded(.imageFixture(id: 1)),
                .loaded(.imageFixture(id: 2))
            ],
            pageSize: 1
        )
        filteredFixture.viewModel.setKind(.video)
        filteredFixture.list.holdLoadNextPage = true

        let loadTask = Task { await filteredFixture.viewModel.load() }
        try await filteredFixture.list.waitForHeldLoadNextPage()

        #expect(!filteredFixture.viewModel.isLoadComplete)
        #expect(filteredFixture.viewModel.displayItems.isEmpty)
        #expect(!filteredFixture.viewModel.shouldDisplayFilterEmpty)

        filteredFixture.list.releaseLoadNextPage()
        await loadTask.value

        #expect(filteredFixture.viewModel.isLoadComplete)
        #expect(filteredFixture.viewModel.shouldDisplayFilterEmpty)
        #expect(!filteredFixture.viewModel.shouldDisplayEmpty)
    }

    @Test func refreshReloadsFromPageOneAndReflectsAddedAndRemovedItems() async {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 2)),
            .loaded(.imageFixture(id: 3))
        ])
        await fixture.viewModel.load()
        #expect(fixture.viewModel.items.map(\.id) == [1, 2, 3])

        fixture.backend.serverItems = [
            .loaded(.imageFixture(id: 4)),
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 5))
        ]
        await fixture.viewModel.refresh()

        #expect(fixture.viewModel.items.map(\.id) == [4, 1, 5])
        #expect(fixture.viewModel.isLoadComplete)
    }

    @Test func changeEventWhileObservingReloadsGrid() async throws {
        let fixture = MediaLibraryTestFixture()
        let observeTask = Task { await fixture.viewModel.observe() }
        defer { observeTask.cancel() }

        try await waitUntil { fixture.list.activeChangeStreamCount == 1 }

        fixture.list.seedStoredItems([
            .loaded(.imageFixture(id: 10)),
            .loaded(.imageFixture(id: 20))
        ])
        fixture.list.emitChange()

        try await waitUntil { fixture.viewModel.items.map(\.id) == [10, 20] }

        observeTask.cancel()
        await observeTask.value
    }

    @Test func kindFilterAppliesToReloadedItems() async throws {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.videoFixture(id: 2)),
            .loaded(.imageFixture(id: 3)),
            .loaded(.videoFixture(id: 4))
        ])
        fixture.viewModel.setKind(.video)

        await fixture.viewModel.load()

        #expect(fixture.viewModel.items.map(\.id) == [1, 2, 3, 4])
        #expect(fixture.viewModel.displayItems.map(\.id) == [2, 4])

        let observeTask = Task { await fixture.viewModel.observe() }
        defer { observeTask.cancel() }
        try await waitUntil { fixture.list.activeChangeStreamCount == 1 }

        fixture.list.seedStoredItems([
            .loaded(.videoFixture(id: 5)),
            .loaded(.imageFixture(id: 6))
        ])
        fixture.list.emitChange()

        try await waitUntil { fixture.viewModel.displayItems.map(\.id) == [5] }
        #expect(fixture.viewModel.items.map(\.id) == [5, 6])

        observeTask.cancel()
        await observeTask.value
    }

    @Test func restartedObserveReceivesSubsequentChangeEvents() async throws {
        let fixture = MediaLibraryTestFixture()

        let firstObserve = Task { await fixture.viewModel.observe() }
        try await waitUntil { fixture.list.activeChangeStreamCount == 1 }
        firstObserve.cancel()
        await firstObserve.value
        try await waitUntil { fixture.list.activeChangeStreamCount == 0 }

        let secondObserve = Task { await fixture.viewModel.observe() }
        defer { secondObserve.cancel() }
        try await waitUntil { fixture.list.activeChangeStreamCount == 1 }

        fixture.list.seedStoredItems([.loaded(.imageFixture(id: 42))])
        fixture.list.emitChange()

        try await waitUntil { fixture.viewModel.items.map(\.id) == [42] }

        secondObserve.cancel()
        await secondObserve.value
    }

    @Test func serverWithNoPageCountFetchesUntilPageAddsNoItemThenCompletes() async {
        let items = (1...5).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        let fixture = MediaLibraryTestFixture(serverItems: items, pageSize: 2)
        fixture.list.reportsPageCount = false

        await fixture.viewModel.load()

        #expect(fixture.viewModel.items.map(\.id) == [1, 2, 3, 4, 5])
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.error == nil)
    }

    @Test func cancelledRefreshTaskWhilePageTwoHeldKeepsLoadingEveryPage() async throws {
        let fixture = makeThreePageFixture()

        await fixture.viewModel.loadIfNeeded()
        #expect(fixture.viewModel.items.count == 250)
        #expect(fixture.viewModel.isLoadComplete)

        fixture.list.heldPages = [2]
        let refreshTask = Task { await fixture.viewModel.refresh() }
        try await fixture.list.waitForHeldLoadNextPage()

        #expect(fixture.viewModel.items.count == 100)
        #expect(!fixture.viewModel.isLoadComplete)

        refreshTask.cancel()
        fixture.list.releaseLoadNextPage()
        await refreshTask.value

        #expect(fixture.viewModel.items.count == 250)
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.error == nil)
    }

    @Test func cancelledRefreshTaskWhilePageOneHeldKeepsLoadingEveryPage() async throws {
        let fixture = makeThreePageFixture()

        await fixture.viewModel.loadIfNeeded()
        #expect(fixture.viewModel.items.count == 250)
        #expect(fixture.viewModel.isLoadComplete)

        fixture.list.heldPages = [1]
        let refreshTask = Task { await fixture.viewModel.refresh() }
        try await fixture.list.waitForHeldRefresh()

        refreshTask.cancel()
        fixture.list.releaseRefresh()
        await refreshTask.value

        #expect(fixture.viewModel.items.count == 250)
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.error == nil)
    }

    @Test func cancelledLoadIfNeededTaskKeepsLoadingEveryPage() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]

        let loadTask = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        #expect(fixture.viewModel.items.count == 100)
        #expect(!fixture.viewModel.isLoadComplete)

        loadTask.cancel()
        fixture.list.releaseLoadNextPage()

        try await waitUntil { fixture.viewModel.isLoadComplete }
        await loadTask.value

        #expect(fixture.viewModel.items.count == 250)
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.error == nil)
    }

    @Test func loadIfNeededDuringRunningLoadJoinsWithoutRefetchingPageOne() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]

        let firstLoad = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        var observedCountsAfterPageOne = [fixture.viewModel.items.count]
        let cancellable = fixture.viewModel.$items.dropFirst()
            .sink { items in
                observedCountsAfterPageOne.append(items.count)
            }
        defer { cancellable.cancel() }

        let secondLoad = Task { await fixture.viewModel.loadIfNeeded() }
        try await waitUntil { fixture.viewModel.loadWaiterCount == 2 }

        #expect(fixture.list.requestCount(forPage: 1) == 1)

        fixture.list.releaseLoadNextPage()
        await firstLoad.value
        await secondLoad.value

        #expect(fixture.list.requestCount(forPage: 1) == 1)
        #expect(observedCountsAfterPageOne.allSatisfy { $0 >= 100 })
        #expect(fixture.viewModel.items.count == 250)
        #expect(fixture.viewModel.isLoadComplete)
        #expect(!fixture.list.didOverlapPageRequests)
    }

    @Test func refreshDuringRunningLoadReplacesWithoutOverlappingPageRequests() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]

        let firstLoad = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        fixture.backend.serverItems.removeAll { $0.id == 250 }
        fixture.backend.serverItems.insert(.loaded(.imageFixture(id: 999)), at: 0)
        let expectedIDs = fixture.backend.serverItems.map(\.id)

        let refreshTask = Task { await fixture.viewModel.refresh() }
        try await waitUntil { fixture.viewModel.hasPendingReplacement }

        #expect(fixture.list.requestCount(forPage: 1) == 1)

        fixture.list.releaseLoadNextPage()
        await firstLoad.value
        await refreshTask.value

        #expect(fixture.viewModel.items.map(\.id) == expectedIDs)
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.error == nil)
        #expect(fixture.list.requestCount(forPage: 1) == 2)
        #expect(!fixture.list.didOverlapPageRequests)
    }

    @Test func refreshReplacementSucceedsWithoutErrorWhenStoppedCallFails() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]
        fixture.list.loadNextPageErrorsByCall[1] = FakeMediaBackendError.injected("stale page 2 failed")

        var observedErrors: [Error] = []
        let errorCancellable = fixture.viewModel.$error.dropFirst()
            .sink { error in
                if let error {
                    observedErrors.append(error)
                }
            }
        defer { errorCancellable.cancel() }

        let firstLoad = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        fixture.backend.serverItems.removeAll { $0.id == 250 }
        fixture.backend.serverItems.insert(.loaded(.imageFixture(id: 999)), at: 0)
        let expectedIDs = fixture.backend.serverItems.map(\.id)

        let refreshTask = Task { await fixture.viewModel.refresh() }
        try await waitUntil { fixture.viewModel.hasPendingReplacement }

        fixture.list.releaseLoadNextPage()
        await firstLoad.value
        await refreshTask.value

        #expect(observedErrors.isEmpty)
        #expect(fixture.viewModel.items.map(\.id) == expectedIDs)
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.error == nil)
        #expect(fixture.list.requestCount(forPage: 1) == 2)
        #expect(!fixture.list.didOverlapPageRequests)
    }

    @Test func stopIgnoresErrorThrownByInFlightCallWhenReleased() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]
        fixture.list.loadNextPageErrorsByCall[1] = FakeMediaBackendError.injected("stopped page 2 failed")

        var observedErrors: [Error] = []
        let errorCancellable = fixture.viewModel.$error.dropFirst()
            .sink { error in
                if let error {
                    observedErrors.append(error)
                }
            }
        defer { errorCancellable.cancel() }

        let refreshTask = Task { await fixture.viewModel.refresh() }
        try await fixture.list.waitForHeldLoadNextPage()

        fixture.viewModel.stop()
        fixture.list.releaseLoadNextPage()
        await refreshTask.value
        try await waitUntil { fixture.list.activePageRequestCount == 0 }

        #expect(observedErrors.isEmpty)
        #expect(fixture.viewModel.error == nil)
        #expect(!fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.items.count == 100)
    }

    @Test func bulkDeleteDuringObservedLoadReplacesLoadAndKeepsEveryRemainingItem() async throws {
        let fixture = makeThreePageFixture()
        let observeTask = Task { await fixture.viewModel.observe() }
        defer { observeTask.cancel() }
        try await waitUntil { fixture.list.activeChangeStreamCount == 1 }

        fixture.list.heldPages = [2]
        let loadTask = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        await bulkDeleteFirstItem(of: fixture.viewModel)
        #expect(fixture.viewModel.hasPendingReplacement)

        fixture.list.releaseLoadNextPage()
        await loadTask.value

        #expect(fixture.viewModel.items.map(\.id) == Array(Int64(2)...Int64(250)))
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.list.requestCount(forPage: 1) == 2)
        #expect(!fixture.list.didOverlapPageRequests)

        observeTask.cancel()
        await observeTask.value
    }

    @Test func refreshWaitsUntilLastPageCompletes() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [3]

        var refreshReturned = false
        let refreshTask = Task {
            await fixture.viewModel.refresh()
            refreshReturned = true
        }
        try await fixture.list.waitForHeldLoadNextPage()
        try await Task.sleep(for: .milliseconds(30))

        #expect(!refreshReturned)
        #expect(fixture.viewModel.items.count == 200)

        fixture.list.releaseLoadNextPage()
        await refreshTask.value

        #expect(refreshReturned)
        #expect(fixture.viewModel.items.count == 250)
        #expect(fixture.viewModel.isLoadComplete)
    }

    @Test func cancelledRefreshStillWaitsUntilLastPageCompletes() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [3]

        var refreshReturned = false
        let refreshTask = Task {
            await fixture.viewModel.refresh()
            refreshReturned = true
        }
        try await fixture.list.waitForHeldLoadNextPage()

        refreshTask.cancel()
        try await Task.sleep(for: .milliseconds(30))

        #expect(!refreshReturned)
        #expect(fixture.viewModel.items.count == 200)

        fixture.list.releaseLoadNextPage()
        await refreshTask.value

        #expect(refreshReturned)
        #expect(fixture.viewModel.items.count == 250)
        #expect(fixture.viewModel.isLoadComplete)
    }

    @Test func stopEndsRunningLoadWithoutMutatingViewStateOrAcceptingLaterRequests() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]

        let refreshTask = Task { await fixture.viewModel.refresh() }
        try await fixture.list.waitForHeldLoadNextPage()
        #expect(fixture.viewModel.items.count == 100)

        fixture.viewModel.stop()
        fixture.list.releaseLoadNextPage()
        await refreshTask.value
        try await waitUntil { fixture.list.activePageRequestCount == 0 }

        #expect(fixture.list.requestCount(forPage: 3) == 0)
        #expect(fixture.viewModel.items.count == 100)
        #expect(!fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.error == nil)

        await fixture.viewModel.loadIfNeeded()
        #expect(fixture.list.requestCount(forPage: 1) == 1)
        #expect(fixture.list.requestCount(forPage: 3) == 0)
    }

    @Test func stopDropsQueuedReplacementAndResumesAllWaiters() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]

        let firstLoad = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        let replacementRequest = Task { await fixture.viewModel.refresh() }
        try await waitUntil {
            fixture.viewModel.hasPendingReplacement && fixture.viewModel.loadWaiterCount == 2
        }

        fixture.viewModel.stop()
        fixture.list.releaseLoadNextPage()
        await firstLoad.value
        await replacementRequest.value
        try await waitUntil { fixture.list.activePageRequestCount == 0 }

        #expect(fixture.list.requestCount(forPage: 1) == 1)
        #expect(fixture.list.requestCount(forPage: 3) == 0)
        #expect(!fixture.viewModel.isLoadComplete)
    }

    @Test func retryAfterFirstPageFailureLoadsEveryPageAndClearsError() async {
        let fixture = makeThreePageFixture()
        fixture.list.refreshErrorsByCall[1] = FakeMediaBackendError.injected("network down")

        await fixture.viewModel.loadIfNeeded()
        #expect(fixture.viewModel.items.isEmpty)
        #expect(fixture.viewModel.errorToDisplay() != nil)
        #expect(!fixture.viewModel.isLoadComplete)

        await fixture.viewModel.refresh()
        #expect(fixture.viewModel.items.count == 250)
        #expect(fixture.viewModel.error == nil)
        #expect(fixture.viewModel.errorToDisplay() == nil)
        #expect(fixture.viewModel.isLoadComplete)
    }

    @Test func monitorBracketStaysBalancedAfterReplacement() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]

        let firstLoad = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        let replacement = Task { await fixture.viewModel.refresh() }
        try await waitUntil { fixture.viewModel.hasPendingReplacement }

        fixture.list.releaseLoadNextPage()
        await firstLoad.value
        await replacement.value

        let generationAfterReplacement = fixture.pageShiftMonitor.generation
        await bulkDeleteFirstItem(of: fixture.viewModel)
        #expect(fixture.pageShiftMonitor.generation == generationAfterReplacement)

        fixture.list.heldPages = [2]
        let nextLoad = Task { await fixture.viewModel.refresh() }
        try await fixture.list.waitForHeldLoadNextPage()

        await bulkDeleteFirstItem(of: fixture.viewModel)
        #expect(fixture.pageShiftMonitor.generation == generationAfterReplacement + 1)

        fixture.list.releaseLoadNextPage()
        await nextLoad.value
    }

    @Test func secondPageShiftDuringReplacementTriggersAnotherReplacement() async throws {
        let fixture = makeThreePageFixture()
        let observeTask = Task { await fixture.viewModel.observe() }
        defer { observeTask.cancel() }
        try await waitUntil { fixture.list.activeChangeStreamCount == 1 }

        fixture.list.heldPages = [2]
        let loadTask = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        await bulkDeleteFirstItem(of: fixture.viewModel)
        #expect(fixture.viewModel.hasPendingReplacement)

        fixture.list.releaseHeldLoadNextPage(callIndex: 1)
        try await waitUntil { fixture.list.heldLoadNextPageCallIndices.contains(2) }

        await bulkDeleteFirstItem(of: fixture.viewModel)
        #expect(fixture.viewModel.hasPendingReplacement)

        fixture.list.releaseLoadNextPage()
        await loadTask.value

        #expect(fixture.viewModel.items.map(\.id) == Array(Int64(3)...Int64(250)))
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.list.requestCount(forPage: 1) == 3)
        #expect(!fixture.list.didOverlapPageRequests)

        observeTask.cancel()
        await observeTask.value
    }

    @Test func detailDeleteDuringRunningLoadReplacesOnReturnLoadIfNeeded() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]

        let loadTask = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        let detailVM = try #require(fixture.viewModel.makeDetailVM(for: fixture.viewModel.items[0]))
        await detailVM.delete()

        let returnLoadTask = Task { await fixture.viewModel.loadIfNeeded() }
        try await waitUntil { fixture.viewModel.hasPendingReplacement }

        fixture.list.releaseLoadNextPage()
        await loadTask.value
        await returnLoadTask.value

        #expect(fixture.viewModel.items.map(\.id) == Array(Int64(2)...Int64(250)))
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.list.requestCount(forPage: 1) == 2)
        #expect(!fixture.list.didOverlapPageRequests)
    }

    @Test func detailDeleteBeforeRunningLoadEndsCausesNextLoadIfNeededToReload() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [3]

        let loadTask = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        let detailVM = try #require(fixture.viewModel.makeDetailVM(for: fixture.viewModel.items[0]))
        await detailVM.delete()

        fixture.list.releaseLoadNextPage()
        await loadTask.value
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.list.requestCount(forPage: 1) == 1)

        await fixture.viewModel.loadIfNeeded()

        #expect(fixture.viewModel.items.map(\.id) == Array(Int64(2)...Int64(250)))
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.list.requestCount(forPage: 1) == 2)
    }

    @Test func detailDeleteWithNoLoadRunningLeavesLoadIfNeededIdle() async throws {
        let fixture = makeThreePageFixture()

        await fixture.viewModel.loadIfNeeded()
        #expect(fixture.list.requestCount(forPage: 1) == 1)
        #expect(fixture.list.requestCount(forPage: 2) == 1)
        #expect(fixture.list.requestCount(forPage: 3) == 1)

        let detailVM = try #require(fixture.viewModel.makeDetailVM(for: fixture.viewModel.items[0]))
        await detailVM.delete()

        await fixture.viewModel.loadIfNeeded()

        #expect(fixture.list.requestCount(forPage: 1) == 1)
        #expect(fixture.list.requestCount(forPage: 2) == 1)
        #expect(fixture.list.requestCount(forPage: 3) == 1)
    }

    @Test(arguments: [false, true])
    func refreshWaitsAcrossReplacement(cancelCaller: Bool) async throws {
        let fixture = makeThreePageFixture()
        let observeTask = Task { await fixture.viewModel.observe() }
        defer { observeTask.cancel() }
        try await waitUntil { fixture.list.activeChangeStreamCount == 1 }

        fixture.list.heldPages = [2]
        var refreshReturned = false
        let refreshTask = Task {
            await fixture.viewModel.refresh()
            refreshReturned = true
        }
        try await fixture.list.waitForHeldLoadNextPage()

        await bulkDeleteFirstItem(of: fixture.viewModel)
        #expect(fixture.viewModel.hasPendingReplacement)

        if cancelCaller {
            refreshTask.cancel()
        }

        fixture.list.releaseHeldLoadNextPage(callIndex: 1)
        try await waitUntil { fixture.list.heldLoadNextPageCallIndices.contains(2) }
        try await Task.sleep(for: .milliseconds(30))

        #expect(!refreshReturned)

        fixture.list.releaseLoadNextPage()
        await refreshTask.value

        #expect(refreshReturned)
        #expect(fixture.viewModel.items.map(\.id) == Array(Int64(2)...Int64(250)))
        #expect(fixture.viewModel.isLoadComplete)

        observeTask.cancel()
        await observeTask.value
    }

    @Test func concurrentReplacementsCoalesceIntoSingleReplacementLoad() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]

        let firstLoad = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        let refreshOne = Task { await fixture.viewModel.refresh() }
        let refreshTwo = Task { await fixture.viewModel.refresh() }
        try await waitUntil {
            fixture.viewModel.hasPendingReplacement && fixture.viewModel.loadWaiterCount == 3
        }

        fixture.list.releaseLoadNextPage()
        await firstLoad.value
        await refreshOne.value
        await refreshTwo.value

        #expect(fixture.list.requestCount(forPage: 1) == 2)
        #expect(fixture.viewModel.items.count == 250)
        #expect(fixture.viewModel.isLoadComplete)
        #expect(!fixture.list.didOverlapPageRequests)
    }

    @Test func monitorBracketClosesWhenStoppedViewModelDeallocatesBeforeInFlightCallEnds() async throws {
        let monitor = MediaPageShiftMonitor()
        let secondFixture = MediaLibraryTestFixture(
            serverItems: [.loaded(.imageFixture(id: 1)), .loaded(.imageFixture(id: 2))],
            pageShiftMonitor: monitor
        )
        await secondFixture.viewModel.loadIfNeeded()

        let firstBackend = FakeMediaSiteBackend(
            serverItems: (1...250).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) },
            pageSize: 100
        )
        var firstViewModel: MediaLibraryViewModel? = MediaLibraryViewModel(
            backend: firstBackend,
            pageShiftMonitor: monitor,
            tracker: RecordingMediaTracker(),
            webPageFactory: StubMediaDetailWebPageFactory(),
            shareService: StubMediaDetailShareService(),
            noticePresenter: RecordingMediaNoticePresenter(),
            mediaHost: StubMediaLibraryMediaHost(),
            videoPressURLSource: FakeVideoPressURLSource(),
            capabilities: .allEnabled
        )
        weak var weakFirstViewModel = firstViewModel
        let firstList = try #require(firstBackend.lists.first)
        firstList.heldPages = [2]

        let refreshTask = Task { [weak firstViewModel] in
            await firstViewModel?.refresh()
        }
        try await firstList.waitForHeldLoadNextPage()

        firstViewModel?.stop()
        await refreshTask.value
        firstViewModel = nil
        try await waitUntil { weakFirstViewModel == nil }

        firstList.releaseLoadNextPage()
        try await waitUntil { firstList.activePageRequestCount == 0 }

        let generationBeforeDelete = monitor.generation
        await bulkDeleteFirstItem(of: secondFixture.viewModel)

        #expect(monitor.generation == generationBeforeDelete)
    }

    @Test func activeLoadTriggerTracksRequestThatStartedCurrentLoad() async throws {
        let fixture = makeThreePageFixture()
        #expect(fixture.viewModel.activeLoadTrigger == nil)

        fixture.list.heldPages = [2]
        let initialLoad = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()
        #expect(fixture.viewModel.activeLoadTrigger == .loadIfNeeded)

        let replacement = Task { await fixture.viewModel.refresh() }
        try await waitUntil { fixture.viewModel.hasPendingReplacement }

        fixture.list.releaseHeldLoadNextPage(callIndex: 1)
        try await waitUntil { fixture.list.heldLoadNextPageCallIndices.contains(2) }
        #expect(fixture.viewModel.activeLoadTrigger == .refresh)

        fixture.list.releaseLoadNextPage()
        await initialLoad.value
        await replacement.value
        #expect(fixture.viewModel.activeLoadTrigger == nil)
    }

    @Test func pageShiftReplacingRefreshPreservesRefreshTrigger() async throws {
        let fixture = makeThreePageFixture()
        let observeTask = Task { await fixture.viewModel.observe() }
        defer { observeTask.cancel() }
        try await waitUntil { fixture.list.activeChangeStreamCount == 1 }

        fixture.list.heldPages = [2]
        let refreshTask = Task { await fixture.viewModel.refresh() }
        try await fixture.list.waitForHeldLoadNextPage()
        #expect(fixture.viewModel.activeLoadTrigger == .refresh)

        await bulkDeleteFirstItem(of: fixture.viewModel)
        #expect(fixture.viewModel.hasPendingReplacement)

        fixture.list.releaseHeldLoadNextPage(callIndex: 1)
        try await waitUntil { fixture.list.heldLoadNextPageCallIndices.contains(2) }
        #expect(fixture.viewModel.activeLoadTrigger == .refresh)

        fixture.list.releaseLoadNextPage()
        await refreshTask.value
        #expect(fixture.viewModel.activeLoadTrigger == nil)

        observeTask.cancel()
        await observeTask.value
    }

    @Test func pageShiftDuringObserveInitialReloadReplacesRunningLoad() async throws {
        let fixture = makeThreePageFixture()
        fixture.list.heldPages = [2]
        let loadTask = Task { await fixture.viewModel.loadIfNeeded() }
        try await fixture.list.waitForHeldLoadNextPage()

        fixture.list.holdLoadItems = true
        let observeTask = Task { await fixture.viewModel.observe() }
        defer {
            fixture.list.releaseLoadItems()
            observeTask.cancel()
        }
        try await fixture.list.waitForHeldLoadItems()
        // Allow bulk delete's own reload() to proceed while observe()'s initial
        // loadItems() stays held before list.changes() is created.
        fixture.list.holdLoadItems = false
        #expect(fixture.list.activeChangeStreamCount == 0)

        await bulkDeleteFirstItem(of: fixture.viewModel)
        #expect(fixture.viewModel.hasPendingReplacement)

        fixture.list.releaseLoadItems()
        fixture.list.releaseLoadNextPage()
        await loadTask.value

        #expect(fixture.viewModel.items.map(\.id) == Array(Int64(2)...Int64(250)))
        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.list.requestCount(forPage: 1) == 2)
        #expect(!fixture.list.didOverlapPageRequests)

        observeTask.cancel()
        await observeTask.value
    }

    private func bulkDeleteFirstItem(of viewModel: MediaLibraryViewModel) async {
        viewModel.enterSelectionMode()
        viewModel.toggleSelection(for: viewModel.items[0])
        await viewModel.confirmBulkDelete()
    }

    private func makeThreePageFixture() -> MediaLibraryTestFixture {
        let items = (1...250).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        return MediaLibraryTestFixture(serverItems: items, pageSize: 100)
    }
}
