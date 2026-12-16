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
}
