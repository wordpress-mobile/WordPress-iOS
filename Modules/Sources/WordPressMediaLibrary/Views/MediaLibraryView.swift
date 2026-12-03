import DesignSystem
import SwiftUI
import UIKit
import WordPressAPI
import WordPressAPIInternal
import WordPressCore

/// Container for the Media Library screen. Holds the library view model (kept
/// alive across search so clearing the field restores the library without a
/// refetch), owns the kind filter toolbar, the aspect-ratio toggle, and the
/// search field, and switches between the library grid and the search results.
struct MediaLibraryView: View {
    @ObservedObject var viewModel: MediaLibraryViewModel
    let service: WpService
    let client: WordPressClient
    let tracker: any MediaTracker
    var externalPickerOptions: [ExternalMediaPickerOption] = []

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var searchText = ""
    @State private var isAspectRatioMode = AspectRatioPreference.load()
    /// Incremented by the Retry button so its `.task(id:)` re-fires; the initial
    /// value 0 is ignored so we don't double-load on appearance.
    @State private var retryToken = 0
    @State private var activePicker: ActivePicker?
    /// Drives `.fileImporter` directly rather than through `ActivePicker`:
    /// the importer needs a real binding it can write `false` into on user
    /// cancel, which never invokes `onCompletion`.
    @State private var isImportingFile = false
    @State private var isPresentingUploads = false
    @State private var openedDetail: MediaDetailViewModel?
    /// The grid's tasks restart each time a pushed detail screen pops, so the
    /// opened event needs its own once-per-screen flag.
    @State private var didTrackOpened = false

    private enum ActivePicker: Hashable, Identifiable {
        case photoLibrary, takePhoto, takeVideo
        case external(id: String)
        var id: Self { self }
    }

    var body: some View {
        ZStack {
            if searchText.isEmpty {
                VStack(spacing: 0) {
                    if let summary = viewModel.bannerSummary {
                        BannerView(summary: summary) {
                            isPresentingUploads = true
                        }
                    }
                    MediaGridView(
                        items: viewModel.displayItems,
                        isAspectRatioMode: isAspectRatioMode,
                        canSelect: { viewModel.canOpenDetail(for: $0) },
                        onSelect: { openDetail(for: $0) }
                    )
                    // A new identity per filter crossfades the grid. Animating
                    // the same grid slid the remaining tiles diagonally across
                    // each other. The new grid starts at the top.
                    .id(viewModel.kind)
                    .transition(.opacity)
                    .refreshable { await viewModel.refresh() }
                    .overlay { libraryOverlay }
                }
            } else {
                MediaLibrarySearchView(
                    service: service,
                    client: client,
                    tracker: tracker,
                    searchText: $searchText,
                    isAspectRatioMode: isAspectRatioMode,
                    webPageFactory: viewModel.webPageFactory,
                    shareService: viewModel.shareService,
                    noticePresenter: viewModel.noticePresenter,
                    capabilities: viewModel.detailCapabilities,
                    openDetail: { openedDetail = $0 }
                )
            }
        }
        .background(MediaDetailLink(selection: $openedDetail))
        // The library load/observe tasks live on the always-present container,
        // not inside the `searchText.isEmpty` branch, so toggling search does
        // not tear them down and re-fire a full reload.
        .task {
            guard !didTrackOpened else { return }
            didTrackOpened = true
            tracker.track(.mediaLibraryOpened)
        }
        .task { await viewModel.loadIfNeeded() }
        .task { await viewModel.observe() }
        .task(id: retryToken) {
            guard retryToken > 0 else { return }
            await viewModel.refresh()
        }
        .navigationTitle(Strings.title)
        .searchable(text: $searchText, placement: searchPlacement, prompt: Strings.searchPrompt)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .toolbar {
            filterMenu
            addMenu
        }
        // Present the Uploads queue as a sheet rather than a push. It's a
        // self-contained management surface (its own toolbar + bulk menu), and
        // modal presentation keeps it reachable from any point in the detail
        // navigation stack without the cell-tap push and the Uploads push
        // fighting over the same back stack.
        .sheet(isPresented: $isPresentingUploads) {
            NavigationStack {
                UploadsView(viewModel: viewModel)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            if #available(iOS 26, *) {
                                Button(role: .close) {
                                    isPresentingUploads = false
                                }
                            } else {
                                Button {
                                    isPresentingUploads = false
                                } label: {
                                    Image(systemName: "xmark")
                                }
                                .accessibilityLabel(Strings.uploadsScreenClose)
                            }
                        }
                    }
            }
        }
        .sheet(item: $activePicker) { picker in
            switch picker {
            case .photoLibrary:
                PhotosPickerRepresentable(
                    onPicked: { sources in
                        activePicker = nil
                        Task { await viewModel.enqueue(sources: sources) }
                    },
                    onCancel: { activePicker = nil }
                )
                .ignoresSafeArea()
            case .takePhoto:
                CameraPickerRepresentable(
                    mode: .photo,
                    onPicked: { source in
                        activePicker = nil
                        Task { await viewModel.enqueue(sources: [source]) }
                    },
                    onCancel: { activePicker = nil }
                )
                .ignoresSafeArea()
            case .takeVideo:
                CameraPickerRepresentable(
                    mode: .video,
                    onPicked: { source in
                        activePicker = nil
                        Task { await viewModel.enqueue(sources: [source]) }
                    },
                    onCancel: { activePicker = nil }
                )
                .ignoresSafeArea()
            case .external(let id):
                if let option = externalPickerOptions.first(where: { $0.id == id }) {
                    option.sheetContent(viewModel)
                }
            }
        }
        .fileImporter(
            isPresented: $isImportingFile,
            allowedContentTypes: viewModel.uploader?.filePickerContentTypes ?? [],
            allowsMultipleSelection: true,
            onCompletion: { result in
                if case .success(let urls) = result {
                    let sources = urls.map { UploadSource.file($0) }
                    Task { await viewModel.enqueue(sources: sources) }
                }
            }
        )
    }

    private func openDetail(for item: MediaGridItem) {
        // Re-resolve the detail VM at tap time so we don't capture a stale
        // snapshot if the underlying cache row was refreshed between the
        // cell rendering and the user's tap.
        guard let detailVM = viewModel.makeDetailVM(for: item) else { return }
        openedDetail = detailVM
    }

    @ToolbarContentBuilder private var filterMenu: some ToolbarContent {
        if searchText.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Section {
                        filterButton(for: nil)
                        ForEach(MediaKind.allCases, id: \.self) { kind in
                            filterButton(for: kind)
                        }
                    }
                    Section {
                        Button {
                            isAspectRatioMode.toggle()
                            AspectRatioPreference.save(isAspectRatioMode)
                            tracker.track(.mediaLibraryGridModeToggled(isAspectRatio: isAspectRatioMode))
                        } label: {
                            Label(
                                isAspectRatioMode ? Strings.squareGrid : Strings.aspectRatioGrid,
                                systemImage: isAspectRatioMode
                                    ? "rectangle.arrowtriangle.2.outward"
                                    : "rectangle.arrowtriangle.2.inward"
                            )
                        }
                    }
                } label: {
                    // Switch to the filled variant in the app accent color while
                    // a kind filter is active so the toolbar shows the library is
                    // filtered (the default toolbar tint renders black here).
                    // `Label` rather than a bare `Image`: the toolbar shows only
                    // the icon, and the title appears when a narrow toolbar
                    // moves the menu into its overflow menu.
                    if viewModel.kind == nil {
                        Label(Strings.filterMenuTitle, systemImage: "line.3.horizontal.decrease")
                    } else {
                        // The toolbar draws a `Label`'s icon as a template image
                        // in its own tint and ignores `foregroundStyle` on the
                        // label or the icon, so the color is baked into the image.
                        Label {
                            Text(Strings.filterMenuTitle)
                        } icon: {
                            Image(uiImage: activeFilterIcon)
                        }
                    }
                }
            }
        }
    }

    /// The search field goes in the toolbar only when both size classes are
    /// regular (iPad at full width), and in the search bar drawer otherwise.
    ///
    /// In the default placement, active search hides the Back button but
    /// iOS 27 still lets the edge swipe pop the screen. When a SwiftUI
    /// navigation link pushed it, SwiftUI then re-activated the search, which
    /// presented itself on the navigation controller and left its tab blank.
    /// The search bar drawer doesn't allow the swipe while search is active.
    ///
    /// The toolbar field keeps Back visible during search. On a Plus or Pro
    /// Max iPhone in landscape (regular width, compact height), tapping it
    /// after Dashboard > More > Media also left My Site blank. Comments checks
    /// the width alone because it can't be pushed that deep.
    private var searchPlacement: SearchFieldPlacement {
        horizontalSizeClass == .regular && verticalSizeClass == .regular
            ? .toolbar : .navigationBarDrawer(displayMode: .always)
    }

    private var activeFilterIcon: UIImage {
        let image = UIImage(systemName: "line.3.horizontal.decrease.circle.fill") ?? UIImage()
        // `UIAppColor.primary` is the window tint that `Color.accentColor`
        // resolves to inside views. Converted to `UIColor` outside a view,
        // `Color.accentColor` gave black (dark mode: white), as the app has no
        // AccentColor asset.
        return image.withTintColor(UIAppColor.primary, renderingMode: .alwaysOriginal)
    }

    @ToolbarContentBuilder private var addMenu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button(Strings.addMenuPhotoLibrary, systemImage: "photo.on.rectangle") {
                    activePicker = .photoLibrary
                }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button(Strings.addMenuTakePhoto, systemImage: "camera") {
                        activePicker = .takePhoto
                    }
                    Button(Strings.addMenuTakeVideo, systemImage: "video") {
                        activePicker = .takeVideo
                    }
                }
                Button(Strings.addMenuChooseFile, systemImage: "folder") {
                    isImportingFile = true
                }
                if !externalPickerOptions.isEmpty {
                    Section {
                        ForEach(externalPickerOptions) { option in
                            Button(option.label, systemImage: option.systemImage) {
                                activePicker = .external(id: option.id)
                            }
                        }
                        // TODO: AINFRA-1496 — when the server-side numeric size field
                        // lands, add a "View Usage" item here that opens
                        // MediaStorageDetailsView (V1 view, kept alive in the app target).
                    }
                }
            } label: {
                // `Label` so the overflow menu of a narrow toolbar shows a title.
                Label(Strings.addMenuTitle, systemImage: "plus")
            }
        }
    }

    @ViewBuilder private func filterButton(for kind: MediaKind?) -> some View {
        let title = kind?.title ?? Strings.filterAll
        let isSelected = kind == viewModel.kind
        Button {
            viewModel.setKind(kind)
        } label: {
            if isSelected {
                Label(title, systemImage: "checkmark")
            } else if let systemImage = kind?.systemImageName {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
    }

    @ViewBuilder private var libraryOverlay: some View {
        if viewModel.shouldDisplayInitialLoading {
            ProgressView()
        } else if let error = viewModel.errorToDisplay() {
            errorView(error)
        } else if viewModel.shouldDisplayFilterEmpty {
            ContentUnavailableView(Strings.emptyFiltered, systemImage: "photo.on.rectangle")
        } else if viewModel.shouldDisplayEmpty {
            ContentUnavailableView(Strings.empty, systemImage: "photo.on.rectangle")
        }
    }

    private func errorView(_ error: Error) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(error.localizedDescription)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button(Strings.errorRetry) {
                retryToken += 1
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}
