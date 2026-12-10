import Foundation
import WordPressAPI
@testable import WordPressComments

@MainActor
func makeResolver() -> PostTitleResolver {
    PostTitleResolver(fetcher: { _ in PostTitleResolver.FetchResult(titles: [:]) })
}

@MainActor
func makeDetailContext(
    service: FakeCommentsService = FakeCommentsService(),
    capabilities: FakeCommentsCapabilities = FakeCommentsCapabilities(),
    openURL: @escaping @MainActor (URL) -> Void = { _ in }
) -> CommentDetailContext {
    CommentDetailContext(
        service: service,
        capabilities: capabilities,
        coordinator: CommentsModerationCoordinator(service: service),
        draftStore: FakeCommentDraftStore(),
        titleResolver: makeResolver(),
        tracker: nil,
        noticePresenter: FakeNoticePresenter(),
        makeContentRenderer: { FakeContentRenderer() },
        openURL: openURL
    )
}

/// `allowedMethods` becomes the `self` link's target hints, and
/// `allowHeader` the single-comment response's `Allow` header; nil omits each.
func makeDetail(
    id: Int64 = 1,
    parent: Int64 = 0,
    post: Int64 = 10,
    status: CommentStatus = .approved,
    editContext: Bool = false,
    content: String = "raw",
    allowedMethods: [String]? = nil,
    allowHeader: [String]? = nil
) -> CommentDetail {
    var detail =
        if editContext {
            CommentDetail(
                comment: .editDetailBuilder(
                    id: id,
                    content: content,
                    post: post,
                    parent: parent,
                    status: status,
                    allowedMethods: allowedMethods
                )
            )
        } else {
            CommentDetail(
                comment: .detailBuilder(
                    id: id,
                    post: post,
                    parent: parent,
                    status: status,
                    allowedMethods: allowedMethods
                )
            )
        }
    detail.allowHeaderPermission = CommentModerationPermission(allowedMethods: allowHeader)
    return detail
}

/// A detail whose content differs from `makeDetail`'s defaults, standing in for
/// the server's response to an edit.
func makeEditedDetail(id: Int64 = 1, contentHTML: String, contentRaw: String?) -> CommentDetail {
    var detail = makeDetail(id: id)
    detail.contentHTML = contentHTML
    detail.contentRaw = contentRaw
    return detail
}

@MainActor
func makeVM(
    commentID: Int64 = 1,
    seed: CommentListItem? = nil,
    service: any CommentsServiceProtocol,
    likeService: (any CommentLikeService)? = nil,
    capabilities: FakeCommentsCapabilities = FakeCommentsCapabilities(),
    resolver: CommentsCapabilityResolver? = nil,
    coordinator: CommentsModerationCoordinator? = nil,
    draftStore: any CommentDraftStoring = FakeCommentDraftStore(),
    tracker: (any CommentsTracker)? = nil,
    noticePresenter: (any NoticePresenting)? = nil
) -> CommentDetailViewModel {
    CommentDetailViewModel(
        commentID: commentID,
        seed: seed,
        service: service,
        likeService: likeService,
        siteModerator: resolver ?? CommentsCapabilityResolver(capabilities: capabilities),
        coordinator: coordinator ?? CommentsModerationCoordinator(service: FakeCommentsService()),
        draftStore: draftStore,
        titleResolver: makeResolver(),
        tracker: tracker,
        noticePresenter: noticePresenter
    )
}

/// A resolver whose lookup has already landed with `isSiteModerator`,
/// standing in for the context's prefetch finishing before a detail screen
/// opens.
@MainActor
func makeResolvedSiteModerator(isSiteModerator: Bool) async -> CommentsCapabilityResolver {
    let capabilities = FakeCommentsCapabilities()
    capabilities.isSiteModerator = isSiteModerator
    let resolver = CommentsCapabilityResolver(capabilities: capabilities)
    _ = await resolver.resolve()
    return resolver
}

/// A view model whose authoritative fetch has landed with edit context at
/// `status`, so the toolbar is enabled and actions run through `coordinator`.
@MainActor
func makeLoadedVM(
    status: CommentStatus = .hold,
    coordinator: CommentsModerationCoordinator? = nil,
    noticePresenter: (any NoticePresenting)? = nil
) async -> CommentDetailViewModel {
    let service = FakeCommentsService()
    service.fetchCommentResult = .success(makeDetail(id: 1, status: status, editContext: true))
    let vm = makeVM(service: service, coordinator: coordinator, noticePresenter: noticePresenter)
    await vm.onAppear()
    return vm
}
