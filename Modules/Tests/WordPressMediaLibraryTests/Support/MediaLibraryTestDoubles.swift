import AsyncImageKit
import AVFoundation
import Foundation
import UIKit
import WordPressAPI
import WordPressAPIInternal
@testable import WordPressMediaLibrary

@MainActor
final class StubMediaLibraryMediaHost: MediaLibraryMediaHost {
    let requiresOriginalImageFiles: Bool

    init(requiresOriginalImageFiles: Bool = false) {
        self.requiresOriginalImageFiles = requiresOriginalImageFiles
    }

    func authenticatedRequest(for url: URL) async throws -> URLRequest {
        URLRequest(url: url)
    }

    func authenticatedAsset(for url: URL) async throws -> AVURLAsset {
        AVURLAsset(url: url)
    }
}

@MainActor
final class FakeVideoPressURLSource: VideoPressURLSource {
    enum Error: Swift.Error {
        case missingStub(guid: String)
    }

    var cachedAnswers: [String: VideoPressMediaURLs] = [:]
    var fetchResults: [String: Result<VideoPressMediaURLs, Swift.Error>] = [:]
    var heldGUIDs: Set<String> = []
    private(set) var fetchCounts: [String: Int] = [:]

    private var heldContinuations: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var arrivedContinuations: [String: [CheckedContinuation<Void, Never>]] = [:]

    func cachedURLs(forGUID guid: String) -> VideoPressMediaURLs? {
        cachedAnswers[guid]
    }

    func urls(forGUID guid: String) async throws -> VideoPressMediaURLs {
        fetchCounts[guid, default: 0] += 1
        if heldGUIDs.contains(guid) {
            if let waiters = arrivedContinuations.removeValue(forKey: guid) {
                for waiter in waiters {
                    waiter.resume()
                }
            }
            await withCheckedContinuation { continuation in
                heldContinuations[guid, default: []].append(continuation)
            }
        }
        guard let result = fetchResults[guid] else {
            throw Error.missingStub(guid: guid)
        }
        let urls = try result.get()
        cachedAnswers[guid] = urls
        return urls
    }

    func waitForHeldFetch(guid: String) async {
        if !(heldContinuations[guid]?.isEmpty ?? true) {
            return
        }
        await withCheckedContinuation { continuation in
            arrivedContinuations[guid, default: []].append(continuation)
        }
    }

    func releaseFetch(guid: String) {
        heldGUIDs.remove(guid)
        if let continuations = heldContinuations.removeValue(forKey: guid) {
            for continuation in continuations {
                continuation.resume()
            }
        }
    }
}

@MainActor
final class RecordingMediaTracker: MediaTracker {
    private(set) var events: [MediaTrackerEvent] = []

    func track(_ event: MediaTrackerEvent) {
        events.append(event)
    }
}

@MainActor
final class RecordingMediaNoticePresenter: MediaNoticePresenting {
    private(set) var notices: [MediaNotice] = []

    func present(_ notice: MediaNotice) {
        notices.append(notice)
    }
}

@MainActor
final class StubMediaDetailShareService: MediaDetailShareService {
    private(set) var requestedBatches: [[DownloadableMediaItem]] = []
    var result: Result<BulkShareDownloadResult, Error> = .success(BulkShareDownloadResult(urls: []))

    func downloadForSharing(items: [DownloadableMediaItem]) async throws -> BulkShareDownloadResult {
        requestedBatches.append(items)
        return try result.get()
    }
}

@MainActor
final class StubMediaDetailWebPageFactory: MediaDetailWebPageFactory {
    private(set) var requestedURLs: [(url: URL, mediaTitle: String?)] = []

    func makeWebPage(for url: URL, mediaTitle: String?) -> UIViewController {
        requestedURLs.append((url, mediaTitle))
        return UIViewController()
    }
}

extension MediaLibraryCapabilities {
    static let allEnabled = MediaLibraryCapabilities(
        supportsAltEditing: true,
        supportsMetadataEditing: true,
        supportsDeletion: true,
        supportsUpload: true
    )
}

extension MediaItem {
    static func imageFixture(
        id: Int64,
        renderedTitle: String? = nil,
        slug: String = "",
        sourceUrl: String? = nil,
        altText: String = "",
        renderedCaption: String = "",
        renderedDescription: String = "",
        dateGmt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> MediaItem {
        MediaItem(
            id: id,
            renderedTitle: renderedTitle ?? "Image \(id)",
            slug: slug.isEmpty ? "image-\(id)" : slug,
            sourceUrl: sourceUrl ?? "https://example.com/media/image-\(id).jpg",
            mimeType: "image/jpeg",
            altText: altText,
            renderedCaption: renderedCaption,
            renderedDescription: renderedDescription,
            dateGmt: dateGmt,
            detailsPayload: .image(
                ImageMediaDetails(
                    fileSize: 1024,
                    width: 800,
                    height: 600,
                    file: "image-\(id).jpg",
                    sizes: nil
                )
            )
        )
    }

    static func videoFixture(
        id: Int64,
        renderedTitle: String? = nil,
        slug: String = "",
        sourceUrl: String? = nil,
        renderedCaption: String = "",
        renderedDescription: String = "",
        dateGmt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> MediaItem {
        MediaItem(
            id: id,
            renderedTitle: renderedTitle ?? "Video \(id)",
            slug: slug.isEmpty ? "video-\(id)" : slug,
            sourceUrl: sourceUrl ?? "https://example.com/media/video-\(id).mp4",
            mimeType: "video/mp4",
            altText: "",
            renderedCaption: renderedCaption,
            renderedDescription: renderedDescription,
            dateGmt: dateGmt,
            detailsPayload: .video(
                VideoMediaDetails(
                    fileSize: 4096,
                    length: 30,
                    width: 1920,
                    height: 1080,
                    fileFormat: "mp4",
                    dataFormat: "quicktime",
                    createdTimestamp: nil
                )
            )
        )
    }

    static func audioFixture(
        id: Int64,
        renderedTitle: String? = nil,
        slug: String = "",
        sourceUrl: String? = nil,
        renderedCaption: String = "",
        renderedDescription: String = "",
        dateGmt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> MediaItem {
        MediaItem(
            id: id,
            renderedTitle: renderedTitle ?? "Audio \(id)",
            slug: slug.isEmpty ? "audio-\(id)" : slug,
            sourceUrl: sourceUrl ?? "https://example.com/media/audio-\(id).mp3",
            mimeType: "audio/mpeg",
            altText: "",
            renderedCaption: renderedCaption,
            renderedDescription: renderedDescription,
            dateGmt: dateGmt,
            detailsPayload: nil
        )
    }

    static func pdfFixture(
        id: Int64,
        renderedTitle: String? = nil,
        slug: String = "",
        sourceUrl: String? = nil,
        renderedCaption: String = "",
        renderedDescription: String = "",
        dateGmt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> MediaItem {
        MediaItem(
            id: id,
            renderedTitle: renderedTitle ?? "Document \(id)",
            slug: slug.isEmpty ? "document-\(id)" : slug,
            sourceUrl: sourceUrl ?? "https://example.com/media/document-\(id).pdf",
            mimeType: "application/pdf",
            altText: "",
            renderedCaption: renderedCaption,
            renderedDescription: renderedDescription,
            dateGmt: dateGmt,
            detailsPayload: .document(DocumentMediaDetails(fileSize: 2048))
        )
    }
}

extension MediaRawText {
    static func fixture(
        rawTitle: String? = "Raw Title",
        rawCaption: String = "",
        rawDescription: String = "",
        altText: String = ""
    ) -> MediaRawText {
        MediaRawText(
            rawTitle: rawTitle,
            rawCaption: rawCaption,
            rawDescription: rawDescription,
            altText: altText
        )
    }
}

extension MediaListItem {
    static func loaded(_ media: MediaItem, isUpToDate: Bool = true) -> MediaListItem {
        MediaListItem(id: media.id, state: .loaded(isUpToDate: isUpToDate), media: media)
    }

    static func placeholder(id: Int64, state: State = .loading) -> MediaListItem {
        MediaListItem(id: id, state: state, media: nil)
    }
}

@MainActor
struct MediaLibraryTestFixture {
    let backend: FakeMediaSiteBackend
    let list: FakeMediaList
    let pageShiftMonitor: MediaPageShiftMonitor
    let tracker: RecordingMediaTracker
    let shareService: StubMediaDetailShareService
    let noticePresenter: RecordingMediaNoticePresenter
    let webPageFactory: StubMediaDetailWebPageFactory
    let mediaHost: StubMediaLibraryMediaHost
    let videoPressURLSource: FakeVideoPressURLSource
    let viewModel: MediaLibraryViewModel

    init(
        serverItems: [MediaListItem] = [],
        pageSize: Int = 100,
        search: String? = nil,
        pageShiftMonitor: MediaPageShiftMonitor? = nil,
        mediaHost: StubMediaLibraryMediaHost = StubMediaLibraryMediaHost(),
        videoPressURLSource: FakeVideoPressURLSource = FakeVideoPressURLSource(),
        capabilities: MediaLibraryCapabilities = .allEnabled,
        initialAction: MediaLibraryInitialAction? = nil
    ) {
        let backend = FakeMediaSiteBackend(serverItems: serverItems, pageSize: pageSize)
        let monitor = pageShiftMonitor ?? MediaPageShiftMonitor()
        let tracker = RecordingMediaTracker()
        let shareService = StubMediaDetailShareService()
        let noticePresenter = RecordingMediaNoticePresenter()
        let webPageFactory = StubMediaDetailWebPageFactory()
        let viewModel = MediaLibraryViewModel(
            backend: backend,
            pageShiftMonitor: monitor,
            tracker: tracker,
            search: search,
            webPageFactory: webPageFactory,
            shareService: shareService,
            noticePresenter: noticePresenter,
            mediaHost: mediaHost,
            videoPressURLSource: videoPressURLSource,
            capabilities: capabilities,
            initialAction: initialAction
        )
        self.backend = backend
        self.list = backend.lists.last!
        self.pageShiftMonitor = monitor
        self.tracker = tracker
        self.shareService = shareService
        self.noticePresenter = noticePresenter
        self.webPageFactory = webPageFactory
        self.mediaHost = mediaHost
        self.videoPressURLSource = videoPressURLSource
        self.viewModel = viewModel
    }
}

@MainActor
struct MediaDetailTestFixture {
    let backend: FakeMediaSiteBackend
    let tracker: RecordingMediaTracker
    let shareService: StubMediaDetailShareService
    let noticePresenter: RecordingMediaNoticePresenter
    let webPageFactory: StubMediaDetailWebPageFactory
    let mediaHost: StubMediaLibraryMediaHost
    let videoPressURLSource: FakeVideoPressURLSource
    let viewModel: MediaDetailViewModel

    init(
        media: MediaItem,
        rawText: MediaRawText? = nil,
        mediaHost: StubMediaLibraryMediaHost = StubMediaLibraryMediaHost(),
        videoPressURLSource: FakeVideoPressURLSource = FakeVideoPressURLSource(),
        capabilities: MediaLibraryCapabilities = .allEnabled
    ) {
        let rawTextByID = rawText.map { [media.id: $0] } ?? [:]
        let backend = FakeMediaSiteBackend(serverItems: [.loaded(media)], rawTextByID: rawTextByID)
        let tracker = RecordingMediaTracker()
        let shareService = StubMediaDetailShareService()
        let noticePresenter = RecordingMediaNoticePresenter()
        let webPageFactory = StubMediaDetailWebPageFactory()
        let viewModel = MediaDetailViewModel(
            media: media,
            backend: backend,
            pageShiftMonitor: MediaPageShiftMonitor(),
            tracker: tracker,
            webPageFactory: webPageFactory,
            shareService: shareService,
            noticePresenter: noticePresenter,
            mediaHost: mediaHost,
            videoPressURLSource: videoPressURLSource,
            capabilities: capabilities
        )
        self.backend = backend
        self.tracker = tracker
        self.shareService = shareService
        self.noticePresenter = noticePresenter
        self.webPageFactory = webPageFactory
        self.mediaHost = mediaHost
        self.videoPressURLSource = videoPressURLSource
        self.viewModel = viewModel
    }
}
