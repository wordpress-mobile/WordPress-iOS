import DesignSystem
import SwiftUI
import UIKit

/// The fixed-region comment detail and moderation screen: a pinned status pill
/// and author header, an optional "In reply to" strip, the internally
/// scrolling content region, and a pinned bottom moderation toolbar hosted via
/// `.safeAreaInset(edge: .bottom)` (never `.toolbar(placement: .bottomBar)`,
/// which does not render in a UIKit-hosted `UIHostingController`). Accessibility
/// text sizes use the navigation menu in compact height; the two largest use it
/// in every height class.
struct CommentDetailView: View {
    @StateObject private var viewModel: CommentDetailViewModel
    @ObservedObject private var titleResolver: PostTitleResolver

    private let reservesTabBarSpace: Bool
    private let isHostManaged: Bool
    private let hostBarContent: AnyView?
    private let context: CommentDetailContext
    @StateObject private var contentRenderer: ContentRenderer

    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        commentID: Int64,
        seed: CommentListItem?,
        context: CommentDetailContext,
        likeService: (any CommentLikeService)? = nil,
        isHostManaged: Bool = false,
        reservesTabBarSpace: Bool = true,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil,
        viewOnWeb: (@MainActor () -> Void)? = nil,
        hostBarContent: AnyView? = nil
    ) {
        self.reservesTabBarSpace = reservesTabBarSpace
        self.isHostManaged = isHostManaged
        self.hostBarContent = hostBarContent
        self.context = context
        _viewModel = StateObject(
            wrappedValue: context.makeViewModel(
                id: commentID,
                seed: seed,
                likeService: likeService,
                onChange: onChange,
                viewOnWeb: viewOnWeb
            )
        )
        titleResolver = context.titleResolver
        _contentRenderer = StateObject(wrappedValue: ContentRenderer(context: context))
    }

    @MainActor
    private final class ContentRenderer: ObservableObject {
        let renderer: any CommentContentRendering

        init(context: CommentDetailContext) {
            renderer = context.makeRenderer()
        }
    }

    var body: some View {
        CommentDetailBody(
            viewModel: viewModel,
            titleResolver: titleResolver,
            renderer: contentRenderer.renderer,
            parentDestination: {
                CommentDetailView(
                    commentID: $0.id,
                    seed: $0,
                    context: context,
                    reservesTabBarSpace: reservesTabBarSpace
                )
            },
            retry: { Task { await viewModel.retry() } }
        )
        .openCommentLinks(using: context.openURL)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomToolbar }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comment-detail")
        // Search can retain a keyboard inset after rotation. Detail has no text input.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .toolbar {
            trailingToolbarItems
            if let hostBarContent {
                ToolbarItem(placement: .topBarTrailing) { hostBarContent }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.onAppear() }
        // The comment no longer exists, so there is nothing left to show.
        .onChange(of: viewModel.isDeleted) { _, isDeleted in
            if isDeleted && !isHostManaged { dismiss() }
        }
        .sheet(item: $viewModel.composer) { composer in
            CommentComposerView(viewModel: composer) { viewModel.composerClosed($0) }
                .presentationDetents([.large])
        }
    }

    @ViewBuilder
    private var bottomToolbar: some View {
        let model = viewModel.toolbarModel
        if model != .hidden && !usesModerationMenu {
            CommentModerationToolbar(
                model: model,
                reservesTabBarSpace: reservesTabBarSpace,
                isEnabled: viewModel.isToolbarEnabled,
                pendingAction: viewModel.pendingAction,
                trashConfirmation: viewModel.trashConfirmation
            ) { action in
                viewModel.perform(action)
            }
        }
    }

    private var usesModerationMenu: Bool {
        Self.usesModerationMenu(verticalSizeClass: verticalSizeClass, dynamicTypeSize: dynamicTypeSize)
    }

    static func usesModerationMenu(
        verticalSizeClass: UserInterfaceSizeClass?,
        dynamicTypeSize: DynamicTypeSize
    ) -> Bool {
        dynamicTypeSize >= .accessibility4
            || (verticalSizeClass == .compact && dynamicTypeSize.isAccessibilitySize)
    }

    /// Host bar content takes the Like button's place in the bar.
    private var showsLikeInMenu: Bool {
        hostBarContent != nil && viewModel.showsLike
    }

    private var likeSymbol: String {
        viewModel.isLiked ? "star.fill" : "star"
    }

    @ToolbarContentBuilder
    private var trailingToolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if viewModel.showsLike && !showsLikeInMenu {
                Button {
                    viewModel.toggleLike()
                } label: {
                    Image(systemName: likeSymbol)
                        .symbolEffect(.bounce, value: viewModel.confirmedLikes)
                }
                .tint(viewModel.isLiked ? AppColor.primary : nil)
                .disabled(!viewModel.canLike)
                .accessibilityLabel(Strings.detailLike)
                .accessibilityAddTraits(viewModel.isLiked ? .isSelected : [])
                .accessibilityShowsLargeContentViewer {
                    Label(Strings.detailLike, systemImage: likeSymbol)
                }
                .accessibilityIdentifier("comment-detail-like-button")
                .sensoryFeedback(.impact(weight: .light), trigger: viewModel.confirmedLikes)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if viewModel.showsReply {
                Button(Strings.detailReply, systemImage: "arrowshape.turn.up.left") {
                    viewModel.replyTapped()
                }
                .disabled(!viewModel.canReply)
                .accessibilityIdentifier("comment-detail-reply-button")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            let shareLink = viewModel.shareLink
            let menuAction = viewModel.toolbarModel.menuAction
            let moderationModel = usesModerationMenu ? viewModel.toolbarModel : .hidden
            if viewModel.showsEdit || shareLink != nil || menuAction != nil || moderationModel != .hidden
                || showsLikeInMenu
            {
                CommentModerationMenu(
                    model: moderationModel,
                    isEnabled: viewModel.isToolbarEnabled,
                    isPerformingAction: usesModerationMenu && viewModel.pendingAction != nil,
                    trashConfirmation: viewModel.trashConfirmation,
                    perform: { viewModel.perform($0) }
                ) {
                    if showsLikeInMenu {
                        Button(Strings.detailLike, systemImage: likeSymbol) {
                            viewModel.toggleLike()
                        }
                        .disabled(!viewModel.canLike)
                        .accessibilityAddTraits(viewModel.isLiked ? .isSelected : [])
                        .accessibilityIdentifier("comment-detail-like-button")
                    }
                    if viewModel.showsEdit {
                        Button(Strings.detailEdit, systemImage: "pencil") { viewModel.editTapped() }
                            .disabled(!viewModel.canEdit)
                    }
                    if let shareLink {
                        ShareLink(item: shareLink)
                    }
                    // The secondary moderation move shares the toolbar's
                    // enablement so it can't fire on seed data or during a
                    // mutation.
                    if let menuAction {
                        Section {
                            Button(menuAction.title, systemImage: menuAction.systemImage, role: menuAction.role) {
                                viewModel.perform(menuAction)
                            }
                            .disabled(!viewModel.isToolbarEnabled)
                        }
                    }
                }
            }
        }
    }
}

/// The fixed regions every detail presentation shares: the status pill and
/// author header, the optional "In reply to" strip, and the content region.
/// The ordinary screen and the review sheet add their own toolbars and
/// lifecycle around it.
struct CommentDetailBody: View {
    @ObservedObject var viewModel: CommentDetailViewModel
    @ObservedObject var titleResolver: PostTitleResolver
    let renderer: any CommentContentRendering
    /// Review sessions leave parent context unlinked.
    var parentDestination: ((CommentListItem) -> CommentDetailView)?
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let header = viewModel.header {
                VStack(alignment: .leading, spacing: 12) {
                    CommentStatusPill(status: header.status)
                    CommentAuthorHeader(
                        header: header,
                        titleState: titleResolver.titleState(for: header.postID),
                        detail: viewModel.loadedDetail
                    )
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
            if let parent = viewModel.parentPreview {
                Divider()
                parentStrip(parent)
                    .padding(.horizontal)
                    .padding(.vertical, 10)
            }
            Divider()
            contentRegion
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func parentStrip(_ parent: CommentListItem) -> some View {
        if let parentDestination {
            NavigationLink {
                parentDestination(parent)
            } label: {
                CommentParentStrip(parent: parent, showsDisclosureIndicator: true)
            }
            .buttonStyle(.plain)
        } else {
            CommentParentStrip(parent: parent)
        }
    }

    @ViewBuilder
    private var contentRegion: some View {
        switch viewModel.content {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            ContentUnavailableView {
                Label(Strings.detailErrorTitle, systemImage: "exclamationmark.triangle")
            } actions: {
                if let viewOnWeb = viewModel.viewOnWeb {
                    Button(Strings.detailViewOnWeb, action: viewOnWeb)
                }
                Button(Strings.errorRetry, action: retry)
                    .buttonStyle(.borderedProminent)
            }
        case .loaded(let detail):
            CommentContentRegion(renderer: renderer, html: detail.contentHTML)
        }
    }
}

#if DEBUG
/// Renders comment HTML as plain text inside a scroll view. Stands in for the
/// production WebKit-backed renderer so the preview stays self-contained.
private final class StubContentRenderer: NSObject, CommentContentRendering {
    let scrollView = UIScrollView()
    private let label = UILabel()

    var view: UIView { scrollView }
    var onLinkTapped: ((URL) -> Void)?

    override init() {
        super.init()
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            label.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),
            label.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32)
        ])
    }

    func render(html: String) {
        label.text = html.makePlainText()
    }
}

private struct PreviewNoticePresenter: NoticePresenting {
    func present(title: String) {}
}

#Preview {
    let service = PreviewCommentsService(fetchedStatus: .pending, numberOfReplies: 2)
    let coordinator = CommentsModerationCoordinator(service: service)
    let titleResolver = PostTitleResolver(fetcher: { _ in
        PostTitleResolver.FetchResult(titles: [10: "Reviewing the 2027 Upgrade"])
    })
    let context = CommentDetailContext(
        service: service,
        capabilities: PreviewCapabilities(),
        coordinator: coordinator,
        draftStore: PreviewCommentDraftStore(),
        titleResolver: titleResolver,
        tracker: nil,
        noticePresenter: PreviewNoticePresenter(),
        makeContentRenderer: { StubContentRenderer() },
        openURL: { _ in }
    )
    return NavigationStack {
        CommentDetailView(commentID: 1, seed: nil, context: context)
    }
}
#endif
