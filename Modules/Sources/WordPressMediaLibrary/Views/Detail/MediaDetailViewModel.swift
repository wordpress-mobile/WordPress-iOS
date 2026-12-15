import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WordPressAPI
import WordPressAPIInternal
import WordPressCore

@MainActor
final class MediaDetailViewModel: ObservableObject {
    @Published private(set) var display: MediaDetailDisplayModel
    @Published private(set) var pendingValues: [MediaEditableField: String] = [:]
    @Published private(set) var inFlightSaveFields: Set<MediaEditableField> = []
    @Published private(set) var waitingEditField: MediaEditableField?
    @Published private(set) var activeEditingField: MediaEditableField?
    @Published private(set) var isDeleting: Bool = false
    @Published private(set) var isSharing: Bool = false
    @Published var editErrorMessage: String?
    @Published var deleteErrorMessage: String?
    @Published var shareErrorMessage: String?
    /// Cleanup chokepoint: whatever payload leaves this slot gets its temp
    /// files released. Every dismissal path nils (or replaces) the property,
    /// including the one that bypasses the activity controller entirely:
    /// `ShareSheetPresenter` dismisses the sheet without firing
    /// `completionWithItemsHandler` when the payload is cleared, so no
    /// completion-side cleanup can run.
    @Published private(set) var sharePayload: SharePayload? {
        didSet {
            if let oldValue, oldValue.id != sharePayload?.id {
                oldValue.cleanupTemporaryFiles()
            }
            isSharePayloadPresented = false
        }
    }
    /// True once the activity sheet for the current `sharePayload` has
    /// actually appeared. Any reassignment of `sharePayload` resets it.
    /// `viewDidDisappear()` uses it to tell an un-presented payload (safe
    /// to release) from one an active activity sheet is still using.
    private var isSharePayloadPresented = false
    @Published private(set) var shouldPop: Bool = false
    @Published var presentedWebPage: WebPage?

    let capabilities: MediaLibraryCapabilities
    let mediaHost: any MediaLibraryMediaHost

    private let backend: any MediaSiteBackend
    private let pageShiftMonitor: MediaPageShiftMonitor
    private let noticePresenter: any MediaNoticePresenting
    private let shareService: any MediaDetailShareService
    private let tracker: any MediaTracker
    private let webPageFactory: any MediaDetailWebPageFactory

    enum RawTextFetchState: Equatable {
        case idle
        case loading
        case loaded
        case failed
    }

    private var didFireOpen = false
    private(set) var rawTextFetchState: RawTextFetchState = .idle
    private var rawTextFetchTask: Task<Void, Never>?
    private var inFlightSaveTask: [MediaEditableField: Task<Void, Never>] = [:]
    /// The latest value committed while the field's save was in flight.
    private var queuedSaveValues: [MediaEditableField: String] = [:]
    /// Fields whose last save failed. Their attempted value stays in
    /// `pendingValues`, so committing the same value again retries the save.
    private var failedSaveFields: Set<MediaEditableField> = []
    private var shareTask: Task<Void, Never>?

    /// Payload presented in `UIActivityViewController`. `cleanup` is the
    /// service-supplied closure that removes the temp scope owning `urls`;
    /// `cleanupTemporaryFiles()` invokes it iff non-nil. Ownership is
    /// explicit — never inferred from URL paths — so a custom share service
    /// that returns URLs from outside its own scope cannot accidentally
    /// trigger deletion.
    struct SharePayload: Identifiable {
        let id = UUID()
        let urls: [URL]
        private let cleanup: (@Sendable () -> Void)?

        init(urls: [URL], cleanup: (@Sendable () -> Void)? = nil) {
            self.urls = urls
            self.cleanup = cleanup
        }

        func cleanupTemporaryFiles() {
            cleanup?()
        }
    }

    struct WebPage: Identifiable {
        let id = UUID()
        let url: URL
        let title: String?
    }

    init(
        media: MediaItem,
        backend: any MediaSiteBackend,
        pageShiftMonitor: MediaPageShiftMonitor,
        tracker: any MediaTracker,
        webPageFactory: any MediaDetailWebPageFactory,
        shareService: any MediaDetailShareService,
        noticePresenter: any MediaNoticePresenting,
        mediaHost: any MediaLibraryMediaHost,
        capabilities: MediaLibraryCapabilities
    ) {
        self.display = MediaDetailDisplayModel(
            media: media,
            requiresOriginalImageFiles: mediaHost.requiresOriginalImageFiles
        )
        self.backend = backend
        self.pageShiftMonitor = pageShiftMonitor
        self.noticePresenter = noticePresenter
        self.shareService = shareService
        self.tracker = tracker
        self.webPageFactory = webPageFactory
        self.mediaHost = mediaHost
        self.capabilities = capabilities
    }

    deinit {
        rawTextFetchTask?.cancel()
    }

    func onAppear() {
        if !didFireOpen {
            didFireOpen = true
            tracker.track(.mediaLibraryPreviewedItem)
        }
        // Fetch once per opening of the detail screen. After a failure, only
        // an explicit edit tap retries.
        if rawTextFetchState == .idle {
            startRawTextFetch()
        }
    }

    func displayValue(for field: MediaEditableField) -> String {
        if let pending = pendingValues[field] {
            return MediaDetailDisplayModel.rowText(pending, for: field)
        }
        return display.rowValue(for: field)
    }

    func editorValue(for field: MediaEditableField) -> String? {
        if let pending = pendingValues[field] {
            return pending
        }
        return display.rawValue(for: field)
    }

    var visibleEditableFields: [MediaEditableField] {
        var fields: [MediaEditableField] = [.title]
        if display.kind == .image || display.rawText != nil {
            fields.append(contentsOf: [.caption, .description])
        }
        if showsAltText { fields.append(.altText) }
        return fields
    }

    private var showsAltText: Bool {
        capabilities.supportsAltEditing && display.kind == .image
    }

    func requestEdit(for field: MediaEditableField) {
        guard isEditable(field) else { return }
        guard waitingEditField == nil, activeEditingField == nil else { return }

        if display.rawText != nil {
            activeEditingField = field
            return
        }

        waitingEditField = field
        startRawTextFetch()
    }

    func dismissFieldEditor() {
        activeEditingField = nil
    }

    func cancelPendingEdit() {
        waitingEditField = nil
    }

    func prepareDeleteConfirmation() {
        cancelPendingEdit()
    }

    private func startRawTextFetch() {
        guard rawTextFetchState == .idle || rawTextFetchState == .failed else { return }
        rawTextFetchState = .loading
        let mediaID = display.id
        let backend = self.backend
        Loggers.mediaLibrary.debug("Fetching raw text for media \(mediaID)")
        rawTextFetchTask = Task { [weak self] in
            do {
                let rawText = try await backend.fetchRawText(id: mediaID)
                guard !Task.isCancelled else { return }
                Loggers.mediaLibrary.debug("Fetched raw text for media \(mediaID)")
                self?.handleRawTextFetchSuccess(rawText)
            } catch {
                guard !Task.isCancelled else { return }
                // Info level: a 403 failure is expected when a non-editor
                // opens another person's media item. Log only the error kind
                // and status so a response body can never leak item text.
                Loggers.mediaLibrary.info(
                    "Failed to fetch raw text for media \(mediaID): \(Self.rawTextFetchErrorSummary(error))"
                )
                self?.handleRawTextFetchFailure(error)
            }
        }
    }

    static func rawTextFetchErrorSummary(_ error: Error) -> String {
        if let apiError = error as? WpApiError {
            switch apiError {
            case .InvalidHttpStatusCode(let statusCode, _, _):
                return "InvalidHttpStatusCode(statusCode: \(statusCode))"
            case .RequestExecutionFailed(let statusCode, _, let reason, _, _):
                let reasonName = requestExecutionErrorReasonName(reason)
                if let statusCode {
                    return "RequestExecutionFailed(statusCode: \(statusCode), reason: \(reasonName))"
                }
                return "RequestExecutionFailed(reason: \(reasonName))"
            case .MediaFileNotFound:
                return "MediaFileNotFound"
            case .MediaFileUnreadable:
                return "MediaFileUnreadable"
            case .ResponseParsingError:
                return "ResponseParsingError"
            case .SiteUrlParsingError:
                return "SiteUrlParsingError"
            case .UnknownError(let statusCode, _, _, _):
                return "UnknownError(statusCode: \(statusCode))"
            case .WpError(let errorCode, _, let statusCode, _, _, _):
                return "WpError(errorCode: \(errorCode), statusCode: \(statusCode))"
            }
        }
        let nsError = error as NSError
        return "\(type(of: error))(domain: \(nsError.domain), code: \(nsError.code))"
    }

    private static func requestExecutionErrorReasonName(_ reason: RequestExecutionErrorReason) -> String {
        switch reason {
        case .invalidSslError: return "invalidSslError"
        case .nonExistentSiteError: return "nonExistentSiteError"
        case .httpAuthenticationRequiredError: return "httpAuthenticationRequiredError"
        case .httpAuthenticationRejectedError: return "httpAuthenticationRejectedError"
        case .httpForbiddenError: return "httpForbiddenError"
        case .httpTimeoutError: return "httpTimeoutError"
        case .misconfiguredHttpAuthenticationError: return "misconfiguredHttpAuthenticationError"
        case .misconfiguredRateLimitError: return "misconfiguredRateLimitError"
        case .deviceIsOfflineError: return "deviceIsOfflineError"
        case .cancellationError: return "cancellationError"
        case .connectionError: return "connectionError"
        case .httpError: return "httpError"
        case .genericError: return "genericError"
        case .cloudflareError: return "cloudflareError"
        }
    }

    private func handleRawTextFetchSuccess(_ rawText: MediaRawText) {
        rawTextFetchTask = nil
        rawTextFetchState = .loaded
        display.applyFetchedRawText(rawText)
        guard let field = waitingEditField else { return }
        waitingEditField = nil
        guard isEditable(field) else { return }
        activeEditingField = field
    }

    private func handleRawTextFetchFailure(_ error: Error) {
        rawTextFetchTask = nil
        rawTextFetchState = .failed
        guard let field = waitingEditField else { return }
        waitingEditField = nil
        guard isEditable(field) else { return }
        editErrorMessage = error.localizedDescription
    }

    func commitField(_ field: MediaEditableField, value: String) {
        // Compare against the field's current editor value (pending or raw),
        // never the row's plain text, so unchanged HTML starts no save and a
        // revert made while another save runs is still queued.
        guard value != editorValue(for: field) || failedSaveFields.contains(field) else { return }

        failedSaveFields.remove(field)
        pendingValues[field] = value
        // The editor commits when it disappears, which includes switching
        // tabs, and stays editable when the user comes back. Save the newer
        // value after the current save finishes instead of dropping it.
        if inFlightSaveTask[field] != nil {
            queuedSaveValues[field] = value
        } else {
            startSave(field: field, value: value)
        }
    }

    private func startSave(field: MediaEditableField, value: String) {
        inFlightSaveFields.insert(field)
        // Strong capture: the task keeps the model alive after the detail
        // screen is popped, so the save, and any queued save it starts,
        // still runs. `applyOutcome` clears `inFlightSaveTask`, which ends
        // the model -> task -> model cycle.
        let task: Task<Void, Never> = Task {
            await self.performSave(field: field, value: value)
        }
        inFlightSaveTask[field] = task
    }

    private func performSave(field: MediaEditableField, value: String) async {
        let outcome: Result<MediaRawText, Error>
        do {
            let server = try await backend.updateMedia(id: display.id, field: field, value: value)
            outcome = .success(server)
        } catch {
            outcome = .failure(error)
        }

        applyOutcome(field: field, outcome: outcome)
    }

    private func applyOutcome(field: MediaEditableField, outcome: Result<MediaRawText, Error>) {
        inFlightSaveTask[field] = nil
        inFlightSaveFields.remove(field)

        switch outcome {
        case .success(let server):
            // The backend's update persists the response and notifies any
            // live media list so the library grid refreshes automatically.
            display.apply(field, fromServer: server)
            tracker.track(.mediaLibraryEditedItemMetadata)
            pendingValues[field] = nil
        case .failure(let error):
            Loggers.mediaLibrary.error("Metadata save failed for field \(field): \(error)")
        }

        if let queued = queuedSaveValues.removeValue(forKey: field) {
            // A newer value supersedes the one that just saved or failed.
            if queued != display.rawValue(for: field) {
                pendingValues[field] = queued
                startSave(field: field, value: queued)
            } else {
                pendingValues[field] = nil
            }
        } else if case .failure(let error) = outcome {
            // Keep the attempted value in `pendingValues` so the row and the
            // editor still show it.
            failedSaveFields.insert(field)
            presentSaveFailure(error: error)
        }
    }

    /// The save can fail after the user has left the detail screen, so the
    /// failure goes to the app-level notice instead of this screen.
    ///
    /// The notice has no Retry action: after the user leaves, a newer edit
    /// made from a reopened detail screen would be overwritten by a retry of
    /// this older value. Retrying needs the detail screen, which still shows
    /// the kept value.
    private func presentSaveFailure(error: Error) {
        noticePresenter.present(
            MediaNotice(title: Strings.detailUnableToSaveTitle, message: error.localizedDescription)
        )
    }

    var isMetadataEditingEnabled: Bool {
        capabilities.supportsMetadataEditing && !isDeleting && !isSharing && !shouldPop
    }

    func isEditable(_ field: MediaEditableField) -> Bool {
        isMetadataEditingEnabled && !inFlightSaveFields.contains(field)
    }

    var isTrashEnabled: Bool {
        capabilities.supportsDeletion && !isAnyOperationInFlight
    }

    var isAnyOperationInFlight: Bool {
        !inFlightSaveFields.isEmpty || isDeleting || isSharing || shouldPop
    }

    var isShareEnabled: Bool {
        !isAnyOperationInFlight && !display.sourceUrl.isEmpty
    }

    func share() {
        cancelPendingEdit()
        guard isShareEnabled, shareTask == nil else { return }
        isSharing = true
        tracker.track(.siteMediaShareTapped(count: 1))
        guard let item = makeShareItem() else {
            isSharing = false
            shareErrorMessage = Strings.detailShareErrorInvalidURL
            return
        }
        shareTask = Task { [weak self] in
            guard let self else { return }
            await self.performShare(item: item)
            self.shareTask = nil
        }
    }

    /// Cancels the in-flight share download, if any. Wired to the progress
    /// spinner in the toolbar and to the screen's disappearance.
    func cancelShare() {
        shareTask?.cancel()
    }

    /// Marks the current `sharePayload` as presented. Wired to the activity
    /// sheet content's appearance.
    func shareSheetDidPresent() {
        isSharePayloadPresented = true
    }

    /// Screen-teardown hook. Cancels an in-flight download, and releases a
    /// payload whose activity sheet never presented: when the download
    /// finishes just as the screen pops, `performShare` assigns
    /// `sharePayload` before `onDisappear` fires, and without this pass no
    /// code path would ever invoke that payload's cleanup closure. A payload
    /// whose sheet is up (e.g. the screen left the window because of a tab
    /// switch) is left alone; the sheet's completion handler owns it.
    func viewDidDisappear() {
        cancelPendingEdit()
        cancelShare()
        if sharePayload != nil, !isSharePayloadPresented {
            sharePayload = nil
        }
    }

    private func performShare(item: DownloadableMediaItem) async {
        do {
            let result = try await shareService.downloadForSharing(items: [item])
            if Task.isCancelled {
                // Cancelled between the download finishing and this hop; the
                // payload will never present, so release its files here.
                result.cleanup?()
                isSharing = false
                return
            }
            isSharing = false
            sharePayload = SharePayload(urls: result.urls, cleanup: result.cleanup)
        } catch is CancellationError {
            // User-initiated cancellation is not an error. The adapter
            // removes its batch directory when the download throws.
            isSharing = false
        } catch let error as URLError where error.code == .cancelled {
            // URLSession surfaces task cancellation as URLError(.cancelled).
            isSharing = false
        } catch {
            Loggers.mediaLibrary.error("Media share failed for id \(display.id): \(error)")
            isSharing = false
            shareErrorMessage = error.localizedDescription
        }
    }

    /// Called from the activity controller's `completionWithItemsHandler`.
    /// Takes the payload the sheet actually presented (captured by the sheet
    /// content closure) so a swipe-dismiss that nils the published binding
    /// first can't make the identity check match a different payload. The
    /// actual temp-file release happens in `sharePayload`'s `didSet`.
    func reportShareDismissed(_ payload: SharePayload, completed: Bool) {
        if sharePayload?.id == payload.id {
            sharePayload = nil
        }
        if completed {
            tracker.track(.mediaLibrarySharedItemLink)
        }
    }

    private func makeShareItem() -> DownloadableMediaItem? {
        guard let url = URL(string: display.sourceUrl) else { return nil }
        return DownloadableMediaItem(
            sourceUrl: url,
            mimeType: display.mimeType,
            suggestedFilename: MediaShareFilename.suggested(
                title: displayValue(for: .title),
                slug: display.slug,
                sourceUrl: display.sourceUrl,
                id: display.id
            )
        )
    }

    func delete() async {
        cancelPendingEdit()
        guard !isAnyOperationInFlight else { return }
        isDeleting = true
        let deleteBatch = pageShiftMonitor.beginDeletes()
        var didSucceed = false
        defer {
            pageShiftMonitor.endDeletes(deleteBatch, anySucceeded: didSucceed)
        }
        do {
            try await backend.deleteMedia(id: display.id)
            didSucceed = true
            tracker.track(.mediaLibraryDeletedItems(count: 1))
            // `shouldPop` joins the in-flight gates, so flipping it before
            // resetting `isDeleting` keeps every affordance disabled through
            // the pop animation.
            shouldPop = true
            isDeleting = false
        } catch {
            Loggers.mediaLibrary.error("Media delete failed for id \(display.id): \(error)")
            deleteErrorMessage = error.localizedDescription
            isDeleting = false
        }
    }

    func openSourceURL() {
        cancelPendingEdit()
        // Presenting the web page during an in-flight delete would cover the
        // delete's pop, leaving the sheet over a screen for an item that no
        // longer exists.
        guard !isAnyOperationInFlight else { return }
        guard let url = URL(string: display.sourceUrl), !display.sourceUrl.isEmpty else { return }
        presentedWebPage = WebPage(url: url, title: displayValue(for: .title))
    }

    func makeWebPageController(for page: WebPage) -> UIViewController {
        webPageFactory.makeWebPage(for: page.url, mediaTitle: page.title)
    }
}
