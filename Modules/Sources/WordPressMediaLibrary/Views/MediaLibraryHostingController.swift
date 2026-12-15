import SwiftUI
import UIKit
import WordPressAPIInternal
import WordPressCore
import WordPressUI

/// UIKit entry point for the dashboard and the iPad detail column.
public enum MediaLibraryHostingController {
    /// The Blog gate and WordPressClient construction live in the app target.
    /// See `WordPress/Classes/ViewRelated/Media/MediaLibraryRouting.swift`.
    @MainActor
    public static func make(
        client: WordPressClient,
        tracker: any MediaTracker,
        uploader: MediaUploader,
        webPageFactory: any MediaDetailWebPageFactory,
        shareService: any MediaDetailShareService,
        noticePresenter: any MediaNoticePresenting,
        mediaHost: any MediaLibraryMediaHost,
        videoPressURLSource: any VideoPressURLSource,
        capabilities: MediaLibraryCapabilities,
        externalPickerOptions: [ExternalMediaPickerOption] = []
    ) -> UIViewController {
        let view = MediaLibraryScreen(
            client: client,
            tracker: tracker,
            uploader: uploader,
            webPageFactory: webPageFactory,
            shareService: shareService,
            noticePresenter: noticePresenter,
            mediaHost: mediaHost,
            videoPressURLSource: videoPressURLSource,
            capabilities: capabilities,
            externalPickerOptions: externalPickerOptions
        )
        let host = UIHostingController(rootView: view)
        host.navigationItem.largeTitleDisplayMode = .never
        return host
    }
}

/// Media Library destination for a surrounding navigation container.
/// Use a site-specific view identity when changing the client.
///
/// Resolves `WpService` from the actor-isolated `WordPressClient` before
/// constructing the site backend and `MediaLibraryViewModel`. The resolution
/// is a single actor hop (no network), so the loading state is effectively
/// instantaneous; the error/retry path covers the rare case where service
/// creation throws. Both the backend and the library view model are passed to
/// `MediaLibraryView` so it can build search view models.
public struct MediaLibraryScreen: View {
    let client: WordPressClient
    let tracker: any MediaTracker
    let uploader: MediaUploader
    let webPageFactory: any MediaDetailWebPageFactory
    let shareService: any MediaDetailShareService
    let noticePresenter: any MediaNoticePresenting
    let mediaHost: any MediaLibraryMediaHost
    let videoPressURLSource: any VideoPressURLSource
    let capabilities: MediaLibraryCapabilities
    let externalPickerOptions: [ExternalMediaPickerOption]

    @State private var resolved: Resolved?
    @State private var error: Error?
    /// Bumped by Retry to re-fire the resolution `.task`.
    @State private var attempt = 0

    /// A class so its deinit marks the end of the screen: SwiftUI discards
    /// this state when the screen is popped, but not on a tab switch.
    private final class Resolved {
        let viewModel: MediaLibraryViewModel
        let backend: any MediaSiteBackend

        init(viewModel: MediaLibraryViewModel, backend: any MediaSiteBackend) {
            self.viewModel = viewModel
            self.backend = backend
        }

        deinit {
            // Stops any running load and ends selection mode (which also
            // cancels an in-flight bulk share and releases its payload). The
            // view model's own deinit is too late: waiting requests and the
            // bulk share task keep it alive until they finish.
            Task { @MainActor [viewModel] in
                viewModel.stop()
                viewModel.exitSelectionMode()
            }
        }
    }

    public init(
        client: WordPressClient,
        tracker: any MediaTracker,
        uploader: MediaUploader,
        webPageFactory: any MediaDetailWebPageFactory,
        shareService: any MediaDetailShareService,
        noticePresenter: any MediaNoticePresenting,
        mediaHost: any MediaLibraryMediaHost,
        videoPressURLSource: any VideoPressURLSource,
        capabilities: MediaLibraryCapabilities,
        externalPickerOptions: [ExternalMediaPickerOption] = []
    ) {
        self.client = client
        self.tracker = tracker
        self.uploader = uploader
        self.webPageFactory = webPageFactory
        self.shareService = shareService
        self.noticePresenter = noticePresenter
        self.mediaHost = mediaHost
        self.videoPressURLSource = videoPressURLSource
        self.capabilities = capabilities
        self.externalPickerOptions = externalPickerOptions
    }

    public var body: some View {
        ZStack {
            if let resolved {
                MediaLibraryView(
                    viewModel: resolved.viewModel,
                    backend: resolved.backend,
                    tracker: tracker,
                    externalPickerOptions: externalPickerOptions
                )
            } else if let error {
                EmptyStateView.failure(error: error) {
                    self.error = nil
                    attempt += 1
                }
                .navigationTitle(Strings.title)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            guard resolved == nil else { return }
            do {
                let service = try await client.service
                let backend = WordPressMediaSiteBackend(service: service, client: client)
                resolved = Resolved(
                    viewModel: MediaLibraryViewModel(
                        backend: backend,
                        pageShiftMonitor: .shared,
                        tracker: tracker,
                        uploader: uploader,
                        webPageFactory: webPageFactory,
                        shareService: shareService,
                        noticePresenter: noticePresenter,
                        mediaHost: mediaHost,
                        videoPressURLSource: videoPressURLSource,
                        capabilities: capabilities
                    ),
                    backend: backend
                )
            } catch {
                self.error = error
            }
        }
    }
}
