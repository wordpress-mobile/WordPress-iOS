import SwiftUI
import UIKit
import WordPressCore

/// UIKit entry point for the dashboard and iPad detail column.
public enum CommentsHostingController {
    @MainActor
    public static func make(rootView: some View, openURL: @escaping @MainActor (URL) -> Void) -> UIViewController {
        let host = CommentsRootHostingController(rootView: rootView.openCommentLinks(using: openURL))
        host.navigationItem.largeTitleDisplayMode = .never
        return host
    }
}

extension View {
    func openCommentLinks(using openURL: @escaping @MainActor (URL) -> Void) -> some View {
        environment(
            \.openURL,
            OpenURLAction { url in
                openURL(url)
                return .handled
            }
        )
    }
}

private final class CommentsRootHostingController<Content: View>: UIHostingController<Content> {
    private weak var laidOutSearchController: UISearchController?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let searchController = navigationItem.searchController,
            searchController !== laidOutSearchController,
            let navigationController,
            navigationController.topViewController === self
        else { return }
        laidOutSearchController = searchController
        // SwiftUI can leave the initial search field over the title in a UIKit host.
        navigationController.navigationBar.setNeedsLayout()
        navigationController.navigationBar.layoutIfNeeded()
    }
}

/// Comments destination for a surrounding navigation container.
/// Use a site-specific view identity when changing the client.
public struct CommentsView: View {
    @StateObject private var context: CommentsContext

    public init(
        client: WordPressClient,
        likeService: (any CommentLikeService)? = nil,
        makeContentRenderer: @escaping @MainActor () -> any CommentContentRendering,
        tracker: any CommentsTracker,
        noticePresenter: any NoticePresenting,
        draftStore: any CommentDraftStoring,
        openURL: @escaping @MainActor (URL) -> Void
    ) {
        _context = StateObject(
            wrappedValue: CommentsContext(
                client: client,
                likeService: likeService,
                makeContentRenderer: makeContentRenderer,
                tracker: tracker,
                noticePresenter: noticePresenter,
                draftStore: draftStore,
                openURL: openURL
            )
        )
    }

    public var body: some View {
        CommentsSearchContainer(
            search: context.searchViewModel,
            listViewModels: context.listViewModels,
            context: context.detailContext
        )
        .openCommentLinks(using: context.detailContext.openURL)
    }
}

/// Keeps the lists and their shared dependencies alive across view updates.
@MainActor
private final class CommentsContext: ObservableObject {
    let listViewModels: [CommentsListFilter: CommentsListViewModel]
    let searchViewModel: CommentsSearchViewModel
    let detailContext: CommentDetailContext

    init(
        client: WordPressClient,
        likeService: (any CommentLikeService)?,
        makeContentRenderer: @escaping @MainActor () -> any CommentContentRendering,
        tracker: any CommentsTracker,
        noticePresenter: any NoticePresenting,
        draftStore: any CommentDraftStoring,
        openURL: @escaping @MainActor (URL) -> Void
    ) {
        let service = CommentsService(client: client)
        let titleResolver = PostTitleResolver(fetcher: PostTitleResolver.liveFetcher(client: client))
        let coordinator = CommentsModerationCoordinator(service: service, tracker: tracker)

        detailContext = CommentDetailContext(
            service: service,
            likeService: likeService,
            capabilities: CommentsCapabilities(client: client),
            coordinator: coordinator,
            draftStore: draftStore,
            titleResolver: titleResolver,
            tracker: tracker,
            noticePresenter: noticePresenter,
            makeContentRenderer: makeContentRenderer,
            openURL: openURL
        )

        listViewModels = CommentsTabView.makeViewModels(
            service: service,
            titleResolver: titleResolver,
            coordinator: coordinator,
            siteModerator: detailContext.siteModerator
        )

        searchViewModel = CommentsSearchViewModel(
            service: service,
            onItemsAppended: { titleResolver.resolve($0.map(\.post)) },
            changeEvents: coordinator.events.eraseToAnyPublisher(),
            siteModerator: detailContext.siteModerator
        )
    }
}
