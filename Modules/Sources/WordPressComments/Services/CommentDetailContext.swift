import UIKit

/// Shares dependencies across comment detail and parent destinations.
@MainActor
final class CommentDetailContext {
    private let likeService: (any CommentLikeService)?
    private let service: any CommentsServiceProtocol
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

    func makeViewModel(id: Int64, seed: CommentListItem?, showsLikeButton: Bool = true) -> CommentDetailViewModel {
        siteModerator.prefetch()
        return CommentDetailViewModel(
            commentID: id,
            seed: seed,
            service: service,
            likeService: showsLikeButton ? likeService : nil,
            siteModerator: siteModerator,
            coordinator: coordinator,
            draftStore: draftStore,
            titleResolver: titleResolver,
            tracker: tracker,
            noticePresenter: noticePresenter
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
