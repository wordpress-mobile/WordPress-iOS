import CoreData
import Foundation
import UIKit
import WordPressCore
import WordPressData
import WordPressKit

enum DashboardSection: Int, CaseIterable, Sendable {
    case migrationSuccess
    case quickActions
    case cards
}

typealias BlogID = Int

enum DashboardItem: Hashable, Sendable {
    case migrationSuccess
    case quickActions(BlogID)
    case cards(DashboardCardModel)
}

typealias DashboardSnapshot = NSDiffableDataSourceSnapshot<DashboardSection, DashboardItem>
typealias DashboardDataSource = UICollectionViewDiffableDataSource<DashboardSection, DashboardItem>

@MainActor
final class BlogDashboardViewModel {
    private weak var viewController: BlogDashboardViewController?

    private let managedObjectContext: NSManagedObjectContext

    private var blog: Blog

    private var error: Error?

    private let wordpressClient: WordPressClient?

    private var currentCards: [DashboardCardModel] = []

    private lazy var draftStatusesToSync: [BasePost.Status] = {
        PostListFilter.draftFilter().statuses
    }()

    private lazy var scheduledStatusesToSync: [BasePost.Status] = {
        PostListFilter.scheduledFilter().statuses
    }()

    private lazy var pageStatusesToSync: [BasePost.Status] = {
        PostListFilter.allNonTrashedFilter().statuses
    }()

    private lazy var service: BlogDashboardService = {
        BlogDashboardService(
            managedObjectContext: managedObjectContext,
            isJetpack: AppConfiguration.isJetpack,
            isDotComAvailable: AccountHelper.isDotcomAvailable(),
            shouldShowJetpackFeatures: JetpackFeaturesRemovalCoordinator.shouldShowJetpackFeatures()
        )
    }()

    private lazy var dataSource: DashboardDataSource? = {
        guard let viewController else {
            return nil
        }

        return DashboardDataSource(collectionView: viewController.collectionView) {
            [unowned self, unowned viewController] collectionView, indexPath, item in

            var cellType: DashboardCollectionViewCell.Type
            var cardType: DashboardCard
            var apiResponse: BlogDashboardRemoteEntity?

            switch item {
            case .quickActions:
                let cellType = DashboardQuickActionsCardCell.self
                let cell =
                    collectionView.dequeueReusableCell(withReuseIdentifier: cellType.defaultReuseID, for: indexPath)
                    as! DashboardQuickActionsCardCell
                cell.configure(viewModel: quickActionsViewModel, viewController: viewController)
                return cell
            case .cards(let cardModel):
                let cellType = cardModel.cardType.cell
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: cellType.defaultReuseID,
                    for: indexPath
                )
                cell.accessibilityIdentifier = "dashboard-card-\(cardModel.cardType.rawValue)"
                if var cellConfigurable = cell as? BlogDashboardCardConfigurable {
                    cellConfigurable.row = indexPath.row
                    cellConfigurable.configure(blog: blog, viewController: viewController, model: cardModel)
                }
                (cell as? DashboardBlazeCardCell)?.configure(blazeViewModel)
                return cell
            case .migrationSuccess:
                let cellType = DashboardMigrationSuccessCell.self
                let cell =
                    collectionView.dequeueReusableCell(withReuseIdentifier: cellType.defaultReuseID, for: indexPath)
                    as? DashboardMigrationSuccessCell
                cell?.configure(with: viewController)
                return cell
            }
        }
    }()

    private var blazeViewModel: DashboardBlazeCardCellViewModel
    private var quickActionsViewModel: DashboardQuickActionsViewModel
    private var personalizationService: BlogDashboardPersonalizationService

    init(
        viewController: BlogDashboardViewController,
        managedObjectContext: NSManagedObjectContext = ContextManager.shared.mainContext,
        blog: Blog
    ) {
        self.viewController = viewController
        self.managedObjectContext = managedObjectContext
        self.blog = blog
        self.personalizationService = BlogDashboardPersonalizationService(siteID: blog.dotComID?.intValue ?? 0)
        self.blazeViewModel = DashboardBlazeCardCellViewModel(blog: blog)
        self.quickActionsViewModel = DashboardQuickActionsViewModel(
            blog: blog,
            personalizationService: personalizationService
        )

        var _error: Error?

        do {
            self.wordpressClient = try WordPressClientFactory.shared.instance(for: .init(blog: self.blog))
        } catch {
            _error = error
            self.wordpressClient = nil
        }

        registerNotifications()

        self.error = _error
    }

    /// Apply the initial configuration when the view loaded
    func viewDidLoad() {
        loadCardsFromCache()
    }

    func viewWillAppear() {
        quickActionsViewModel.viewWillAppear()
    }

    func viewWillDisappear() {
        quickActionsViewModel.viewWillDisappear()
    }

    /// Update to display the selected blog.
    func update(blog: Blog) {
        BlogDashboardAnalytics.shared.reset()
        self.blog = blog
        self.blazeViewModel = DashboardBlazeCardCellViewModel(blog: blog)
        self.personalizationService = BlogDashboardPersonalizationService(siteID: blog.dotComID?.intValue ?? 0)
        self.quickActionsViewModel = DashboardQuickActionsViewModel(
            blog: blog,
            personalizationService: personalizationService
        )
        self.loadCardsFromCache()
        self.loadCards()
    }

    /// Call the API to return cards for the current blog
    func loadCards(completion: (([DashboardCardModel]) -> Void)? = nil) {
        viewController?.showLoading()

        service.fetch(
            blog: blog,
            completion: { [weak self] cards in
                self?.viewController?.stopLoading()
                self?.updateCurrentCards(cards: cards)
                completion?(cards)
            },
            failure: { [weak self] cards in
                self?.viewController?.stopLoading()
                self?.updateCurrentCards(cards: cards)

                completion?(cards)
            }
        )

        blazeViewModel.refresh()
    }

    @objc func loadCardsFromCache() {
        loadCardsFromCacheWithAnimation(animated: false)
    }

    @nonobjc func loadCardsFromCacheWithAnimation(animated: Bool) {
        let cards = service.fetchLocal(blog: blog)
        updateCurrentCards(cards: cards, animated: animated)
    }
}

// MARK: - Private methods

private extension BlogDashboardViewModel {

    func registerNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(showDraftsCardIfNeeded),
            name: .newPostCreated,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(showScheduledCardIfNeeded),
            name: .newPostScheduled,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(loadCardsFromCache),
            name: .blogDashboardPersonalizationSettingsChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(loadCardsFromCache),
            name: .domainsServiceDomainsRefreshed,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(loadCardsFromCache),
            name: ApplicationPasswordRepository.authorizationHeaderBlockedChanged,
            object: nil
        )
    }

    func updateCurrentCards(cards: [DashboardCardModel], animated: Bool = false) {
        currentCards = cards
        syncPosts(for: cards)
        applySnapshot(for: cards, animated: animated)
    }

    func syncPosts(for cards: [DashboardCardModel]) {
        if cards.hasDrafts {
            DashboardPostsSyncManager.shared.syncPosts(blog: blog, postType: .post, statuses: draftStatusesToSync)
        }
        if cards.hasScheduled {
            DashboardPostsSyncManager.shared.syncPosts(blog: blog, postType: .post, statuses: scheduledStatusesToSync)
        }
        if cards.hasPages {
            DashboardPostsSyncManager.shared.syncPosts(blog: blog, postType: .page, statuses: pageStatusesToSync)
        }
    }

    func applySnapshot(for cards: [DashboardCardModel], animated: Bool = false) {
        let snapshot = createSnapshot(from: cards)
        dataSource?
            .apply(snapshot, animatingDifferences: animated) { [weak viewController] in
                // Self-sizing cells (e.g. the quick actions card) can have their cached measured
                // height reset by this update even when their own content didn't change, since any
                // snapshot change forces the compositional layout to recompute. Invalidating here
                // ensures they always get re-measured after any dashboard content change.
                viewController?.collectionView.collectionViewLayout.invalidateLayout()
            }
    }

    func createSnapshot(from cards: [DashboardCardModel]) -> DashboardSnapshot {
        // In an expanded split view the site menu is shown next to the dashboard.
        // Everywhere else these quick actions are the only way to reach it.
        let isShowingQuickActions = viewController?.splitViewController?.isCollapsed ?? true

        let items = cards.map { DashboardItem.cards($0) }
        let dotComID = blog.dotComID?.intValue ?? 0
        var snapshot = DashboardSnapshot()
        if MigrationSuccessCardView.shouldShowMigrationSuccessCard, isShowingQuickActions {
            snapshot.appendSections([.migrationSuccess])
            snapshot.appendItems([.migrationSuccess], toSection: .migrationSuccess)
        }
        if isShowingQuickActions {
            snapshot.appendSections([.quickActions])
            snapshot.appendItems([.quickActions(dotComID)], toSection: .quickActions)
        }
        snapshot.appendSections([.cards])
        snapshot.appendItems(items, toSection: .cards)
        return snapshot
    }

    // In case a draft is saved and the drafts card
    // is not appearing, we show it.
    @objc func showDraftsCardIfNeeded() {
        if !currentCards.contains(where: { $0.cardType == .draftPosts }) {
            loadCardsFromCache()
        }
    }

    // In case a post is scheduled and the scheduled card
    // is not appearing, we show it.
    @objc func showScheduledCardIfNeeded() {
        if !currentCards.contains(where: { $0.cardType == .scheduledPosts }) {
            loadCardsFromCache()
        }
    }
}

// MARK: - Ghost/Skeleton cards and failures

private extension Collection where Element == DashboardCardModel {
    var hasDrafts: Bool {
        contains(where: { $0.cardType == .draftPosts })
    }

    var hasScheduled: Bool {
        contains(where: { $0.cardType == .scheduledPosts })
    }

    var hasPages: Bool {
        contains(where: { $0.cardType == .pages })
    }
}
