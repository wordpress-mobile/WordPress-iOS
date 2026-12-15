import Foundation
import Testing
@testable import WordPressMediaLibrary

@MainActor
@Suite("MediaLibraryViewModel selection")
struct MediaLibraryViewModelSelectionTests {
    @Test func defaultStateIsNotSelectingWithEmptySelectionAndPendingDeletes() {
        let fixture = MediaLibraryTestFixture()

        #expect(!fixture.viewModel.isSelectionModeActive)
        #expect(fixture.viewModel.selectedIDs.isEmpty)
        #expect(fixture.viewModel.pendingDeleteIDs.isEmpty)
    }

    @Test func enteringSelectionModeSetsFlag() {
        let fixture = MediaLibraryTestFixture()

        fixture.viewModel.enterSelectionMode()

        #expect(fixture.viewModel.isSelectionModeActive)
    }

    @Test func exitingSelectionModeClearsFlagAndSelection() async {
        let fixture = MediaLibraryTestFixture(serverItems: [.loaded(.imageFixture(id: 1))])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])

        fixture.viewModel.exitSelectionMode()

        #expect(!fixture.viewModel.isSelectionModeActive)
        #expect(fixture.viewModel.selectedIDs.isEmpty)
        #expect(fixture.viewModel.selectionToolbarTitle == "Select Items")
    }

    @Test func toolbarTitleWithNothingSelected() {
        let fixture = MediaLibraryTestFixture()
        fixture.viewModel.enterSelectionMode()

        #expect(fixture.viewModel.selectionToolbarTitle == "Select Items")
    }

    @Test func toolbarTitleWithOneImage() async {
        let fixture = MediaLibraryTestFixture(serverItems: [.loaded(.imageFixture(id: 1))])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])

        #expect(fixture.viewModel.selectionToolbarTitle == "1 Image Selected")
    }

    @Test func toolbarTitleWithTwoImages() async {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 2))
        ])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[1])

        #expect(fixture.viewModel.selectionToolbarTitle == "2 Images Selected")
    }

    @Test func toolbarTitleWithImageAndVideo() async {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.videoFixture(id: 2))
        ])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[1])

        #expect(fixture.viewModel.selectionToolbarTitle == "2 Items Selected")
    }

    @Test func toolbarTitleWithOneVideo() async {
        let fixture = MediaLibraryTestFixture(serverItems: [.loaded(.videoFixture(id: 1))])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])

        #expect(fixture.viewModel.selectionToolbarTitle == "1 Item Selected")
    }

    @Test func togglingAddsThenRemovesItem() async {
        let fixture = MediaLibraryTestFixture(serverItems: [.loaded(.imageFixture(id: 10))])
        await fixture.viewModel.load()
        let item = fixture.viewModel.items[0]
        fixture.viewModel.enterSelectionMode()

        fixture.viewModel.toggleSelection(for: item)
        #expect(fixture.viewModel.isSelected(item))
        #expect(Array(fixture.viewModel.selectedIDs) == [10])

        fixture.viewModel.toggleSelection(for: item)
        #expect(!fixture.viewModel.isSelected(item))
        #expect(fixture.viewModel.selectedIDs.isEmpty)
    }

    @Test func togglingItemWithNoMediaValueDoesNothing() async {
        let fixture = MediaLibraryTestFixture(serverItems: [.placeholder(id: 1, state: .loading)])
        await fixture.viewModel.load()
        let item = fixture.viewModel.items[0]
        fixture.viewModel.enterSelectionMode()

        fixture.viewModel.toggleSelection(for: item)

        #expect(!fixture.viewModel.isSelected(item))
        #expect(fixture.viewModel.selectedIDs.isEmpty)
    }

    @Test func deselectingAndReselectingMovesItemToEndOfOrder() async {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.imageFixture(id: 2)),
            .loaded(.imageFixture(id: 3))
        ])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()

        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[1])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[2])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])

        #expect(Array(fixture.viewModel.selectedIDs) == [2, 3, 1])
    }

    @Test func changingKindFilterExitsSelectionMode() async {
        let fixture = MediaLibraryTestFixture(serverItems: [
            .loaded(.imageFixture(id: 1)),
            .loaded(.videoFixture(id: 2))
        ])
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])

        fixture.viewModel.setKind(.image)

        #expect(!fixture.viewModel.isSelectionModeActive)
        #expect(fixture.viewModel.selectedIDs.isEmpty)
    }

    @Test func settingSameKindKeepsSelection() async {
        let fixture = MediaLibraryTestFixture(serverItems: [.loaded(.imageFixture(id: 1))])
        await fixture.viewModel.load()
        fixture.viewModel.setKind(.image)
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.displayItems[0])

        fixture.viewModel.setKind(.image)

        #expect(fixture.viewModel.isSelectionModeActive)
        #expect(Array(fixture.viewModel.selectedIDs) == [1])
    }

    @Test func selectionSurvivesIncompleteReloadThatExcludesAllSelectedItems() async throws {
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
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[2])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[3])

        fixture.list.holdLoadNextPage = true
        let reloadTask = Task { await fixture.viewModel.load() }
        try await fixture.list.waitForHeldLoadNextPage()

        #expect(!fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.items.map(\.id) == [1, 2])
        #expect(Array(fixture.viewModel.selectedIDs) == [3, 4])
        #expect(fixture.viewModel.selectionToolbarTitle == "2 Images Selected")

        fixture.viewModel.startBulkShare()
        #expect(
            fixture.viewModel.bulkShareRequest?.items.map(\.sourceUrl.absoluteString) == [
                "https://example.com/media/image-3.jpg",
                "https://example.com/media/image-4.jpg"
            ]
        )
        try await waitUntil { !fixture.viewModel.isPreparingBulkShare }

        fixture.list.releaseLoadNextPage()
        await reloadTask.value
    }

    @Test func selectionSurvivesIncompleteReloadThatHoldsOnlySomeSelectedItems() async throws {
        let fixture = MediaLibraryTestFixture(
            serverItems: [
                .loaded(.imageFixture(id: 1)),
                .loaded(.imageFixture(id: 2)),
                .loaded(.videoFixture(id: 3)),
                .loaded(.imageFixture(id: 4))
            ],
            pageSize: 2
        )
        await fixture.viewModel.load()
        fixture.viewModel.enterSelectionMode()
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[0])
        fixture.viewModel.toggleSelection(for: fixture.viewModel.items[2])

        fixture.list.holdLoadNextPage = true
        let reloadTask = Task { await fixture.viewModel.load() }
        try await fixture.list.waitForHeldLoadNextPage()

        #expect(!fixture.viewModel.isLoadComplete)
        #expect(fixture.viewModel.items.map(\.id) == [1, 2])
        #expect(Array(fixture.viewModel.selectedIDs) == [1, 3])
        #expect(fixture.viewModel.selectionToolbarTitle == "2 Items Selected")

        fixture.viewModel.startBulkShare()
        #expect(
            fixture.viewModel.bulkShareRequest?.items.map(\.sourceUrl.absoluteString) == [
                "https://example.com/media/image-1.jpg",
                "https://example.com/media/video-3.mp4"
            ]
        )
        try await waitUntil { !fixture.viewModel.isPreparingBulkShare }

        fixture.list.releaseLoadNextPage()
        await reloadTask.value
    }
}
