import Foundation
import Testing
@testable import WordPressMediaLibrary

@MainActor
@Suite("MediaLibraryViewModel bulk delete")
struct MediaLibraryViewModelBulkDeleteTests {
    @Test func allDeletesSucceedRemovesItemsClearsStateAndTracksCount() async {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 2)),
            .loaded(.imageFixture(id: 3))
        ])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[2])

        await fixture.viewModel.confirmBulkDelete()

        #expect(fixture.viewModel.items.map(\.id) == [2])
        #expect(!fixture.viewModel.isSelectionModeActive)
        #expect(fixture.viewModel.selectedIDs.isEmpty)
        #expect(fixture.viewModel.pendingDeleteIDs.isEmpty)
        #expect(fixture.viewModel.bulkDeleteErrorMessage == nil)
        #expect(deletedEventCounts(from: fixture.tracker.events) == [2])
    }

    @Test func partialFailureKeepsFailedItemsSetsErrorAndCountsSuccessesOnly() async {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 2)),
            .loaded(.imageFixture(id: 3))
        ])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        for item in fixture.viewModel.items {
            fixture.viewModel.toggleSelection(for: item)
        }
        fixture.backend.failingDeleteIDs = [2]

        await fixture.viewModel.confirmBulkDelete()

        #expect(fixture.viewModel.items.map(\.id) == [2])
        #expect(fixture.viewModel.pendingDeleteIDs.isEmpty)
        #expect(fixture.viewModel.bulkDeleteErrorMessage != nil)
        #expect(deletedEventCounts(from: fixture.tracker.events) == [2])
    }

    @Test func allDeletesFailLeavesGridUnchangedSetsErrorAndFiresNoEvent() async {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 2))
        ])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[1])
        fixture.backend.failAllDeletes = true

        await fixture.viewModel.confirmBulkDelete()

        #expect(fixture.viewModel.items.map(\.id) == [1, 2])
        #expect(fixture.viewModel.pendingDeleteIDs.isEmpty)
        #expect(fixture.viewModel.bulkDeleteErrorMessage != nil)
        #expect(deletedEventCounts(from: fixture.tracker.events).isEmpty)
    }

    @Test func pendingMarkersTrackInFlightDeletesAndClearIndividually() async throws {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 2))
        ])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[1])
        fixture.backend.holdDeletes = true

        let deleteTask = Task { await fixture.viewModel.confirmBulkDelete() }
        try await fixture.backend.waitForHeldDeletes(count: 2)

        #expect(!fixture.viewModel.isSelectionModeActive)
        #expect(fixture.viewModel.pendingDeleteIDs == [1, 2])

        fixture.backend.releaseDelete(id: 1)
        try await waitUntil { !fixture.viewModel.pendingDeleteIDs.contains(1) }

        #expect(fixture.viewModel.pendingDeleteIDs == [2])
        #expect(fixture.viewModel.items.map(\.id) == [2])

        fixture.backend.releaseDelete(id: 2)
        await deleteTask.value

        #expect(fixture.viewModel.pendingDeleteIDs.isEmpty)
        #expect(fixture.viewModel.items.isEmpty)
    }

    @Test func bulkDeleteRunsAtMostThreeDeletesConcurrently() async throws {
        let items = (1...5).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        let fixture = MediaLibraryTestFixture(serverItems: items)
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        for item in fixture.viewModel.items {
            fixture.viewModel.toggleSelection(for: item)
        }
        fixture.backend.holdDeletes = true
        defer { fixture.backend.releaseAllDeletes() }

        let deleteTask = Task { await fixture.viewModel.confirmBulkDelete() }
        try await fixture.backend.waitForHeldDeletes(count: 3)
        // Give the task group a turn to confirm no fourth task enters.
        await Task.yield()

        #expect(fixture.backend.activeDeleteIDs.count == 3)
        #expect(fixture.backend.peakConcurrentDeletes == 3)
        #expect(fixture.viewModel.pendingDeleteIDs == Set([1, 2, 3, 4, 5]))

        while !fixture.viewModel.pendingDeleteIDs.isEmpty {
            let expectedHeld = min(3, fixture.viewModel.pendingDeleteIDs.count)
            try await fixture.backend.waitForHeldDeletes(count: expectedHeld)
            #expect(fixture.backend.peakConcurrentDeletes <= 3)

            let nextID = fixture.backend.heldDeleteIDs[0]
            let expectedRemaining = fixture.viewModel.pendingDeleteIDs.count - 1
            fixture.backend.releaseDelete(id: nextID)
            try await waitUntil { fixture.viewModel.pendingDeleteIDs.count == expectedRemaining }
        }

        await deleteTask.value

        #expect(fixture.backend.peakConcurrentDeletes == 3)
        #expect(fixture.viewModel.items.isEmpty)
        #expect(fixture.viewModel.pendingDeleteIDs.isEmpty)
    }

    @Test func confirmingWithNothingSelectedDoesNothing() async {
        let fixture = MediaLibraryTestFixture(serverItems: [.loaded(.imageFixture(id: 1))])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()

        await fixture.viewModel.confirmBulkDelete()

        #expect(fixture.viewModel.isSelectionModeActive)
        #expect(fixture.viewModel.items.map(\.id) == [1])
        #expect(fixture.viewModel.pendingDeleteIDs.isEmpty)
        #expect(fixture.viewModel.bulkDeleteErrorMessage == nil)
        #expect(deletedEventCounts(from: fixture.tracker.events).isEmpty)
    }

    @Test func completeLoadDropsSelectedItemDeletedOnServer() async {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 2)),
            .loaded(.imageFixture(id: 3))
        ])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[1])

        // Simulate item 2 being deleted from another device.
        fixture.backend.serverItems.removeAll { $0.id == 2 }
        await fixture.viewModel.load()

        #expect(fixture.viewModel.isLoadComplete)
        #expect(Array(fixture.viewModel.selectedIDs) == [1])
        #expect(fixture.viewModel.selectionToolbarTitle == "1 Image Selected")
    }

    @Test func bulkDeleteOverlappingLoadCausesLoadIfNeededToReloadFromPageOne() async throws {
        let fixture = MediaLibraryTestFixture(
            serverItems: [
                .loaded(.imageFixture(id: 1)),
                .loaded(.imageFixture(id: 2)),
                .loaded(.imageFixture(id: 3)),
                .loaded(.imageFixture(id: 4))
            ],
            pageSize: 2
        )
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])

        fixture.list.holdLoadNextPage = true
        let overlappingLoad = Task { await fixture.viewModel.load() }
        try await fixture.list.waitForHeldLoadNextPage()

        // Deleting item 1 shifts item 3 into page 1 while page 2 is still in flight.
        await fixture.viewModel.confirmBulkDelete()

        fixture.list.releaseLoadNextPage()
        await overlappingLoad.value

        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.items.map(\.id) == [2, 4])

        // Even though the earlier load completed, the page shift forces a full reload.
        await fixture.viewModel.loadIfNeeded()

        #expect(fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.items.map(\.id) == [2, 3, 4])
    }

    private func deletedEventCounts(from events: [MediaTrackerEvent]) -> [Int] {
        events.compactMap { event in
            if case .mediaLibraryDeletedItems(let count) = event {
                return count
            }
            return nil
        }
    }
}
