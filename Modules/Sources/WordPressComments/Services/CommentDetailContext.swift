import UIKit
import WordPressCore

/// Shares dependencies across comment detail and parent destinations.
@MainActor
final class CommentDetailContext {
    private let likeService: (any CommentLikeService)?
    let service: any CommentsServiceProtocol
    /// Shared by every detail view model and list, so the site moderator
    /// value resolves once while the list loads and later screens read it
    /// synchronously.
    let siteModerator: CommentsCapabilityResolver
    let coordinator: CommentsModerationCoordinator
    private let draftStore: any CommentDraftStoring
    let titleResolver: PostTitleResolver
    private let tracker: (any CommentsTracker)?
    let noticePresenter: any NoticePresenting
    let openURL: @MainActor (URL) -> Void
    private let makeContentRenderer: @MainActor () -> any CommentContentRendering

    init(
        service: any CommentsServiceProtocol,
        likeService: (any CommentLikeService)? = nil,
        capabilities: any CommentsCapabilitiesProtocol,
        coordinator: CommentsModerationCoordinator,
        draftStore: any CommentDraftStoring,
        titleResolver: PostTitleResolver,
        tracker: (any CommentsTracker)?,
        noticePresenter: any NoticePresenting,
        makeContentRenderer: @escaping @MainActor () -> any CommentContentRendering,
        openURL: @escaping @MainActor (URL) -> Void
    ) {
        self.likeService = likeService
        self.service = service
        self.siteModerator = CommentsCapabilityResolver(capabilities: capabilities)
        self.coordinator = coordinator
        self.draftStore = draftStore
        self.titleResolver = titleResolver
        self.tracker = tracker
        self.noticePresenter = noticePresenter
        self.makeContentRenderer = makeContentRenderer
        self.openURL = openURL
        self.siteModerator.prefetch()
    }

    convenience init(
        client: WordPressClient,
        likeService: (any CommentLikeService)?,
        makeContentRenderer: @escaping @MainActor () -> any CommentContentRendering,
        tracker: any CommentsTracker,
        noticePresenter: any NoticePresenting,
        draftStore: any CommentDraftStoring,
        openURL: @escaping @MainActor (URL) -> Void
    ) {
        let service = CommentsService(client: client)
        self.init(
            service: service,
            likeService: likeService,
            capabilities: CommentsCapabilities(client: client),
            coordinator: CommentsModerationCoordinator(service: service, tracker: tracker),
            draftStore: draftStore,
            titleResolver: PostTitleResolver(fetcher: PostTitleResolver.liveFetcher(client: client)),
            tracker: tracker,
            noticePresenter: noticePresenter,
            makeContentRenderer: makeContentRenderer,
            openURL: openURL
        )
    }

    func makeViewModel(
        id: Int64,
        seed: CommentListItem?,
        showsLikeButton: Bool = true,
        likeService: (any CommentLikeService)? = nil,
        onChange: (@MainActor (CommentDetailChange) -> Void)? = nil,
        viewOnWeb: (@MainActor () -> Void)? = nil
    ) -> CommentDetailViewModel {
        siteModerator.prefetch()
        return CommentDetailViewModel(
            commentID: id,
            seed: seed,
            service: service,
            likeService: showsLikeButton ? (likeService ?? self.likeService) : nil,
            siteModerator: siteModerator,
            coordinator: coordinator,
            draftStore: draftStore,
            titleResolver: titleResolver,
            tracker: tracker,
            noticePresenter: noticePresenter,
            onChange: onChange,
            viewOnWeb: viewOnWeb
        )
    }

    func makeReviewSession(batch: [CommentListItem]) -> CommentReviewViewModel? {
        guard !batch.isEmpty else { return nil }
        // The session holds the context strongly; the context never holds a session.
        return CommentReviewViewModel(
            batch: batch,
            coordinator: coordinator,
            noticePresenter: noticePresenter,
            makeDetail: { self.makeViewModel(id: $0.id, seed: $0, showsLikeButton: false) }
        )
    }

    func makeReviewView(session: CommentReviewViewModel) -> CommentReviewView {
        CommentReviewView(
            viewModel: session,
            titleResolver: titleResolver,
            makeContentRenderer: makeRenderer
        )
    }

    func makeRenderer() -> any CommentContentRendering {
        let renderer = makeContentRenderer()
        renderer.onLinkTapped = openURL
        return renderer
    }
}
