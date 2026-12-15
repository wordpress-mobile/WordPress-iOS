import Foundation
@testable import WordPressMediaLibrary

enum FakeMediaBackendError: Error, LocalizedError, Equatable {
    case injected(String)
    case itemNotFound(Int64)
    case overtakenByRefresh

    var errorDescription: String? {
        switch self {
        case .injected(let message): return message
        case .itemNotFound(let id): return "Media item \(id) not found"
        case .overtakenByRefresh: return "Page load was overtaken by a refresh"
        }
    }
}

/// Model-based fake for `MediaSiteBackend` and `MediaList`, encoding the
/// behavior of wordpress-rs's view-context media metadata collection and media
/// service so unit tests exercise real paging and cache semantics:
///
/// 1. The list is stored. `loadItems()` returns the stored list in order, and
///    an empty list when nothing is stored. Tests can seed stored items to
///    model a warm cache from an earlier session.
/// 2. `refresh()` fetches page 1 and replaces the stored list with it, so
///    items from later pages leave. If the request fails, `refresh()` throws
///    and the stored list stays as it was.
/// 3. `loadNextPage()` appends the next page, replacing any item already
///    present in the stored list at its new page position (matching SQLite
///    `INSERT OR REPLACE` ordered by `rowid`). It fetches nothing when no
///    page is loaded yet (reporting `.yes`) or when the last page is already
///    reached (reporting `.no`).
/// 4. `totalItems` in a `MediaPageResult` is the length of the stored list
///    after the call, not the server total.
/// 5. `hasMorePages()` is `.unknown` before any page is loaded and `.unknown`
///    when the server gives no page count (`reportsPageCount == false`).
/// 6. An item can appear in the list before its data arrives (`media == nil`).
/// 7. `deleteMedia(id:)` removes the item from the server list and stored
///    lists and emits a change. `updateMedia(id:field:value:)` replaces the
///    item's data in the server list and stored lists, inserts it in order
///    into unfiltered library lists when not yet stored (matching wordpress-rs
///    `update_media_membership`), and emits a change.
/// 8. A `loadNextPage()` overtaken by a `refresh()` (even if that refresh
///    later fails) throws and adds nothing.
/// 9. Each server item can hold a `MediaRawText` beside its rendered text.
/// 10. `fetchRawText(id:)` returns the item's raw text without modifying lists
///     or emitting changes.
/// 11. `updateMedia(id:field:value:)` updates the field's raw text, updates
///     the item's rendered text (wrapping caption/description in `<p>` tags
///     and setting the rendered title directly), and applies rule 7.
///
/// When a list is created with a non-empty `search` string, paging filters
/// `serverItems` case-insensitively across rendered title, slug, source URL,
/// alt text, rendered caption, and rendered description.
@MainActor
final class FakeMediaSiteBackend: MediaSiteBackend {
    var serverItems: [MediaListItem]
    var rawTextByID: [Int64: MediaRawText]
    var pageSize: Int

    /// Created lists, in creation order.
    private(set) var lists: [FakeMediaList] = []

    // MARK: Fetch raw text controls

    /// Fails every `fetchRawText` call when set.
    var fetchRawTextError: Error?
    /// Per-call `fetchRawText` errors keyed by 1-based call index.
    var fetchRawTextErrorsByCall: [Int: Error] = [:]
    /// When true, `fetchRawText(id:)` suspends until released via
    /// `releaseFetchRawText(id:)` or `releaseAllFetchRawText()`.
    var holdFetchRawText = false

    private(set) var fetchRawTextCallCount = 0
    private(set) var fetchRawTextCountsByID: [Int64: Int] = [:]
    var heldFetchRawTextIDs: [Int64] { fetchRawTextGate.heldKeys }

    func fetchRawTextCount(for id: Int64) -> Int {
        fetchRawTextCountsByID[id, default: 0]
    }

    // MARK: Delete controls

    /// Specific item IDs whose deletes should fail.
    var failingDeleteIDs: Set<Int64> = []
    /// Error thrown for `failingDeleteIDs` or when `failAllDeletes` is true.
    var deleteError: Error = FakeMediaBackendError.injected("delete failed")
    /// Fails every delete call when true.
    var failAllDeletes = false
    /// Per-call delete errors keyed by 1-based call index.
    var deleteErrorsByCall: [Int: Error] = [:]

    /// When true, `deleteMedia(id:)` suspends until released via
    /// `releaseDelete(id:)` or `releaseAllDeletes()`.
    var holdDeletes = false

    private(set) var deleteCallCount = 0
    private(set) var activeDeleteIDs: Set<Int64> = []
    private(set) var peakConcurrentDeletes = 0
    var heldDeleteIDs: [Int64] { deleteGate.heldKeys }

    // MARK: Update controls

    /// Fails every update call when set.
    var updateError: Error?
    /// Per-call update errors keyed by 1-based call index.
    var updateErrorsByCall: [Int: Error] = [:]
    /// Optional override for the updated `MediaRawText` returned by `updateMedia`.
    var updateHandler: ((Int64, MediaEditableField, String) throws -> MediaRawText)?
    /// When true, `updateMedia(id:field:value:)` suspends until released via
    /// `releaseUpdate(id:)` or `releaseAllUpdates()`.
    var holdUpdates = false

    private(set) var updateCallCount = 0
    var heldUpdateIDs: [Int64] { updateGate.heldKeys }

    private let fetchRawTextGate = CallGate<Int64>()
    private let deleteGate = CallGate<Int64>()
    private let updateGate = CallGate<Int64>()

    init(
        serverItems: [MediaListItem] = [],
        rawTextByID: [Int64: MediaRawText] = [:],
        pageSize: Int = 100
    ) {
        self.serverItems = serverItems
        self.rawTextByID = rawTextByID
        self.pageSize = pageSize
    }

    func makeList(search: String?) -> any MediaList {
        let list = FakeMediaList(backend: self, search: search)
        lists.append(list)
        return list
    }

    /// Emits a cache change event on every list created by this backend.
    func emitChange() {
        for list in lists {
            list.emitChange()
        }
    }

    func fetchRawText(id: Int64) async throws -> MediaRawText {
        fetchRawTextCallCount += 1
        fetchRawTextCountsByID[id, default: 0] += 1
        let callIndex = fetchRawTextCallCount

        if holdFetchRawText {
            try await fetchRawTextGate.wait(for: id)
        }

        if let error = fetchRawTextErrorsByCall[callIndex] {
            throw error
        }
        if let fetchRawTextError {
            throw fetchRawTextError
        }

        guard let rawText = rawTextByID[id] else {
            throw FakeMediaBackendError.itemNotFound(id)
        }
        return rawText
    }

    func deleteMedia(id: Int64) async throws {
        deleteCallCount += 1
        let callIndex = deleteCallCount
        activeDeleteIDs.insert(id)
        peakConcurrentDeletes = max(peakConcurrentDeletes, activeDeleteIDs.count)
        defer { activeDeleteIDs.remove(id) }

        if holdDeletes {
            try await deleteGate.wait(for: id)
        }

        if let error = deleteErrorsByCall[callIndex] {
            throw error
        }
        if failAllDeletes || failingDeleteIDs.contains(id) {
            throw deleteError
        }

        serverItems.removeAll { $0.id == id }
        for list in lists {
            list.removeStoredItem(id: id)
            list.emitChange()
        }
    }

    func updateMedia(id: Int64, field: MediaEditableField, value: String) async throws -> MediaRawText {
        updateCallCount += 1
        let callIndex = updateCallCount

        if holdUpdates {
            try await updateGate.wait(for: id)
        }

        if let error = updateErrorsByCall[callIndex] {
            throw error
        }
        if let updateError {
            throw updateError
        }

        let updatedRaw: MediaRawText
        if let updateHandler {
            updatedRaw = try updateHandler(id, field, value)
        } else {
            guard let existing = serverItems.first(where: { $0.id == id })?.media else {
                throw FakeMediaBackendError.itemNotFound(id)
            }
            let currentRaw = rawTextByID[id] ?? Self.defaultRawText(from: existing)
            updatedRaw = Self.applyingRaw(field: field, value: value, to: currentRaw)
        }
        rawTextByID[id] = updatedRaw

        if let index = serverItems.firstIndex(where: { $0.id == id }),
            let existing = serverItems[index].media
        {
            let renderedValue = updatedRaw.value(for: field)
            let updatedMedia = Self.applyingRendered(field: field, value: renderedValue, to: existing)
            let updatedListItem = MediaListItem.loaded(updatedMedia)
            serverItems[index] = updatedListItem
            for list in lists {
                list.upsertStoredItem(updatedListItem)
                list.emitChange()
            }
        }
        return updatedRaw
    }

    // MARK: Fetch raw text gate controls

    func waitForHeldFetchRawText(count: Int = 1, timeout: Duration = .seconds(5)) async throws {
        try await waitUntil(timeout: timeout) {
            self.heldFetchRawTextIDs.count >= count
        }
    }

    func releaseFetchRawText(id: Int64) {
        fetchRawTextGate.release(key: id)
    }

    func releaseAllFetchRawText() {
        holdFetchRawText = false
        fetchRawTextGate.releaseAll()
    }

    // MARK: Delete gate controls

    func waitForHeldDeletes(count: Int, timeout: Duration = .seconds(5)) async throws {
        try await waitUntil(timeout: timeout) {
            self.heldDeleteIDs.count >= count
        }
    }

    func releaseDelete(id: Int64) {
        deleteGate.release(key: id)
    }

    func releaseAllDeletes() {
        holdDeletes = false
        deleteGate.releaseAll()
    }

    // MARK: Update gate controls

    func waitForHeldUpdates(count: Int = 1, timeout: Duration = .seconds(5)) async throws {
        try await waitUntil(timeout: timeout) {
            self.heldUpdateIDs.count >= count
        }
    }

    func releaseUpdate(id: Int64) {
        updateGate.release(key: id)
    }

    func releaseAllUpdates() {
        holdUpdates = false
        updateGate.releaseAll()
    }

    // MARK: Internal helpers

    private static func defaultRawText(from item: MediaItem) -> MediaRawText {
        MediaRawText(
            rawTitle: item.renderedTitle,
            rawCaption: item.renderedCaption,
            rawDescription: item.renderedDescription,
            altText: item.altText
        )
    }

    private static func applyingRaw(
        field: MediaEditableField,
        value: String,
        to raw: MediaRawText
    ) -> MediaRawText {
        MediaRawText(
            rawTitle: field == .title ? value : raw.rawTitle,
            rawCaption: field == .caption ? value : raw.rawCaption,
            rawDescription: field == .description ? value : raw.rawDescription,
            altText: field == .altText ? value : raw.altText
        )
    }

    private static func applyingRendered(field: MediaEditableField, value: String, to item: MediaItem) -> MediaItem {
        let paragraph = value.isEmpty ? "" : "<p>\(value)</p>"
        return MediaItem(
            id: item.id,
            renderedTitle: field == .title ? value : item.renderedTitle,
            slug: item.slug,
            sourceUrl: item.sourceUrl,
            mimeType: item.mimeType,
            altText: field == .altText ? value : item.altText,
            renderedCaption: field == .caption ? paragraph : item.renderedCaption,
            renderedDescription: field == .description ? paragraph : item.renderedDescription,
            dateGmt: item.dateGmt,
            detailsPayload: item.detailsPayload,
            videoPressDetails: item.videoPressDetails
        )
    }
}

@MainActor
final class FakeMediaList: MediaList {
    private unowned let backend: FakeMediaSiteBackend
    let search: String?

    private(set) var storedItems: [MediaListItem] = []
    private var currentPage: Int?
    private var totalPagesFromServer: Int?
    private var refreshEpoch = 0

    /// When false, simulates a server that omits total page counts (`hasMorePages == .unknown`).
    var reportsPageCount = true
    /// 1-based page numbers that return an empty slice even while later pages exist
    /// (models edit-context responses where the server hides non-editable items).
    var emptyPages: Set<Int> = []

    /// Errors thrown on every call when set.
    var refreshError: Error?
    var loadNextPageError: Error?
    var loadItemsError: Error?

    /// Per-call errors keyed by 1-based call index.
    var refreshErrorsByCall: [Int: Error] = [:]
    var loadNextPageErrorsByCall: [Int: Error] = [:]
    var loadItemsErrorsByCall: [Int: Error] = [:]

    /// Gate flags for holding list calls open until released.
    var holdRefresh = false
    var holdLoadNextPage = false
    var holdLoadItems = false
    /// 1-based page numbers to hold open on `refresh()` (page 1) or
    /// `loadNextPage()` (page 2+).
    var heldPages: Set<Int> = []

    private(set) var refreshCallCount = 0
    private(set) var loadNextPageCallCount = 0
    private(set) var loadItemsCallCount = 0
    /// Number of page requests sent per 1-based page number.
    private(set) var pageRequestCounts: [Int: Int] = [:]
    /// Number of currently in-flight page requests (`refresh` or `loadNextPage`).
    private(set) var activePageRequestCount = 0
    /// True if two page requests (`refresh` or `loadNextPage`) on this list
    /// were ever in flight at the same time.
    private(set) var didOverlapPageRequests = false

    private let refreshGate = CallGate<Int>()
    private let loadNextPageGate = CallGate<Int>()
    private let loadItemsGate = CallGate<Int>()
    private var changeStreams: [UUID: AsyncStream<Void>.Continuation] = [:]

    var activeChangeStreamCount: Int { changeStreams.count }
    var heldLoadNextPageCallIndices: [Int] { loadNextPageGate.heldKeys }

    func requestCount(forPage page: Int) -> Int {
        pageRequestCounts[page, default: 0]
    }

    init(backend: FakeMediaSiteBackend, search: String?) {
        self.backend = backend
        self.search = search
    }

    /// Seeds stored items as if loaded in an earlier session (before any
    /// `refresh()` call in this session).
    func seedStoredItems(_ items: [MediaListItem]) {
        storedItems = items
    }

    /// Counts a page request and records whether it overlaps another one. The
    /// caller decrements `activePageRequestCount` when its request ends.
    private func beginPageRequest(page: Int) {
        pageRequestCounts[page, default: 0] += 1
        activePageRequestCount += 1
        if activePageRequestCount > 1 {
            didOverlapPageRequests = true
        }
    }

    func refresh() async throws -> MediaPageResult {
        refreshCallCount += 1
        let callIndex = refreshCallCount
        beginPageRequest(page: 1)
        defer { activePageRequestCount -= 1 }
        // Rule 8: matches `MetadataService::begin_refresh`, which bumps the
        // list version before the fetch (even if the refresh later fails).
        refreshEpoch += 1

        if holdRefresh || heldPages.contains(1) {
            try await refreshGate.wait(for: callIndex)
        }

        if let error = refreshErrorsByCall[callIndex] {
            throw error
        }
        if let refreshError {
            throw refreshError
        }

        let slice = pageSlice(page: 1)
        storedItems = slice
        currentPage = 1
        totalPagesFromServer = reportsPageCount ? computedTotalPages() : nil

        return MediaPageResult(totalItems: storedItems.count, hasMorePages: hasMorePages())
    }

    func loadNextPage() async throws -> MediaPageResult {
        guard let loadedPage = currentPage else {
            return MediaPageResult(totalItems: storedItems.count, hasMorePages: .yes)
        }
        if hasMorePages() == .no {
            return MediaPageResult(totalItems: storedItems.count, hasMorePages: .no)
        }

        loadNextPageCallCount += 1
        let callIndex = loadNextPageCallCount
        let startingEpoch = refreshEpoch
        let nextPage = loadedPage + 1
        beginPageRequest(page: nextPage)
        defer { activePageRequestCount -= 1 }

        if holdLoadNextPage || heldPages.contains(nextPage) {
            try await loadNextPageGate.wait(for: callIndex)
        }

        if let error = loadNextPageErrorsByCall[callIndex] {
            throw error
        }
        if let loadNextPageError {
            throw loadNextPageError
        }

        // Rule 8: a refresh that overtook this page load invalidates it.
        guard refreshEpoch == startingEpoch else {
            throw FakeMediaBackendError.overtakenByRefresh
        }

        let slice = pageSlice(page: nextPage)
        let sliceIDs = Set(slice.map(\.id))
        storedItems.removeAll { sliceIDs.contains($0.id) }
        storedItems.append(contentsOf: slice)
        currentPage = nextPage
        totalPagesFromServer = reportsPageCount ? computedTotalPages() : nil

        return MediaPageResult(totalItems: storedItems.count, hasMorePages: hasMorePages())
    }

    func hasMorePages() -> MediaMorePages {
        guard let currentPage, let totalPages = totalPagesFromServer else {
            return .unknown
        }
        return currentPage < totalPages ? .yes : .no
    }

    func loadItems() async throws -> [MediaListItem] {
        loadItemsCallCount += 1
        let callIndex = loadItemsCallCount

        if holdLoadItems {
            try await loadItemsGate.wait(for: callIndex)
        }

        if let error = loadItemsErrorsByCall[callIndex] {
            throw error
        }
        if let loadItemsError {
            throw loadItemsError
        }
        return storedItems
    }

    func changes() -> AsyncStream<Void> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            changeStreams[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.changeStreams.removeValue(forKey: id)
                }
            }
        }
    }

    func emitChange() {
        for continuation in changeStreams.values {
            continuation.yield()
        }
    }

    func waitForHeldRefresh(timeout: Duration = .seconds(5)) async throws {
        try await waitUntil(timeout: timeout) {
            self.refreshGate.isHeld
        }
    }

    func releaseRefresh() {
        holdRefresh = false
        heldPages.remove(1)
        refreshGate.releaseAll()
    }

    func waitForHeldLoadNextPage(timeout: Duration = .seconds(5)) async throws {
        try await waitUntil(timeout: timeout) {
            self.loadNextPageGate.isHeld
        }
    }

    func releaseHeldLoadNextPage(callIndex: Int) {
        loadNextPageGate.release(key: callIndex)
    }

    func releaseLoadNextPage() {
        holdLoadNextPage = false
        heldPages = heldPages.filter { $0 <= 1 }
        loadNextPageGate.releaseAll()
    }

    func waitForHeldLoadItems(timeout: Duration = .seconds(5)) async throws {
        try await waitUntil(timeout: timeout) {
            self.loadItemsGate.isHeld
        }
    }

    func releaseLoadItems() {
        holdLoadItems = false
        loadItemsGate.releaseAll()
    }

    // MARK: Backend mutation hooks

    fileprivate func removeStoredItem(id: Int64) {
        storedItems.removeAll { $0.id == id }
    }

    fileprivate func upsertStoredItem(_ item: MediaListItem) {
        if let index = storedItems.firstIndex(where: { $0.id == item.id }) {
            storedItems[index] = item
            return
        }
        // Under active search, wordpress-rs skips inserting items not already in
        // the list because search relevance ordering is non-deterministic.
        guard search == nil else { return }

        if let serverIndex = backend.serverItems.firstIndex(where: { $0.id == item.id }) {
            let laterServerIDs = Set(backend.serverItems[(serverIndex + 1)...].map(\.id))
            if let insertIndex = storedItems.firstIndex(where: { laterServerIDs.contains($0.id) }) {
                storedItems.insert(item, at: insertIndex)
                return
            }
        }
        storedItems.append(item)
    }

    // MARK: Paging helpers

    private func matchingServerItems() -> [MediaListItem] {
        guard let query = search?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            return backend.serverItems
        }
        return backend.serverItems.filter { item in
            guard let media = item.media else { return false }
            let fields = [
                media.renderedTitle,
                media.slug,
                media.sourceUrl,
                media.altText,
                media.renderedCaption,
                media.renderedDescription
            ]
            return fields.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private func computedTotalPages() -> Int {
        let items = matchingServerItems()
        guard !items.isEmpty, backend.pageSize > 0 else { return 0 }
        return (items.count + backend.pageSize - 1) / backend.pageSize
    }

    private func pageSlice(page: Int) -> [MediaListItem] {
        guard !emptyPages.contains(page), backend.pageSize > 0 else { return [] }
        let items = matchingServerItems()
        let start = (page - 1) * backend.pageSize
        guard start < items.count else { return [] }
        let end = min(start + backend.pageSize, items.count)
        return Array(items[start..<end])
    }
}

@MainActor
private final class CallGate<Key: Equatable> {
    private(set) var heldKeys: [Key] = []
    private var waiters: [(key: Key, token: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    var isHeld: Bool { !waiters.isEmpty }

    func wait(for key: Key) async throws {
        let token = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                heldKeys.append(key)
                waiters.append((key: key, token: token, continuation: continuation))
            }
            try Task.checkCancellation()
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let index = self.waiters.firstIndex(where: { $0.token == token }) {
                    let waiter = self.waiters.remove(at: index)
                    if let heldIndex = self.heldKeys.firstIndex(of: waiter.key) {
                        self.heldKeys.remove(at: heldIndex)
                    }
                    waiter.continuation.resume(throwing: CancellationError())
                }
            }
        }
    }

    func release(key: Key) {
        heldKeys.removeAll { $0 == key }
        let matching = waiters.filter { $0.key == key }
        waiters.removeAll { $0.key == key }
        for waiter in matching {
            waiter.continuation.resume()
        }
    }

    func releaseAll() {
        let pending = waiters
        waiters.removeAll()
        heldKeys.removeAll()
        for waiter in pending {
            waiter.continuation.resume()
        }
    }
}
