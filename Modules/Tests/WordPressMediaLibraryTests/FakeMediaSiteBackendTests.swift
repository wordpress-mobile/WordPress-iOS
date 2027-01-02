import Foundation
import Testing
@testable import WordPressMediaLibrary

@MainActor
@Suite("FakeMediaSiteBackend")
struct FakeMediaSiteBackendTests {
    @Test func changesStreamCoalescesBurstUpdatesToOneBufferedSignal() async throws {
        let backend = FakeMediaSiteBackend()
        let list = try #require(backend.makeList(search: nil) as? FakeMediaList)
        let stream = list.changes()

        // Emit several updates before the consumer begins reading.
        list.emitChange()
        list.emitChange()
        list.emitChange()

        var received = 0
        let consumer = Task {
            for await _ in stream {
                received += 1
            }
        }
        defer { consumer.cancel() }

        try await waitUntil { received == 1 }
        await Task.yield()
        #expect(received == 1)

        consumer.cancel()
        await consumer.value
    }

    @Test func loadNextPageOvertakenByFailingRefreshThrowsAndAddsNothing() async throws {
        let items = (1...4).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        let backend = FakeMediaSiteBackend(serverItems: items, pageSize: 2)
        let list = try #require(backend.makeList(search: nil) as? FakeMediaList)

        _ = try await list.refresh()
        list.holdLoadNextPage = true
        defer { list.releaseLoadNextPage() }

        let nextPageTask = Task { try await list.loadNextPage() }
        try await list.waitForHeldLoadNextPage()

        list.refreshErrorsByCall[2] = FakeMediaBackendError.injected("refresh failed")
        await #expect(throws: FakeMediaBackendError.injected("refresh failed")) {
            _ = try await list.refresh()
        }

        list.releaseLoadNextPage()
        await #expect(throws: FakeMediaBackendError.overtakenByRefresh) {
            _ = try await nextPageTask.value
        }

        #expect(try await list.loadItems().map(\.id) == [1, 2])
    }

    @Test func updateMediaInsertsUnloadedItemIntoUnfilteredListInOrderAndSkipsSearchList() async throws {
        let items = (1...4).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        let backend = FakeMediaSiteBackend(serverItems: items, pageSize: 2)
        let libraryList = try #require(backend.makeList(search: nil) as? FakeMediaList)
        let searchList = try #require(backend.makeList(search: "image") as? FakeMediaList)

        // Library list has items 1 and 4; search list has only item 1.
        libraryList.seedStoredItems([items[0], items[3]])
        searchList.seedStoredItems([items[0]])

        // Updating item 2 inserts it between 1 and 4 in the unfiltered library list
        // and does not insert it into the search list.
        let updatedMiddle = try await backend.updateMedia(id: 2, field: .title, value: "Edited 2")
        #expect(updatedMiddle.rawTitle == "Edited 2")
        #expect(try await libraryList.loadItems().map(\.id) == [1, 2, 4])
        #expect(try await searchList.loadItems().map(\.id) == [1])

        // Updating an item older than everything loaded appends it at the end.
        let libraryPageOne = try #require(backend.makeList(search: nil) as? FakeMediaList)
        _ = try await libraryPageOne.refresh()
        _ = try await backend.updateMedia(id: 3, field: .title, value: "Edited 3")
        #expect(try await libraryPageOne.loadItems().map(\.id) == [1, 2, 3])
    }

    @Test func loadNextPageDeduplicatesItemAlreadyInsertedByUpdateMedia() async throws {
        let items = (1...4).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        let backend = FakeMediaSiteBackend(serverItems: items, pageSize: 2)
        let list = try #require(backend.makeList(search: nil) as? FakeMediaList)

        _ = try await list.refresh()
        _ = try await backend.updateMedia(id: 3, field: .title, value: "Edited 3")
        #expect(try await list.loadItems().map(\.id) == [1, 2, 3])

        let page2 = try await list.loadNextPage()

        #expect(page2 == MediaPageResult(totalItems: 4, hasMorePages: .no))
        #expect(try await list.loadItems().map(\.id) == [1, 2, 3, 4])
        #expect(try await list.loadItems()[2].media?.renderedTitle == "Edited 3")
    }

    @Test func loadItemsSupportsPerCallAndPersistentFailureInjection() async throws {
        let items = [MediaListItem.loaded(.imageFixture(id: 1))]
        let backend = FakeMediaSiteBackend(serverItems: items)
        let list = try #require(backend.makeList(search: nil) as? FakeMediaList)
        list.seedStoredItems(items)

        list.loadItemsErrorsByCall[1] = FakeMediaBackendError.injected("transient read failure")
        await #expect(throws: FakeMediaBackendError.injected("transient read failure")) {
            _ = try await list.loadItems()
        }
        #expect(try await list.loadItems().map(\.id) == [1])

        list.loadItemsError = FakeMediaBackendError.injected("persistent read failure")
        await #expect(throws: FakeMediaBackendError.injected("persistent read failure")) {
            _ = try await list.loadItems()
        }
        #expect(list.loadItemsCallCount == 3)
    }

    @Test func deleteAndUpdateSupportPerCallFailureInjection() async throws {
        let items = (1...2).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        let backend = FakeMediaSiteBackend(serverItems: items)

        backend.deleteErrorsByCall[1] = FakeMediaBackendError.injected("first delete failed")
        await #expect(throws: FakeMediaBackendError.injected("first delete failed")) {
            try await backend.deleteMedia(id: 1)
        }
        try await backend.deleteMedia(id: 1)
        #expect(backend.deleteCallCount == 2)
        #expect(backend.serverItems.map(\.id) == [2])

        backend.updateErrorsByCall[1] = FakeMediaBackendError.injected("first update failed")
        await #expect(throws: FakeMediaBackendError.injected("first update failed")) {
            _ = try await backend.updateMedia(id: 2, field: .title, value: "Updated")
        }
        let updated = try await backend.updateMedia(id: 2, field: .title, value: "Updated")
        #expect(backend.updateCallCount == 2)
        #expect(updated.rawTitle == "Updated")
    }

    @Test func updateGateHoldsCallOpenUntilReleased() async throws {
        let items = [MediaListItem.loaded(.imageFixture(id: 1, renderedTitle: "Before"))]
        let backend = FakeMediaSiteBackend(serverItems: items)
        backend.holdUpdates = true
        defer { backend.releaseAllUpdates() }

        let updateTask = Task {
            try await backend.updateMedia(id: 1, field: .title, value: "After")
        }
        try await backend.waitForHeldUpdates(count: 1)
        #expect(backend.heldUpdateIDs == [1])
        #expect(backend.serverItems.first?.media?.renderedTitle == "Before")

        backend.releaseUpdate(id: 1)
        let saved = try await updateTask.value
        #expect(saved.rawTitle == "After")
        #expect(backend.heldUpdateIDs.isEmpty)
    }

    @Test func backendEmitChangeNotifiesAllCreatedLists() async throws {
        let backend = FakeMediaSiteBackend()
        let first = try #require(backend.makeList(search: nil) as? FakeMediaList)
        let second = try #require(backend.makeList(search: "cat") as? FakeMediaList)

        var firstReceived = 0
        var secondReceived = 0
        let firstTask = Task {
            for await _ in first.changes() {
                firstReceived += 1
            }
        }
        let secondTask = Task {
            for await _ in second.changes() {
                secondReceived += 1
            }
        }
        defer {
            firstTask.cancel()
            secondTask.cancel()
        }

        try await waitUntil { first.activeChangeStreamCount == 1 && second.activeChangeStreamCount == 1 }
        backend.emitChange()
        try await waitUntil { firstReceived == 1 && secondReceived == 1 }
    }

    @Test func searchListFiltersServerItemsBySearchTextAcrossPages() async throws {
        let items: [MediaListItem] = [
            .loaded(.imageFixture(id: 1, renderedTitle: "Sunset Beach")),
            .loaded(.imageFixture(id: 2, renderedTitle: "Mountain Trail")),
            .loaded(.imageFixture(id: 3, renderedTitle: "Beach House")),
            .placeholder(id: 4),
            .loaded(.imageFixture(id: 5, renderedTitle: "Desert Beach"))
        ]
        let backend = FakeMediaSiteBackend(serverItems: items, pageSize: 2)
        let searchList = try #require(backend.makeList(search: "beach") as? FakeMediaList)

        let page1 = try await searchList.refresh()
        #expect(page1 == MediaPageResult(totalItems: 2, hasMorePages: .yes))
        #expect(try await searchList.loadItems().map(\.id) == [1, 3])

        let page2 = try await searchList.loadNextPage()
        #expect(page2 == MediaPageResult(totalItems: 3, hasMorePages: .no))
        #expect(try await searchList.loadItems().map(\.id) == [1, 3, 5])
    }

    @Test func tracksRequestCountsPerPageAndOverlappingPageRequests() async throws {
        let items = (1...3).map { MediaListItem.loaded(.imageFixture(id: Int64($0))) }
        let backend = FakeMediaSiteBackend(serverItems: items, pageSize: 1)
        let list = try #require(backend.makeList(search: nil) as? FakeMediaList)

        _ = try await list.refresh()
        _ = try await list.loadNextPage()
        #expect(list.requestCount(forPage: 1) == 1)
        #expect(list.requestCount(forPage: 2) == 1)
        #expect(list.requestCount(forPage: 3) == 0)
        #expect(!list.didOverlapPageRequests)

        list.heldPages = [3]
        let page3Task = Task { try await list.loadNextPage() }
        try await list.waitForHeldLoadNextPage()

        // Start an overlapping refresh while page 3 is still in flight.
        _ = try await list.refresh()
        #expect(list.didOverlapPageRequests)
        #expect(list.requestCount(forPage: 1) == 2)
        #expect(list.requestCount(forPage: 3) == 1)

        list.releaseLoadNextPage()
        _ = try? await page3Task.value
        #expect(list.activePageRequestCount == 0)
    }

    @Test func fetchRawTextReturnsRawTextWithoutChangingListsOrEmittingChanges() async throws {
        let item = MediaItem.imageFixture(
            id: 10,
            renderedTitle: "Tom &#038; Jerry",
            renderedCaption: "<p>Rendered caption</p>"
        )
        let raw = MediaRawText(
            rawTitle: "Tom & Jerry",
            rawCaption: "Raw <b>caption</b>",
            rawDescription: "Raw description",
            altText: "Fresh alt"
        )
        let backend = FakeMediaSiteBackend(serverItems: [.loaded(item)], rawTextByID: [10: raw])
        let list = try #require(backend.makeList(search: nil) as? FakeMediaList)
        _ = try await list.refresh()

        var receivedChange = false
        let consumer = Task {
            for await _ in list.changes() {
                receivedChange = true
            }
        }
        defer { consumer.cancel() }
        try await waitUntil { list.activeChangeStreamCount == 1 }

        let fetched = try await backend.fetchRawText(id: 10)
        await Task.yield()

        #expect(fetched == raw)
        #expect(backend.fetchRawTextCount(for: 10) == 1)
        #expect(!receivedChange)
        #expect(try await list.loadItems().first?.media?.renderedTitle == "Tom &#038; Jerry")
    }

    @Test func fetchRawTextThrowsItemNotFoundWhenRawTextWasNotConfigured() async {
        let item = MediaItem.imageFixture(id: 12, renderedTitle: "Rendered only")
        let backend = FakeMediaSiteBackend(serverItems: [.loaded(item)])

        await #expect(throws: FakeMediaBackendError.itemNotFound(12)) {
            _ = try await backend.fetchRawText(id: 12)
        }
    }

    @Test func updateMediaUpdatesRawAndWrapsRenderedCaptionInParagraph() async throws {
        let item = MediaItem.imageFixture(
            id: 11,
            renderedTitle: "Old Title",
            renderedCaption: "<p>Old Caption</p>",
            renderedDescription: "<p>Old Description</p>"
        )
        let raw = MediaRawText(
            rawTitle: "Old Title",
            rawCaption: "Old Caption",
            rawDescription: "Old Description",
            altText: "Old Alt"
        )
        let backend = FakeMediaSiteBackend(serverItems: [.loaded(item)], rawTextByID: [11: raw])

        let updated = try await backend.updateMedia(id: 11, field: .caption, value: "New <b>caption</b>")

        #expect(updated.rawCaption == "New <b>caption</b>")
        #expect(backend.rawTextByID[11]?.rawCaption == "New <b>caption</b>")
        #expect(backend.serverItems.first?.media?.renderedCaption == "<p>New <b>caption</b></p>")
    }
}
