import SwiftUI
import WordPressAPI
import WordPressAPIInternal
import WordPressCore

/// Search wrapper. Debounces the query, then builds a search-filtered
/// `MediaLibraryViewModel` for the committed query. Each committed query gets a
/// fresh instance (via `.id(query)`), so the previous instance and its load
/// task are torn down and the latest query wins.
struct MediaLibrarySearchView: View {
    let service: WpService
    let client: WordPressClient
    let tracker: any MediaTracker
    @Binding var searchText: String
    let isAspectRatioMode: Bool
    let webPageFactory: any MediaDetailWebPageFactory
    let shareService: any MediaDetailShareService
    let noticePresenter: any MediaNoticePresenting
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
                    service: service,
                    client: client,
                    tracker: tracker,
                    isAspectRatioMode: isAspectRatioMode,
                    webPageFactory: webPageFactory,
                    shareService: shareService,
                    noticePresenter: noticePresenter,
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

/// Owns the search view model for a single committed query. A fresh instance is
/// created per query (the parent keys it with `.id(query)`), so `@StateObject`
/// builds the view model exactly once per query and `load()` fires on appear.
private struct MediaSearchResultsView: View {
    let query: String
    let tracker: any MediaTracker
    let isAspectRatioMode: Bool
    let openDetail: (MediaDetailViewModel) -> Void
    @StateObject private var viewModel: MediaLibraryViewModel
    /// The results' tasks restart each time a pushed detail screen pops, so
    /// the search event needs its own once-per-query flag.
    @State private var didTrackSearch = false

    init(
        query: String,
        service: WpService,
        client: WordPressClient,
        tracker: any MediaTracker,
        isAspectRatioMode: Bool,
        webPageFactory: any MediaDetailWebPageFactory,
        shareService: any MediaDetailShareService,
        noticePresenter: any MediaNoticePresenting,
        capabilities: MediaLibraryCapabilities,
        openDetail: @escaping (MediaDetailViewModel) -> Void
    ) {
        self.query = query
        self.tracker = tracker
        self.isAspectRatioMode = isAspectRatioMode
        self.openDetail = openDetail
        _viewModel = StateObject(
            wrappedValue: MediaLibraryViewModel(
                service: service,
                client: client,
                tracker: tracker,
                search: query,
                webPageFactory: webPageFactory,
                shareService: shareService,
                noticePresenter: noticePresenter,
                capabilities: capabilities
            )
        )
    }

    var body: some View {
        MediaGridView(items: viewModel.displayItems, isAspectRatioMode: isAspectRatioMode) { item in
            if viewModel.canOpenDetail(for: item) {
                Button {
                    if let detailVM = viewModel.makeDetailVM(for: item) {
                        openDetail(detailVM)
                    }
                } label: {
                    MediaGridCell(item: item, isAspectRatioMode: isAspectRatioMode)
                }
                .buttonStyle(.plain)
            } else {
                MediaGridCell(item: item, isAspectRatioMode: isAspectRatioMode)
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
