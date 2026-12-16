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
    let backend: any MediaSiteBackend
    let tracker: any MediaTracker
    var externalPickerOptions: [ExternalMediaPickerOption] = []

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var isAspectRatioMode = AspectRatioPreference.load()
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
    @State private var isPresentingDeleteConfirm = false
    @StateObject private var presentationReadiness = PresentationReadinessProbe()

    private var isAnyLibrarySheetPresented: Bool {
        activePicker != nil || isImportingFile || isPresentingUploads
    }

    private var shouldCancelInitialAction: Bool {
        isAnyLibrarySheetPresented
            || openedDetail != nil
            || viewModel.isSelectionModeActive
            || isSearchPresented
            || !searchText.isEmpty
    }

    private enum ActivePicker: Hashable, Identifiable {
        case photoLibrary, takePhoto, takeVideo
        case external(id: String)
        var id: Self { self }
    }

    private var deleteConfirmMessage: String {
        let count = viewModel.selectedIDs.count
        return count == 1 ? Strings.detailDeleteConfirmation : Strings.selectionDeleteConfirmationMany
    }

    var body: some View {
        ZStack {
            if searchText.isEmpty {
                VStack(spacing: 0) {
                    if let summary = viewModel.bannerSummary {
                        BannerView(
                            summary: summary,
                            onTap: viewModel.isSelectionModeActive
                                ? nil
                                : {
                                    isPresentingUploads = true
                                }
                        )
                    }
                    MediaGridView(items: viewModel.displayItems, isAspectRatioMode: isAspectRatioMode) { item in
                        cellContent(for: item)
                    }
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
                    backend: backend,
                    tracker: tracker,
                    searchText: $searchText,
                    isAspectRatioMode: isAspectRatioMode,
                    webPageFactory: viewModel.webPageFactory,
                    shareService: viewModel.shareService,
                    noticePresenter: viewModel.noticePresenter,
                    mediaHost: viewModel.mediaHost,
                    videoPressURLSource: viewModel.videoPressURLSource,
                    capabilities: viewModel.detailCapabilities,
                    openDetail: { openedDetail = $0 }
                )
            }
        }
        .background(MediaDetailLink(selection: $openedDetail))
        .background(PresentationReadinessObserver(probe: presentationReadiness).accessibilityHidden(true))
        // The library load/observe tasks live on the always-present container,
        // not inside the `searchText.isEmpty` branch, so toggling search does
        // not tear them down and re-fire a full reload.
        .task {
            guard !didTrackOpened else { return }
            didTrackOpened = true
            tracker.track(.mediaLibraryOpened)
        }
        .task { await runInitialActionIfNeeded() }
        .task { await viewModel.loadIfNeeded() }
        .task { await viewModel.observe() }
        .onChange(of: shouldCancelInitialAction) { _, shouldCancel in
            if shouldCancel {
                _ = viewModel.takeInitialAction()
            }
        }
        .onDisappear {
            _ = viewModel.takeInitialAction()
        }
        .navigationTitle(Strings.title)
        // Search is suppressed entirely in selection mode: leaving it live let
        // the user swap to the search results view while the selection toolbar
        // (and its trash/share actions) kept operating on now-off-screen items.
        // Clearing searchText on entry guarantees the library grid (not stale
        // search results) is what's selected against.
        // The conditional `.searchable` hangs off a zero-size background leaf
        // (its preference still reaches the hosting navigation item) so that
        // toggling selection mode swaps only that leaf; wrapping the main
        // content in a ConditionalContent branch instead would reset the
        // subtree's identity, discarding grid scroll position and re-firing
        // the load/observe/analytics tasks above.
        .background {
            if !viewModel.isSelectionModeActive {
                Color.clear
                    .searchable(
                        text: $searchText,
                        isPresented: $isSearchPresented,
                        placement: searchPlacement,
                        prompt: Strings.searchPrompt
                    )
            }
        }
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onChange(of: viewModel.isSelectionModeActive) { _, isActive in
            if isActive {
                searchText = ""
                isSearchPresented = false
            }
        }
        .toolbar {
            if viewModel.isSelectionModeActive {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(Strings.commonDone) { viewModel.exitSelectionMode() }
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(Strings.selectionSelect) { viewModel.enterSelectionMode() }
                        // Enablement tracks the visible (kind-filtered) grid, not
                        // the unfiltered item set, so Select can't enter a Done-only
                        // dead end over an empty filtered grid.
                        .disabled(!viewModel.canEnterSelectionMode)
                }
                filterMenu
                if viewModel.canAddMedia {
                    addMenu
                }
            }
        }
        // The selection bar is a safe-area inset, not a
        // `ToolbarItemGroup(placement: .bottomBar)`: this screen is a
        // `UIHostingController` pushed on a UIKit navigation controller (no
        // `NavigationStack` ancestor), and in that arrangement SwiftUI
        // silently drops bottom-bar toolbar items. Top-bar items bridge
        // through `navigationItem`, but nothing populates the UIKit toolbar
        // (V1's `SiteMediaViewController` sets `toolbarItems` +
        // `setToolbarHidden` by hand). The inset also keeps the last grid
        // row reachable above the bar.
        .safeAreaInset(edge: .bottom) {
            if viewModel.isSelectionModeActive {
                selectionToolbar
            }
        }
        .navigationBarBackButtonHidden(viewModel.isSelectionModeActive)
        .errorAlert(Strings.detailUnableToDeleteTitle, message: $viewModel.bulkDeleteErrorMessage)
        .errorAlert(Strings.detailUnableToShareTitle, message: $viewModel.bulkShareErrorMessage)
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

    /// Wraps openable grid cells in the interaction that matches the current mode.
    /// Placeholder cells (.fetching / .missing / .failed) stay static so taps
    /// don't push or select a half-baked detail screen.
    @ViewBuilder private func cellContent(for item: MediaGridItem) -> some View {
        let isPendingDelete = viewModel.pendingDeleteIDs.contains(item.id)
        let tileID = MediaGridCell.accessibilityIdentifier(for: item.id)

        if isPendingDelete {
            MediaGridCell(
                item: item,
                isAspectRatioMode: isAspectRatioMode,
                mediaHost: viewModel.mediaHost,
                videoPressURLSource: viewModel.videoPressURLSource
            )
            .accessibilityIdentifier(tileID)
            .overlay { ProgressView().tint(.white).shadow(radius: 2) }
            .opacity(0.4)
            .allowsHitTesting(false)
            .accessibilityValue(Strings.cellDeletingAccessibilityValue)
            .disabled(true)
        } else if viewModel.isSelectionModeActive {
            if viewModel.canOpenDetail(for: item) {
                let isSelected = viewModel.isSelected(item)
                Button {
                    viewModel.toggleSelection(for: item)
                } label: {
                    MediaGridCell(
                        item: item,
                        isAspectRatioMode: isAspectRatioMode,
                        mediaHost: viewModel.mediaHost,
                        videoPressURLSource: viewModel.videoPressURLSource
                    )
                    .overlay(alignment: .topTrailing) {
                        selectionBadge(isSelected: isSelected)
                            .opacity(viewModel.isPreparingBulkShare ? 0.5 : 1.0)
                    }
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isPreparingBulkShare)
                .accessibilityRepresentation {
                    Button(item.accessibilityLabel) {
                        viewModel.toggleSelection(for: item)
                    }
                    .disabled(viewModel.isPreparingBulkShare)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityValue(isSelected ? Strings.accessibilitySelected : Strings.accessibilityNotSelected)
                    .accessibilityIdentifier(tileID)
                }
            } else {
                MediaGridCell(
                    item: item,
                    isAspectRatioMode: isAspectRatioMode,
                    mediaHost: viewModel.mediaHost,
                    videoPressURLSource: viewModel.videoPressURLSource
                )
                .opacity(0.4)
            }
        } else {
            if viewModel.canOpenDetail(for: item) {
                Button {
                    openDetail(for: item)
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
                        openDetail(for: item)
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
            .accessibilityIdentifier("media-add-menu")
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

    /// Bottom selection bar (trash / count title / share), presented as a
    /// safe-area inset while selection mode is active. The hidden trash
    /// placeholder keeps the title centered when deletion is unsupported.
    private var selectionToolbar: some View {
        HStack {
            if viewModel.detailCapabilities.supportsDeletion {
                Button {
                    isPresentingDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel(Strings.selectionDeleteAccessibilityLabel)
                .disabled(viewModel.selectedIDs.isEmpty || viewModel.isPreparingBulkShare)
                // Attached to the trash button, not the screen: on iOS 26+ the
                // dialog is a popover anchored to the view that owns it, and on
                // the screen it pointed at the top of the grid, covering the
                // selection.
                .confirmationDialog(
                    deleteConfirmMessage,
                    isPresented: $isPresentingDeleteConfirm,
                    titleVisibility: .visible
                ) {
                    Button(Strings.detailDeleteAction, role: .destructive) {
                        Task { await viewModel.confirmBulkDelete() }
                    }
                    Button(Strings.commonCancel, role: .cancel) {}
                }
            } else {
                Image(systemName: "trash")
                    .hidden()
                    .accessibilityHidden(true)
            }
            Spacer()
            Text(viewModel.selectionToolbarTitle).font(.headline)
            Spacer()
            shareToolbarButton
                // Wraps both the spinner and the button, so the presenter
                // keeps its identity when the download finishes and the
                // spinner turns back into the button.
                .background {
                    ShareSheetPresenter(payload: viewModel.sharePayload) { payload, completed in
                        viewModel.reportShareDismissed(payload, completed: completed)
                    }
                    .accessibilityHidden(true)
                }
        }
        .font(.title3)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    @ViewBuilder private var shareToolbarButton: some View {
        if viewModel.isPreparingBulkShare {
            ProgressView()
                .accessibilityLabel(Strings.shareAccessibilityPreparing)
        } else {
            Button {
                viewModel.startBulkShare()
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel(Strings.commonShare)
            .disabled(viewModel.selectedIDs.isEmpty)
        }
    }

    @ViewBuilder private func selectionBadge(isSelected: Bool) -> some View {
        ZStack {
            Circle()
                .fill(isSelected ? Color.accentColor : Color.clear)
                .frame(width: 24, height: 24)
            Circle()
                .stroke(Color.white.opacity(isSelected ? 1.0 : 0.85), lineWidth: 2)
                .frame(width: 24, height: 24)
            if isSelected {
                // A fixed size, because the circle is fixed: a Dynamic Type
                // glyph spilled out of it at accessibility sizes. The cell's
                // accessibility traits and value still report the selection.
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .accessibilityHidden(true)
            }
        }
        .padding(6)
        .accessibilityHidden(true)
    }

    private func runInitialActionIfNeeded() async {
        let isReady = await waitUntilReadyToPresentSheet()
        // Taken on every path, so the action is used up even when no picker opens.
        let action = viewModel.takeInitialAction()
        guard let action,
            isReady,
            !Task.isCancelled,
            !shouldCancelInitialAction,
            presentationReadiness.isReadyToPresentSheet
        else {
            return
        }
        switch action {
        case .openPhotosPicker:
            Loggers.mediaLibrary.debug("Initial action ready; opening Photos picker")
            activePicker = .photoLibrary
        }
    }

    private func waitUntilReadyToPresentSheet() async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: Constants.initialActionReadinessTimeout)
        var lastBlockingReason: PresentationBlockingReason?

        while viewModel.hasPendingInitialAction,
            !Task.isCancelled,
            !shouldCancelInitialAction
        {
            guard let reason = presentationReadiness.blockingReason else {
                return true
            }
            if reason != lastBlockingReason {
                Loggers.mediaLibrary.debug(
                    "Initial action waiting for sheet readiness: \(reason.logDescription)"
                )
                lastBlockingReason = reason
            }
            guard clock.now < deadline else {
                Loggers.mediaLibrary.debug(
                    "Initial action dropped after readiness timeout (\(lastBlockingReason?.logDescription ?? "unknown"))"
                )
                return false
            }
            do {
                try await Task.sleep(for: Constants.initialActionReadinessPollInterval)
            } catch {
                return false
            }
        }
        return false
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
                // A `.task(id:)` keyed on a retry counter re-runs whenever the
                // view reappears (detail pop, tab switch), so retry runs here.
                Task { await viewModel.refresh() }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}

private enum Constants {
    /// Maximum wait for push/column transitions and closing sheets to finish
    /// before dropping a pending initial action.
    static let initialActionReadinessTimeout: Duration = .seconds(3)
    static let initialActionReadinessPollInterval: Duration = .milliseconds(50)
}
