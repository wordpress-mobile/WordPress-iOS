import SwiftUI
import WordPressCore
import WordPressUI

struct CommentsTabView: View {
    @State private var selectedFilter: CommentsListFilter = .all
    @State private var reviewSession: CommentReviewViewModel?
    private let viewModels: [CommentsListFilter: CommentsListViewModel]

    private let context: CommentDetailContext

    init(
        viewModels: [CommentsListFilter: CommentsListViewModel],
        context: CommentDetailContext
    ) {
        self.context = context
        self.viewModels = viewModels
    }

    /// Builds one view model per filter tab, all alive for the screen's
    /// lifetime, including stale retries when returning from detail.
    ///
    /// The All view model is built first so Pending and Approved can seed
    /// their first appearance from its loaded items. All is a strict
    /// superset of both under the same sort key, so the filtered items are
    /// a true prefix of each tab's list. Spam and Trash can't seed: core's
    /// status=all excludes them.
    /// Every tab subscribes to the coordinator's events so a change made on
    /// the detail screen reconciles each loaded list in place without a
    /// refetch. Tabs share the site moderator fallback for row permissions.
    @MainActor
    static func makeViewModels(
        service: any CommentsServiceProtocol,
        titleResolver: PostTitleResolver,
        coordinator: CommentsModerationCoordinator,
        siteModerator: CommentsCapabilityResolver
    ) -> [CommentsListFilter: CommentsListViewModel] {
        let changeEvents = coordinator.events.eraseToAnyPublisher()
        var models: [CommentsListFilter: CommentsListViewModel] = [:]
        let resolve: @MainActor ([CommentListItem]) -> Void = { [titleResolver] items in
            titleResolver.resolve(items.map(\.post))
        }
        let allViewModel = CommentsListViewModel(
            filter: .all,
            service: service,
            onItemsAppended: resolve,
            changeEvents: changeEvents,
            siteModerator: siteModerator
        )
        models[.all] = allViewModel
        for filter in [CommentsListFilter.pending, .approved] {
            models[filter] = CommentsListViewModel(
                filter: filter,
                service: service,
                seedItems: { [weak allViewModel] in
                    guard let allViewModel, allViewModel.hasLoaded else { return [] }
                    return allViewModel.items.filter { filter.matches($0.status) }
                },
                onItemsAppended: resolve,
                changeEvents: changeEvents,
                siteModerator: siteModerator
            )
        }
        for filter in [CommentsListFilter.spam, .trash] {
            models[filter] = CommentsListViewModel(
                filter: filter,
                service: service,
                onItemsAppended: resolve,
                changeEvents: changeEvents,
                siteModerator: siteModerator
            )
        }
        return models
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            if let viewModel = viewModels[selectedFilter] {
                CommentsListView(
                    viewModel: viewModel,
                    titleResolver: context.titleResolver,
                    context: context,
                    review: { batch in
                        guard reviewSession == nil else { return }
                        reviewSession = context.makeReviewSession(batch: batch)
                    }
                )
            }
        }
        .sheet(item: $reviewSession) { session in
            context.makeReviewView(session: session)
                .openCommentLinks(using: context.openURL)
        }
        .task {
            await reloadStaleTabs()
        }
    }

    func reloadStaleTabs() async {
        await withTaskGroup(of: Void.self) { group in
            for viewModel in viewModels.values {
                group.addTask { await viewModel.reloadIfStale() }
            }
        }
    }

    private var tabBar: some View {
        AdaptiveTabBarRepresentable(
            items: CommentsListFilter.allCases,
            selection: $selectedFilter
        )
        .frame(height: AdaptiveTabBar.tabBarHeight)
    }
}

// Private copy of the SwiftUI bridge for WordPressUI's AdaptiveTabBar. The
// original lives private inside CustomPostTabView in the app target; promoting
// a shared public wrapper is deliberately out of M1 scope.
private struct AdaptiveTabBarRepresentable: UIViewRepresentable {
    let items: [CommentsListFilter]
    @Binding var selection: CommentsListFilter

    func makeUIView(context: Context) -> AdaptiveTabBar {
        let tabBar = AdaptiveTabBar()
        tabBar.preferredFont = UIFont.preferredFont(forTextStyle: .subheadline)
        tabBar.items = items
        tabBar.addTarget(
            context.coordinator,
            action: #selector(Coordinator.tabChanged(_:)),
            for: .valueChanged
        )
        return tabBar
    }

    func updateUIView(_ uiView: AdaptiveTabBar, context: Context) {
        if let index = items.firstIndex(of: selection), uiView.selectedIndex != index {
            uiView.setSelectedIndex(index, animated: true)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(items: items, selection: $selection)
    }

    final class Coordinator: NSObject {
        let items: [CommentsListFilter]
        @Binding var selection: CommentsListFilter

        init(items: [CommentsListFilter], selection: Binding<CommentsListFilter>) {
            self.items = items
            _selection = selection
        }

        @MainActor @objc func tabChanged(_ tabBar: AdaptiveTabBar) {
            if items.indices.contains(tabBar.selectedIndex) {
                selection = items[tabBar.selectedIndex]
            }
        }
    }
}
