import Combine
import Foundation
import OrderedCollections
import SwiftUI
import WordPressAPI
import WordPressAPIInternal
import WordPressCore

/// App-target switches that gate which library and detail screen affordances
/// are available. Public so app-side routing can populate it without going
/// through the (internal) view model type.
public struct MediaLibraryCapabilities: Equatable, Sendable {
    public let supportsAltEditing: Bool
    public let supportsMetadataEditing: Bool
    public let supportsDeletion: Bool
    public let supportsUpload: Bool

    public init(
        supportsAltEditing: Bool,
        supportsMetadataEditing: Bool,
        supportsDeletion: Bool,
        supportsUpload: Bool
    ) {
        self.supportsAltEditing = supportsAltEditing
        self.supportsMetadataEditing = supportsMetadataEditing
        self.supportsDeletion = supportsDeletion
        self.supportsUpload = supportsUpload
    }
}

/// Backs a single media grid: the library (no query) or one search query.
/// Owns exactly one list. The library instance also drives the client-side
/// `kind` filter; the search instance leaves `kind` nil, so its `displayItems`
/// equals `items`.
@MainActor
final class MediaLibraryViewModel: ObservableObject {
    private let tracker: any MediaTracker
    private let backend: any MediaSiteBackend
    private let list: any MediaList
    let uploader: MediaUploader?
    let webPageFactory: any MediaDetailWebPageFactory
    let shareService: any MediaDetailShareService
    let noticePresenter: any MediaNoticePresenting
    let mediaHost: any MediaLibraryMediaHost
    let videoPressURLSource: any VideoPressURLSource
    let detailCapabilities: MediaLibraryCapabilities
    private let requiresOriginalImageFiles: Bool
    private var pendingInitialAction: MediaLibraryInitialAction?

    /// Whether the signed-in user may add media to this library.
    /// Gates the Add menu and any future entry point that starts an upload.
    var canAddMedia: Bool { detailCapabilities.supportsUpload }

    /// Whether an unconsumed initial action is still waiting to run.
    var hasPendingInitialAction: Bool { pendingInitialAction != nil }

    /// Consumes and returns the one-time initial action when the user can add
    /// media. The first call always clears the action, including when
    /// `canAddMedia` is false.
    func takeInitialAction() -> MediaLibraryInitialAction? {
        let action = pendingInitialAction
        pendingInitialAction = nil
        guard canAddMedia else { return nil }
        return action
    }

    /// Caches the most-recent `MediaItem` per item id so `makeDetailVM(for:)`
    /// can hand the detail screen a resolved value without re-fetching.
    /// Rebuilt on every `loadItems` snapshot.
    private var resolvedMediaByID: [Int64: MediaItem] = [:]

    @Published private(set) var bannerSummary: BannerSummary?
    @Published private(set) var uploadsScreenItems: [UploadRowItem] = []

    private var uploaderObserverTask: Task<Void, Never>?

    struct BannerSummary: Equatable {
        let pendingCount: Int
        let failedCount: Int
    }

    struct UploadRowItem: Identifiable, Equatable {
        enum Mode: Equatable {
            case uploading(Progress)
            case failed(message: String, isRetryable: Bool)
        }
        let id: UUID
        let displayName: String
        let kind: MediaKind
        let localFileURL: URL?
        let mode: Mode
    }

    @Published private(set) var items: [MediaGridItem] = []
    /// Stored, derived from `items` + `kind`. Recomputed only in
    /// `applyLoadedItems(_:)` and `setKind(_:)` so the grid never re-filters
    /// during `body` evaluation.
    @Published private(set) var displayItems: [MediaGridItem] = []
    @Published private(set) var kind: MediaKind?
    @Published private(set) var error: Error?
    @Published private(set) var isLoadComplete = false

    // MARK: - Selection state (M5)

    @Published private(set) var isSelectionModeActive: Bool = false

    /// Insertion-ordered set of selected media ids. Read by the view for
    /// badge state, by `selectionToolbarTitle`, and by the bulk-action
    /// methods. Iteration order is consumed by bulk share to preserve the
    /// user's tap order when assembling the activity items.
    @Published private(set) var selectedIDs = OrderedSet<Int64>()

    /// In-flight delete markers, dims + spinners + disables hit testing
    /// on the corresponding cells. Cleared inside `performDelete`'s `defer`
    /// (both success and failure paths) for pagination safety.
    @Published private(set) var pendingDeleteIDs: Set<Int64> = []

    /// Identity for the currently-active bulk-share download, which runs in
    /// the VM-owned `bulkShareTask` so it survives the view leaving the
    /// window (e.g. a tab switch); `exitSelectionMode()` cancels it
    /// explicitly. The preparing-vs-idle UI state is derived from this (see
    /// `isPreparingBulkShare`), so the two can never drift out of lockstep.
    @Published private(set) var bulkShareRequest: BulkShareRequest?

    /// Owns the bulk-share download so its lifetime is the view model's,
    /// not the view's; a view-lifetime `.task` would be cancelled by any
    /// disappearance and silently drop the preparation.
    private var bulkShareTask: Task<Void, Never>?

    /// True while a bulk-share download is in flight. Derived from
    /// `bulkShareRequest` so there is a single source of truth.
    var isPreparingBulkShare: Bool { bulkShareRequest != nil }

    /// Activity-sheet payload. Set by `performBulkShare` on success;
    /// presented by `ShareSheetPresenter`. Nilled in `reportShareDismissed` or
    /// `exitSelectionMode`. Cleanup chokepoint: whatever payload leaves this
    /// slot gets its temp files released. Every dismissal path nils (or
    /// replaces) the property, including the one that bypasses the activity
    /// controller entirely: `ShareSheetPresenter` dismisses the sheet without
    /// firing `completionWithItemsHandler` when the payload is cleared, so no
    /// completion-side cleanup can run.
    @Published private(set) var sharePayload: MediaDetailViewModel.SharePayload? {
        didSet {
            if let oldValue, oldValue.id != sharePayload?.id {
                oldValue.cleanupTemporaryFiles()
            }
        }
    }

    /// Bulk-delete failure message, presented as an alert. Set when the
    /// confirmed delete fails wholesale or partially; cleared by the view.
    @Published var bulkDeleteErrorMessage: String?

    /// Bulk-share failure message, presented as an alert. Set when the share
    /// download fails or no selected item can be prepared; cleared by the view.
    @Published var bulkShareErrorMessage: String?

    /// Toggle-time payload snapshot, keyed by media id. Survives
    /// `loadItems` rebuilds of `resolvedMediaByID`, so a selection that
    /// spans pages remains shareable after a page-1 refresh. Not
    /// `@Published`; the view never reads it directly. Bulk-share-item
    /// construction reads it.
    private var selectedMediaSnapshots: [Int64: MediaItem] = [:]

    /// V1 parity title: five variants for empty / image-singular / image-plural
    /// / item-singular / item-plural. Reads `selectedMediaSnapshots` for the
    /// image-vs-mixed decision so the lookup is cheap and survives refresh.
    var selectionToolbarTitle: String {
        let count = selectedIDs.count
        if count == 0 { return Strings.selectionTitleEmpty }
        if allSelectedAreImages {
            let template = count == 1 ? Strings.selectionTitleImageSingular : Strings.selectionTitleImagePlural
            return String.localizedStringWithFormat(template, count)
        }
        let template = count == 1 ? Strings.selectionTitleItemSingular : Strings.selectionTitleItemPlural
        return String.localizedStringWithFormat(template, count)
    }

    private var allSelectedAreImages: Bool {
        guard !selectedIDs.isEmpty else { return false }
        return selectedIDs.allSatisfy { id in
            selectedMediaSnapshots[id]?.mimeType.hasPrefix("image/") == true
        }
    }

    struct BulkShareRequest: Identifiable {
        let id = UUID()
        let items: [DownloadableMediaItem]
    }

    /// Identifies which request initiated a load, so future error-handling
    /// (such as posting a notice only for a failed pull to refresh) can tell
    /// user-initiated refreshes apart from automatic loads.
    enum LoadTrigger: Equatable {
        case loadIfNeeded
        case refresh
    }

    @MainActor
    private final class ActiveLoad {
        let id: Int
        let trigger: LoadTrigger
        var isStopped = false

        init(id: Int, trigger: LoadTrigger) {
            self.id = id
            self.trigger = trigger
        }
    }

    @MainActor
    private final class WeakViewModelBox {
        weak var value: MediaLibraryViewModel?

        init(_ value: MediaLibraryViewModel) {
            self.value = value
        }
    }

    private static var nextLogInstanceID = 0

    /// The view model owns at most one running load at a time so view-task
    /// cancellation (SwiftUI's pull-to-refresh action, pushing a detail
    /// screen, switching tabs) cannot cut a load short. A replacement waits
    /// for the stopped load's in-flight page request to end before starting
    /// page 1, so page requests on one list never overlap.
    private var activeLoad: ActiveLoad?
    /// Trigger for a single replacement waiting on the current stopped load to
    /// finish its in-flight call. Multiple replacements arriving while it
    /// unwinds coalesce into one load.
    private var pendingReplacementTrigger: LoadTrigger?
    /// Set by `stop()` when the grid is gone for good. Prevents any further
    /// loads from starting.
    private var isStopped = false
    private var nextLoadID = 0
    private var loadWaiters: [CheckedContinuation<Void, Never>] = []
    /// Identifies this view model in log lines, such as `library#3` or
    /// `search#4`. Never contains the search text.
    private let logID: String
    private let pageShiftMonitor: MediaPageShiftMonitor
    /// The monitor's generation when the latest load started.
    private var loadedPageShiftGeneration = 0

    /// The request that started the currently running load, if any.
    var activeLoadTrigger: LoadTrigger? { activeLoad?.trigger }
    /// Whether a replacement load is queued behind the current stopped load.
    var hasPendingReplacement: Bool { pendingReplacementTrigger != nil }
    /// Number of callers currently suspended waiting for the running load.
    var loadWaiterCount: Int { loadWaiters.count }

    /// Pure type-filter, extracted so it can be unit-tested directly with
    /// fixture items. Unknown-kind items (`kind == nil`) match no specific
    /// type, so they appear only under "All".
    static func applyingKindFilter(_ items: [MediaGridItem], kind: MediaKind?) -> [MediaGridItem] {
        guard let kind else { return items }
        return items.filter { $0.kind == kind }
    }

    // MARK: Empty-state / overlay signals

    var shouldDisplayInitialLoading: Bool {
        items.isEmpty && !isLoadComplete && error == nil
    }
    var shouldDisplayEmpty: Bool {
        kind == nil && isLoadComplete && items.isEmpty && error == nil
    }
    var shouldDisplayFilterEmpty: Bool {
        kind != nil && isLoadComplete && displayItems.isEmpty && error == nil
    }
    func errorToDisplay() -> Error? {
        items.isEmpty ? error : nil
    }

    // MARK: Init

    /// Builds the list from `backend`: the library when `search` is nil, a
    /// search list otherwise. `pageShiftMonitor` has no default so production
    /// call sites pass `.shared` explicitly and unit tests pass a fresh
    /// monitor without sharing process-wide state. The `uploader` is wired
    /// only for the library instance; search instances leave it nil and never
    /// surface the upload banner or queue. The detail wiring is passed for
    /// both, so search results can push detail too.
    init(
        backend: any MediaSiteBackend,
        pageShiftMonitor: MediaPageShiftMonitor,
        tracker: any MediaTracker,
        search: String? = nil,
        uploader: MediaUploader? = nil,
        webPageFactory: any MediaDetailWebPageFactory,
        shareService: any MediaDetailShareService,
        noticePresenter: any MediaNoticePresenting,
        mediaHost: any MediaLibraryMediaHost,
        videoPressURLSource: any VideoPressURLSource,
        capabilities: MediaLibraryCapabilities,
        initialAction: MediaLibraryInitialAction? = nil
    ) {
        Self.nextLogInstanceID += 1
        self.logID = "\(search == nil ? "library" : "search")#\(Self.nextLogInstanceID)"
        self.tracker = tracker
        self.backend = backend
        self.list = backend.makeList(search: search)
        self.pageShiftMonitor = pageShiftMonitor
        self.uploader = uploader
        self.webPageFactory = webPageFactory
        self.shareService = shareService
        self.noticePresenter = noticePresenter
        self.mediaHost = mediaHost
        self.videoPressURLSource = videoPressURLSource
        self.detailCapabilities = capabilities
        self.requiresOriginalImageFiles = mediaHost.requiresOriginalImageFiles
        self.pendingInitialAction = initialAction
        startUploaderObserver()
    }

    /// Subscribes weakly so a navigated-away view model deallocates instead
    /// of being kept alive by the stream loop. The publisher replays the
    /// current snapshot to the new subscriber before emitting transitions.
    private func startUploaderObserver() {
        guard let uploader else { return }
        let publisher = uploader.statePublisher
        uploaderObserverTask = Task { [weak self] in
            for await state in publisher.values {
                guard !Task.isCancelled else { return }
                guard let self else { return }
                self.applyUploaderState(state)
            }
        }
    }

    deinit {
        uploaderObserverTask?.cancel()
    }

    @MainActor
    private func applyUploaderState(_ state: UploaderState) {
        if state.isEmpty {
            bannerSummary = nil
        } else {
            bannerSummary = BannerSummary(
                pendingCount: state.pendingCount,
                failedCount: state.failedCount
            )
        }
        // `state.entries` preserves submission order across pending/failed
        // transitions, so the Uploads-screen row stays put when an
        // in-flight upload fails (or a failed row is retried).
        uploadsScreenItems = state.entries.map { entry in
            switch entry {
            case .pending(let p):
                return UploadRowItem(
                    id: p.id,
                    displayName: p.displayName,
                    kind: p.kind,
                    localFileURL: p.localFileURL,
                    mode: .uploading(p.progress)
                )
            case .failed(let f):
                return UploadRowItem(
                    id: f.id,
                    displayName: f.displayName,
                    kind: f.kind,
                    localFileURL: f.localFileURL,
                    mode: .failed(message: f.errorMessage, isRetryable: f.isRetryable)
                )
            }
        }
    }

    func enqueue(sources: [UploadSource]) async {
        guard let uploader else { return }
        for source in sources {
            let resolvedSource = analyticsSourceFor(source: source)
            tracker.track(.mediaLibraryAdded(source: resolvedSource, kind: source.estimatedKind))
        }
        await uploader.enqueue(sources: sources)
    }

    func cancelUpload(_ id: UUID) async {
        await uploader?.cancel(id)
    }

    func retryUpload(_ id: UUID) async {
        guard let uploader else { return }
        tracker.track(.mediaLibraryUploadRetried)
        await uploader.retry(id)
    }

    func removeUpload(_ id: UUID) async {
        await uploader?.remove(id)
    }

    func cancelAllUploads() async { await uploader?.cancelAllPending() }

    func retryAllUploads() async {
        guard let uploader else { return }
        let retryable = uploadsScreenItems.contains { row in
            if case .failed(_, let isRetryable) = row.mode { return isRetryable }
            return false
        }
        guard retryable else { return }
        tracker.track(.mediaLibraryUploadRetried)
        await uploader.retryAllFailed()
    }

    func removeAllFailedUploads() async { await uploader?.removeAllFailed() }

    private func analyticsSourceFor(source: UploadSource) -> MediaUploadSource {
        switch source {
        case .photoLibrary: return .photoLibrary
        case .cameraImage, .cameraVideo: return .camera
        // Only the block editor creates .localFile, and it uploads without
        // this view model.
        case .file, .localFile: return .otherApps
        case .imagePlayground: return .imagePlayground
        case .remoteURL:
            // Stock Photos is the only external picker that produces .remoteURL.
            return .stockPhotos
        }
    }

    // MARK: Filter mutator

    func setKind(_ newKind: MediaKind?) {
        guard kind != newKind else { return }
        if isSelectionModeActive {
            exitSelectionMode()
        }
        withAnimation {
            kind = newKind
            displayItems = Self.applyingKindFilter(items, kind: newKind)
        }
        tracker.track(.mediaLibraryFilterChanged(kind: newKind))
    }

    // MARK: - Selection mode (M5)

    func enterSelectionMode() {
        pendingInitialAction = nil
        isSelectionModeActive = true
    }

    func exitSelectionMode() {
        // Cancel the in-flight bulk-share download and nil bulkShareRequest
        // (which also flips isPreparingBulkShare back to false). Nils
        // sharePayload too, closing the race where downloads finish and the
        // activity sheet is about to present when the user taps Done.
        bulkShareTask?.cancel()
        bulkShareTask = nil
        bulkShareRequest = nil
        sharePayload = nil
        isSelectionModeActive = false
        selectedIDs.removeAll()
        selectedMediaSnapshots.removeAll()
    }

    /// Toggles the item's id in `selectedIDs` and captures/clears its
    /// payload snapshot in `selectedMediaSnapshots`. No-op for items where
    /// `canOpenDetail` returns false (placeholders, error rows without
    /// cached payload). Reads `resolvedMediaByID[item.id]` for the snapshot
    /// payload at toggle time; that payload then survives subsequent
    /// refreshes / pagination changes that mutate `resolvedMediaByID`.
    func toggleSelection(for item: MediaGridItem) {
        guard let media = resolvedMediaByID[item.id] else { return }
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
            selectedMediaSnapshots[item.id] = nil
        } else {
            selectedIDs.append(item.id)
            selectedMediaSnapshots[item.id] = media
        }
    }

    // MARK: - Bulk delete (M5)

    /// Fire-and-forget bulk delete. Selection mode exits immediately on
    /// confirm; per-cell dim+spinner indicates in-flight deletes. Both
    /// success and failure clear the pending marker in `performDelete`'s
    /// `defer` for pagination safety. A wholesale or partial failure surfaces
    /// `bulkDeleteErrorMessage` (the detail screen has an equivalent
    /// delete-failure alert).
    func confirmBulkDelete() async {
        let ids = Array(selectedIDs)
        guard !ids.isEmpty else { return }

        pendingDeleteIDs.formUnion(ids)
        exitSelectionMode()

        let deleteBatch = pageShiftMonitor.beginDeletes()
        let successCount = await withTaskGroup(of: Bool.self) { group in
            let maxConcurrent = 3
            var iterator = ids.makeIterator()

            func submit(_ id: Int64) {
                group.addTask { [weak self] in
                    await self?.performDelete(id: id) ?? false
                }
            }
            for _ in 0..<maxConcurrent {
                if let id = iterator.next() { submit(id) }
            }

            var successes = 0
            while let didSucceed = await group.next() {
                if didSucceed { successes += 1 }
                if let id = iterator.next() { submit(id) }
            }
            return successes
        }

        if successCount > 0 {
            tracker.track(.mediaLibraryDeletedItems(count: successCount))
        }
        if successCount < ids.count {
            bulkDeleteErrorMessage = Strings.selectionDeleteFailedMessage
        }
        pageShiftMonitor.endDeletes(deleteBatch, anySucceeded: successCount > 0)
    }

    /// One delete attempt. Returns `true` on success. `defer` clears the
    /// pending marker on both paths synchronously. `MediaLibraryViewModel`
    /// is `@MainActor`, so direct mutation is safe; no nested Task is needed.
    private func performDelete(id: Int64) async -> Bool {
        defer { pendingDeleteIDs.remove(id) }
        do {
            try await backend.deleteMedia(id: id)
            // The delete has already removed the item from the list's store.
            // Read it now, before the marker clears, so the tile leaves the
            // grid while still dimmed; otherwise it showed undimmed until the
            // observer's batched reload removed it.
            await reload()
            return true
        } catch {
            Loggers.mediaLibrary.error("Bulk delete failed for id \(id): \(error)")
            return false
        }
    }

    // MARK: - Bulk share (M5)

    /// Starts a bulk-share preparation. Builds `DownloadableMediaItem`s
    /// from `selectedMediaSnapshots` (NOT `resolvedMediaByID`, the snapshot
    /// map survives refresh and pagination). Preflight keeps only items with
    /// an absolute http/https URL with a host. Fires
    /// `.siteMediaShareTapped(count:)` before the download starts, using the
    /// actually-prepared count.
    func startBulkShare() {
        guard !selectedIDs.isEmpty, !isPreparingBulkShare else { return }
        let ids = Array(selectedIDs)
        let items: [DownloadableMediaItem] = ids.compactMap { id in
            guard let media = selectedMediaSnapshots[id],
                let url = URL(string: media.sourceUrl),
                let scheme = url.scheme?.lowercased(),
                scheme == "http" || scheme == "https",
                url.host?.isEmpty == false
            else { return nil }
            return DownloadableMediaItem(
                sourceUrl: url,
                mimeType: media.mimeType,
                suggestedFilename: MediaShareFilename.suggested(for: media)
            )
        }

        // When no selected item yields a shareable URL the tap would otherwise
        // do nothing (no spinner, no sheet); surface an alert instead. A partial
        // drop still proceeds: the activity sheet shows the prepared subset, which
        // is its own feedback.
        guard !items.isEmpty else {
            Loggers.mediaLibrary.warning(
                "Bulk share: tap produced 0 preparable items from \(ids.count) selected ids"
            )
            bulkShareErrorMessage = Strings.selectionShareNothingMessage
            return
        }

        if items.count != ids.count {
            Loggers.mediaLibrary.warning(
                "Bulk share: \(ids.count - items.count) selected items dropped (missing snapshot or unparseable sourceUrl); proceeding with \(items.count)"
            )
        }
        tracker.track(.siteMediaShareTapped(count: items.count))
        let request = BulkShareRequest(items: items)
        bulkShareRequest = request
        // The handle is deliberately not cleared on completion: a stale
        // task's trailing write could clobber a newer task's handle and
        // leave it uncancellable, while a finished task kept around is
        // inert (cancelling it is a no-op). The next share or exit
        // overwrites it.
        bulkShareTask = Task { [weak self] in
            await self?.performBulkShare(request)
        }
    }

    /// Runs the bulk-share download inside the VM-owned `bulkShareTask`;
    /// `exitSelectionMode()` cancels it. Cleanup and `sharePayload`
    /// publication are request-id-scoped: a stale cancelled task that
    /// unwinds after a newer request started will NOT clobber the newer
    /// request's state.
    private func performBulkShare(_ request: BulkShareRequest) async {
        defer {
            if bulkShareRequest?.id == request.id {
                bulkShareRequest = nil
            }
        }
        do {
            let result = try await shareService.downloadForSharing(items: request.items)
            guard !Task.isCancelled, bulkShareRequest?.id == request.id else {
                result.cleanup?()
                return
            }
            sharePayload = .init(urls: result.urls, cleanup: result.cleanup)
        } catch is CancellationError {
            // expected, Done cancelled mid-download
        } catch let urlError as URLError where urlError.code == .cancelled {
            // URLSession surfaces cancellation as URLError(.cancelled), not CancellationError
        } catch {
            // The download is an atomic batch (one failure discards the whole
            // batch dir), so surface the failure instead of silently reverting
            // the spinner to the share icon, mirroring the detail screen's
            // share-failure alert.
            Loggers.mediaLibrary.error("Bulk share download failed: \(error)")
            if bulkShareRequest?.id == request.id {
                bulkShareErrorMessage = error.localizedDescription
            }
        }
    }

    /// Called from the activity controller's `completionWithItemsHandler`.
    /// Takes the payload the sheet actually presented (captured by the sheet
    /// content closure) so a swipe-dismiss that nils the published binding
    /// first can't make the identity check match a different payload. The
    /// actual temp-file release happens in `sharePayload`'s `didSet`.
    /// V1 bulk parity: completed share exits selection mode; cancelled
    /// activity sheet keeps selection intact for retry. Neither path fires
    /// `.mediaLibrarySharedItemLink`; that event is V1-single-item only.
    func reportShareDismissed(_ payload: MediaDetailViewModel.SharePayload, completed: Bool) {
        if sharePayload?.id == payload.id {
            sharePayload = nil
        }
        if completed {
            exitSelectionMode()
        }
    }

    func isSelected(_ item: MediaGridItem) -> Bool {
        selectedIDs.contains(item.id)
    }

    // MARK: Load (eager)

    /// Starts a fresh load from page 1, replacing any running load.
    ///
    /// Rules when a request arrives:
    /// - After `stop()`: does nothing and returns immediately.
    /// - No load running: starts a load.
    /// - A load is running: stops it (its in-flight page request finishes
    ///   without changing view state) and starts one replacement from page 1
    ///   once that call ends.
    ///
    /// Waits until the view model has no running load (including across any
    /// replacement). Cancelling the caller's task does not stop the load or
    /// end the wait early, so SwiftUI's pull-to-refresh spinner stays visible
    /// until the full load finishes.
    func refresh() async {
        guard !isStopped else { return }
        requestRefresh()
        await waitForLoadToFinish()
    }

    /// Starts or joins a load according to the current load and page-shift
    /// state (see `MediaPageShiftMonitor`).
    ///
    /// Rules when a request arrives:
    /// - After `stop()`: does nothing and returns immediately.
    /// - No load running: starts a load if the last load did not complete or a
    ///   delete has shifted pages since the last load started; otherwise does
    ///   nothing.
    /// - A load is running: joins it without sending a new page-1 request,
    ///   unless a delete has shifted pages since it started, in which case it
    ///   replaces the running load.
    ///
    /// A view's task cancelling (such as pushing a detail screen or switching
    /// tabs) does not stop the view-model-owned load; returning to the grid
    /// joins the still-running load or skips work if it already completed.
    func loadIfNeeded() async {
        guard requestLoadIfNeeded() else { return }
        await waitForLoadToFinish()
    }

    /// Alias for `refresh()`, kept so existing view-model tests pass without
    /// change. Views must call `refresh()` or `loadIfNeeded()` directly.
    func load() async {
        await refresh()
    }

    /// Ends the view model's load lifetime when its grid is gone for good (the
    /// Media screen is popped, a search query is replaced, or search ends).
    ///
    /// Stops any running load after its in-flight page request, drops any
    /// queued replacement, resumes all waiting requests immediately, and makes
    /// future load requests no-ops.
    func stop() {
        guard !isStopped else { return }
        isStopped = true
        pendingReplacementTrigger = nil
        if let activeLoad {
            activeLoad.isStopped = true
            Loggers.mediaLibrary.debug(
                "[\(self.logID)] load #\(activeLoad.id) stopped by end-of-life"
            )
        } else {
            Loggers.mediaLibrary.debug(
                "[\(self.logID)] stopped by end-of-life (idle)"
            )
        }
        resumeLoadWaiters()
    }

    private func requestRefresh() {
        guard let activeLoad else {
            startLoad(trigger: .refresh)
            return
        }
        if !activeLoad.isStopped {
            activeLoad.isStopped = true
            Loggers.mediaLibrary.debug(
                "[\(self.logID)] load #\(activeLoad.id) replaced by refresh"
            )
        }
        pendingReplacementTrigger = .refresh
    }

    @discardableResult
    private func requestLoadIfNeeded() -> Bool {
        guard !isStopped else { return false }
        let hasPageShift = loadedPageShiftGeneration != pageShiftMonitor.generation
        if let activeLoad {
            if hasPageShift, !activeLoad.isStopped {
                activeLoad.isStopped = true
                // The replacement keeps the running load's trigger, so a
                // replaced pull to refresh stays a `.refresh`.
                pendingReplacementTrigger = activeLoad.trigger
                Loggers.mediaLibrary.debug(
                    "[\(self.logID)] load #\(activeLoad.id) replaced by page shift"
                )
            }
            return true
        }
        guard !isLoadComplete || hasPageShift else { return false }
        startLoad(trigger: .loadIfNeeded)
        return true
    }

    private func startLoad(trigger: LoadTrigger) {
        nextLoadID += 1
        let load = ActiveLoad(id: nextLoadID, trigger: trigger)
        activeLoad = load
        pageShiftMonitor.loadStarted()
        loadedPageShiftGeneration = pageShiftMonitor.generation
        error = nil
        isLoadComplete = false

        Loggers.mediaLibrary.debug(
            "[\(self.logID)] load #\(load.id) started (\(trigger))"
        )

        let list = self.list
        let monitor = self.pageShiftMonitor
        let logID = self.logID
        let owner = WeakViewModelBox(self)

        // The task never holds a strong reference to `self` across an `await`
        // so the view model can deallocate after `stop()` while an in-flight
        // page call finishes; `monitor` is captured directly so its bracket
        // always closes once when that call ends.
        Task { @MainActor in
            defer {
                monitor.loadEnded()
                owner.value?.loadDidFinish(load)
            }
            await Self.runLoad(load, owner: owner, list: list, logID: logID)
        }
    }

    private static func runLoad(
        _ load: ActiveLoad,
        owner: WeakViewModelBox,
        list: any MediaList,
        logID: String
    ) async {
        guard !load.isStopped, owner.value != nil, await showStoredItems(for: load, owner: owner, list: list) else {
            logStoppedLoadEnded(load, logID: logID)
            return
        }

        do {
            Loggers.mediaLibrary.debug("[\(logID)] load #\(load.id) requesting page 1")
            var result = try await list.refresh()
            guard !load.isStopped, await showStoredItems(for: load, owner: owner, list: list) else {
                logStoppedLoadEnded(load, logID: logID)
                return
            }

            var page = 1
            while list.hasMorePages() != .no {
                guard !load.isStopped, owner.value != nil else {
                    logStoppedLoadEnded(load, logID: logID)
                    return
                }
                let previousTotal = result.totalItems
                page += 1
                Loggers.mediaLibrary.debug("[\(logID)] load #\(load.id) requesting page \(page)")
                result = try await list.loadNextPage()
                guard !load.isStopped, await showStoredItems(for: load, owner: owner, list: list) else {
                    logStoppedLoadEnded(load, logID: logID)
                    return
                }
                if result.hasMorePages == .no || result.totalItems <= previousTotal {
                    break
                }
            }

            guard !load.isStopped else {
                logStoppedLoadEnded(load, logID: logID)
                return
            }
            owner.value?.completeLoad(load)
        } catch {
            guard !load.isStopped else {
                logStoppedLoadEnded(load, logID: logID)
                return
            }
            owner.value?.failLoad(load, error: error)
        }
    }

    /// Shows the stored list, unless the load stopped while reading it.
    /// Returns whether the load goes on: false when it is stopped or the view
    /// model is gone.
    private static func showStoredItems(
        for load: ActiveLoad,
        owner: WeakViewModelBox,
        list: any MediaList
    ) async -> Bool {
        if let items = await fetchStoredItems(from: list), !load.isStopped {
            owner.value?.applyLoadedItems(items)
        }
        return !load.isStopped && owner.value != nil
    }

    private static func logStoppedLoadEnded(_ load: ActiveLoad, logID: String) {
        Loggers.mediaLibrary.debug("[\(logID)] load #\(load.id) ended (stopped)")
    }

    private func completeLoad(_ load: ActiveLoad) {
        isLoadComplete = true
        // Now that every page is loaded, drop any selection that points
        // at an item the server no longer returns (e.g. deleted from
        // another device). `applyLoadedItems(_:)`'s own reconcile is a no-op
        // until this flag flips, so the final pass has to happen here.
        reconcileSelection()
        Loggers.mediaLibrary.debug(
            "[\(self.logID)] load #\(load.id) ended (complete, items: \(self.items.count))"
        )
    }

    private func failLoad(_ load: ActiveLoad, error: Error) {
        if !(error is CancellationError) {
            Loggers.mediaLibrary.error("Media library load failed: \(error)")
            self.error = error
        }
        Loggers.mediaLibrary.debug(
            "[\(self.logID)] load #\(load.id) ended (failed)"
        )
    }

    private func loadDidFinish(_ load: ActiveLoad) {
        guard activeLoad?.id == load.id else { return }
        activeLoad = nil
        if !isStopped, let replacementTrigger = pendingReplacementTrigger {
            pendingReplacementTrigger = nil
            startLoad(trigger: replacementTrigger)
        } else {
            resumeLoadWaiters()
        }
    }

    private func waitForLoadToFinish() async {
        guard activeLoad != nil else { return }
        await withCheckedContinuation { continuation in
            loadWaiters.append(continuation)
        }
    }

    private func resumeLoadWaiters() {
        let waiters = loadWaiters
        loadWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    // MARK: Data-change observer

    func observe() async {
        guard !Task.isCancelled else { return }
        // Subscribe synchronously before the first suspension point so page
        // shifts stop a running load inside `endDeletes` rather than after an
        // async executor hop, and cannot be missed while `reload()` runs.
        let pageShiftSubscription = pageShiftMonitor.onPageShift { [weak self] in
            self?.requestLoadIfNeeded()
        }
        defer { pageShiftSubscription.cancel() }
        // Changes made while the grid was hidden (e.g. a delete on a pushed
        // detail screen) arrived while nothing observed them.
        await reload()
        guard !Task.isCancelled else { return }
        for await _ in list.changes() {
            guard !Task.isCancelled else { break }
            await reload()
        }
    }

    // MARK: Read helper

    /// Reads the current snapshot from the list into `items` and recomputes
    /// the derived `displayItems`. Read errors are logged only.
    private func reload() async {
        guard let listItems = await Self.fetchStoredItems(from: list) else { return }
        guard !Task.isCancelled else { return }
        applyLoadedItems(listItems)
    }

    private static func fetchStoredItems(from list: any MediaList) async -> [MediaListItem]? {
        do {
            return try await list.loadItems()
        } catch {
            if !(error is CancellationError) {
                Loggers.mediaLibrary.error("Failed to load items: \(error)")
            }
            return nil
        }
    }

    private func applyLoadedItems(_ listItems: [MediaListItem]) {
        // Rebuild the resolved-media side store from this batch so
        // `makeDetailVM(for:)` can hand the detail screen a resolved
        // value without re-fetching.
        var resolved: [Int64: MediaItem] = [:]
        for item in listItems {
            if let media = item.media { resolved[item.id] = media }
        }
        self.resolvedMediaByID = resolved
        // Not animated: inserting or removing a tile shifts every tile
        // after it to a new row and column, and the animated reflow made
        // tiles slide diagonally across each other when items were added
        // or removed.
        items = listItems.map { MediaGridItem(item: $0, requiresOriginalImageFiles: requiresOriginalImageFiles) }
        displayItems = Self.applyingKindFilter(items, kind: kind)
        reconcileSelection()
    }

    /// Drops any selected id (and its share snapshot) that the loaded item set
    /// no longer contains, so the toolbar count can't strand a ghost the user
    /// can't deselect and bulk share can't 404 on a deleted item's stale URL.
    /// Guarded on `isLoadComplete`: during initial load / pagination `items`
    /// holds only a partial set, and pruning there would drop a legitimate
    /// selection on a not-yet-loaded page (the share snapshot deliberately
    /// survives pagination). Once every page is loaded, an absent id is a real
    /// deletion.
    private func reconcileSelection() {
        guard isLoadComplete, !selectedIDs.isEmpty else { return }
        let liveIDs = Set(items.map(\.id))
        let staleIDs = selectedIDs.filter { !liveIDs.contains($0) }
        guard !staleIDs.isEmpty else { return }
        for id in staleIDs {
            selectedIDs.remove(id)
            selectedMediaSnapshots[id] = nil
        }
    }

    // MARK: Detail navigation

    /// Cheap check for whether the cell should render as tappable. Mirrors
    /// the early-out conditions in `makeDetailVM(for:)` without
    /// constructing the throwaway detail VM on every cell render.
    func canOpenDetail(for item: MediaGridItem) -> Bool {
        resolvedMediaByID[item.id] != nil
    }

    /// Whether Select should be enabled. Evaluated over `displayItems` (the
    /// kind-filtered grid the user actually sees), not the unfiltered `items`,
    /// so Select can't enter selection mode over an empty filtered grid. The
    /// `contains` short-circuits on the first openable item.
    var canEnterSelectionMode: Bool {
        displayItems.contains { canOpenDetail(for: $0) }
    }

    /// Builds a `MediaDetailViewModel` for the tapped cell. Returns nil when
    /// the cell carries no resolvable payload (placeholder states).
    func makeDetailVM(for item: MediaGridItem) -> MediaDetailViewModel? {
        guard let media = resolvedMediaByID[item.id] else { return nil }
        return MediaDetailViewModel(
            media: media,
            backend: backend,
            pageShiftMonitor: pageShiftMonitor,
            tracker: tracker,
            webPageFactory: webPageFactory,
            shareService: shareService,
            noticePresenter: noticePresenter,
            mediaHost: mediaHost,
            videoPressURLSource: videoPressURLSource,
            capabilities: detailCapabilities
        )
    }
}

extension MediaLibraryViewModel: ExternalMediaPickerDelegate {
    func didPick(remoteMedia: [ExternalRemoteMedia]) {
        let sources = remoteMedia.map { media in
            UploadSource.remoteURL(
                UploadSource.RemoteURL(
                    url: media.url,
                    suggestedName: media.suggestedName,
                    contentType: media.contentType,
                    caption: media.caption
                )
            )
        }
        Task { await self.enqueue(sources: sources) }
    }

    func didPick(imagePlaygroundFile url: URL, suggestedName: String) {
        Task {
            await self.enqueue(sources: [.imagePlayground(url, suggestedName: suggestedName)])
        }
    }

    func didCancel() {
        // No-op today; hook exists for future analytics if needed.
    }
}
