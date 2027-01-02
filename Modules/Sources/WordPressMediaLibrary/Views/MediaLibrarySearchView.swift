import SwiftUI
import WordPressAPI
import WordPressAPIInternal
import WordPressCore

/// Search wrapper. Debounces the query, then builds a search-filtered
/// `MediaLibraryViewModel` for the committed query. Each committed query gets a
/// fresh owner (via `.id(query)`); when the query changes or search ends, the
/// previous owner's deinit stops that query's view model and its running load.
struct MediaLibrarySearchView: View {
    let backend: any MediaSiteBackend
    let tracker: any MediaTracker
    @Binding var searchText: String
    let isAspectRatioMode: Bool
    let webPageFactory: any MediaDetailWebPageFactory
    let shareService: any MediaDetailShareService
    let noticePresenter: any MediaNoticePresenting
    let mediaHost: any MediaLibraryMediaHost
    let videoPressURLSource: any VideoPressURLSource
    let capabilities: MediaLibraryCapabilities
    /// Hands the detail view model to the screen, which pushes it from
    /// outside the search results: a query change replaces them.
    let openDetail: (MediaDetailViewModel) -> Void

    /// The debounced, committed query. Empty until the first debounce fires.
    @State private var query = ""

    var body: some View {
        Group {
            if query.isEmpty {
                ProgressView()
            } else {
                MediaSearchResultsView(
                    query: query,
                    backend: backend,
                    tracker: tracker,
                    isAspectRatioMode: isAspectRatioMode,
                    webPageFactory: webPageFactory,
                    shareService: shareService,
                    noticePresenter: noticePresenter,
                    mediaHost: mediaHost,
                    videoPressURLSource: videoPressURLSource,
                    capabilities: capabilities,
                    openDetail: openDetail
                )
                .id(query)
            }
        }
        .task(id: searchText) {
            // SwiftUI cancels this on every searchText change and on view
            // dismantle. try-await propagates cancellation so a stale query is
            // never committed after the field changes again.
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                return
            }
            guard !searchText.isEmpty else { return }
            query = searchText
        }
    }
}

/// Stops a committed query's view model when the query is replaced or search
/// ends, even while a pull to refresh still holds the view model.
/// `@StateObject` creates it lazily once per `.id(query)`, so parent updates
/// do not build copies whose deinit would stop the load early.
private final class SearchViewModelOwner: ObservableObject {
    let viewModel: MediaLibraryViewModel

    init(viewModel: MediaLibraryViewModel) {
        self.viewModel = viewModel
    }

    deinit {
        Task { @MainActor [viewModel] in
            viewModel.stop()
        }
    }
}

/// Holds the owner for a single committed query and passes only its view
/// model to the content view, so `.refreshable` and `.task` closures that
/// still wait on a load do not keep the owner alive.
private struct MediaSearchResultsView: View {
    let query: String
    let tracker: any MediaTracker
    let isAspectRatioMode: Bool
    let openDetail: (MediaDetailViewModel) -> Void
    @StateObject private var owner: SearchViewModelOwner

    init(
        query: String,
        backend: any MediaSiteBackend,
        tracker: any MediaTracker,
        isAspectRatioMode: Bool,
        webPageFactory: any MediaDetailWebPageFactory,
        shareService: any MediaDetailShareService,
        noticePresenter: any MediaNoticePresenting,
        mediaHost: any MediaLibraryMediaHost,
        videoPressURLSource: any VideoPressURLSource,
        capabilities: MediaLibraryCapabilities,
        openDetail: @escaping (MediaDetailViewModel) -> Void
    ) {
        self.query = query
        self.tracker = tracker
        self.isAspectRatioMode = isAspectRatioMode
        self.openDetail = openDetail
        _owner = StateObject(
            wrappedValue: SearchViewModelOwner(
                viewModel: MediaLibraryViewModel(
                    backend: backend,
                    pageShiftMonitor: .shared,
                    tracker: tracker,
                    search: query,
                    webPageFactory: webPageFactory,
                    shareService: shareService,
                    noticePresenter: noticePresenter,
                    mediaHost: mediaHost,
                    videoPressURLSource: videoPressURLSource,
                    capabilities: capabilities
                )
            )
        )
    }

    var body: some View {
        MediaSearchResultsContentView(
            query: query,
            tracker: tracker,
            isAspectRatioMode: isAspectRatioMode,
            openDetail: openDetail,
            viewModel: owner.viewModel
        )
    }
}

private struct MediaSearchResultsContentView: View {
    let query: String
    let tracker: any MediaTracker
    let isAspectRatioMode: Bool
    let openDetail: (MediaDetailViewModel) -> Void
    @ObservedObject var viewModel: MediaLibraryViewModel
    /// The results' tasks restart each time a pushed detail screen pops, so
    /// the search event needs its own once-per-query flag.
    @State private var didTrackSearch = false

    var body: some View {
        MediaGridView(items: viewModel.displayItems, isAspectRatioMode: isAspectRatioMode) { item in
            let tileID = MediaGridCell.accessibilityIdentifier(for: item.id)
            if viewModel.canOpenDetail(for: item) {
                Button {
                    open(item)
                } label: {
                    MediaGridCell(
                        item: item,
                        isAspectRatioMode: isAspectRatioMode,
                        mediaHost: viewModel.mediaHost,
                        videoPressURLSource: viewModel.videoPressURLSource
                    )
                }
                .buttonStyle(.plain)
                .accessibilityRepresentation {
                    Button(item.accessibilityLabel) {
                        open(item)
                    }
                    .accessibilityIdentifier(tileID)
                }
            } else {
                MediaGridCell(
                    item: item,
                    isAspectRatioMode: isAspectRatioMode,
                    mediaHost: viewModel.mediaHost,
                    videoPressURLSource: viewModel.videoPressURLSource
                )
            }
        }
        .refreshable { await viewModel.refresh() }
        .task {
            if !didTrackSearch {
                didTrackSearch = true
                tracker.track(.mediaLibrarySearched(queryLength: query.count))
            }
            await viewModel.loadIfNeeded()
        }
        .task { await viewModel.observe() }
        .overlay { overlay }
    }

    private func open(_ item: MediaGridItem) {
        if let detailVM = viewModel.makeDetailVM(for: item) {
            openDetail(detailVM)
        }
    }

    @ViewBuilder private var overlay: some View {
        if viewModel.shouldDisplayInitialLoading {
            ProgressView()
        } else if let error = viewModel.errorToDisplay() {
            ContentUnavailableView {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
            }
        } else if viewModel.shouldDisplayEmpty {
            ContentUnavailableView.search(text: query)
        }
    }
}
