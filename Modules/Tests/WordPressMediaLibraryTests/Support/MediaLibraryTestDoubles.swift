import Foundation
import UIKit
import WordPressAPI
import WordPressAPIInternal
@testable import WordPressMediaLibrary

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
        supportsDeletion: true
    )
}

extension MediaItem {
    static func imageFixture(
        id: Int64,
        rawTitle: String? = nil,
        slug: String = "",
        sourceUrl: String? = nil,
        altText: String = "",
        rawCaption: String = "",
        rawDescription: String = "",
        dateGmt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> MediaItem {
        MediaItem(
            id: id,
            rawTitle: rawTitle ?? "Image \(id)",
            slug: slug.isEmpty ? "image-\(id)" : slug,
            sourceUrl: sourceUrl ?? "https://example.com/media/image-\(id).jpg",
            mimeType: "image/jpeg",
            altText: altText,
            rawCaption: rawCaption,
            rawDescription: rawDescription,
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
        rawTitle: String? = nil,
        slug: String = "",
        sourceUrl: String? = nil,
        rawCaption: String = "",
        rawDescription: String = "",
        dateGmt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> MediaItem {
        MediaItem(
            id: id,
            rawTitle: rawTitle ?? "Video \(id)",
            slug: slug.isEmpty ? "video-\(id)" : slug,
            sourceUrl: sourceUrl ?? "https://example.com/media/video-\(id).mp4",
            mimeType: "video/mp4",
            altText: "",
            rawCaption: rawCaption,
            rawDescription: rawDescription,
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
    let viewModel: MediaLibraryViewModel

    init(
        serverItems: [MediaListItem] = [],
        pageSize: Int = 100,
        search: String? = nil,
        pageShiftMonitor: MediaPageShiftMonitor? = nil,
        capabilities: MediaLibraryCapabilities = .allEnabled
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
            capabilities: capabilities
        )
        self.backend = backend
        self.list = backend.lists.last!
        self.pageShiftMonitor = monitor
        self.tracker = tracker
        self.shareService = shareService
        self.noticePresenter = noticePresenter
        self.webPageFactory = webPageFactory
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
    let viewModel: MediaDetailViewModel

    init(
        media: MediaItem,
        capabilities: MediaLibraryCapabilities = .allEnabled
    ) {
        let backend = FakeMediaSiteBackend(serverItems: [.loaded(media)])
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
            capabilities: capabilities
        )
        self.backend = backend
        self.tracker = tracker
        self.shareService = shareService
        self.noticePresenter = noticePresenter
        self.webPageFactory = webPageFactory
        self.viewModel = viewModel
    }
}
