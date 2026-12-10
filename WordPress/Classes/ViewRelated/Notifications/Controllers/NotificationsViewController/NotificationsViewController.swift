import Foundation
import Combine
import CoreData
import WordPressComments
import WordPressData
import WordPressShared
import FormattableContentKit
import Gridicons
import UIKit
import WordPressUI
import SwiftUI

/// The purpose of this class is to render the collection of Notifications, associated to the main
/// WordPress.com account.
///
/// Plus, we provide a simple mechanism to render the details for a specific Notification,
/// given its remote identifier.
///
class NotificationsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    typealias TableViewCell = NotificationTableViewCell
    private typealias CommentDestination = CommentNotificationRouting.Destination<Blog>

    // MARK: - Properties

    /// Table View
    ///
    @IBOutlet weak var tableView: UITableView!
    /// TableHeader
    ///
    @IBOutlet var tableHeaderView: UIView!

    /// Filtering Tab Bar
    ///
    @IBOutlet weak var filterTabBar: FilterTabBar!

    /// Jetpack Banner View
    /// Only visible in WordPress
    ///
    @IBOutlet weak var jetpackBannerView: JetpackBannerView!

    /// Inline Prompt Header View
    ///
    @IBOutlet var inlinePromptView: AppFeedbackPromptView!

    /// TableView Handler: Our commander in chief!
    ///
    fileprivate var tableViewHandler: WPTableViewHandler?

    /// NoResults View
    ///
    private let noResultsViewController = UIHostingController<AnyView>(rootView: AnyView(EmptyView()))

    /// All of the data will be fetched during the FetchedResultsController init. Prevent overfetching
    ///
    fileprivate var lastReloadDate = Date()

    /// Indicates whether the view is required to reload results on viewWillAppear, or not
    ///
    var needsReloadResults = false

    /// Cached values used for returning the estimated row heights of autosizing cells.
    ///
    fileprivate let estimatedRowHeightsCache = NSCache<AnyObject, AnyObject>()

    /// Notifications that must be deleted display an "Undo" button, which simply cancels the deletion task.
    ///
    fileprivate var notificationDeletionRequests: [NSManagedObjectID: NotificationDeletionRequest] = [:]

    /// Notifications being deleted are proactively filtered from the list.
    ///
    fileprivate var notificationIdsBeingDeleted = Set<NSManagedObjectID>()

    /// Notifications that were unread when the list was loaded.
    ///
    fileprivate var unreadNotificationIds = Set<NSManagedObjectID>()

    /// Used to store (and restore) the currently selected filter segment.
    ///
    fileprivate var restorableSelectedSegmentIndex: Int = 0

    /// Used to keep track of the currently selected notification,
    /// to restore it between table view reloads and state restoration.
    ///
    fileprivate var selectedNotification: WordPressData.Notification? = nil

    /// JetpackLoginVC being presented.
    ///
    internal var jetpackLoginViewController: ConnectJetpackViewController? = nil

    /// Timestamp of the most recent note before updates
    /// Used to count notifications to show the second notifications prompt
    ///
    private var timestampBeforeUpdatesForSecondAlert: String?

    private var shouldCancelNextUpdateAnimation = false

    private var commentContexts = NotificationCommentContexts()
    private var readerNotificationToRefresh: String?
    private let commentDetails = NSMapTable<UIViewController, NotificationPagingButtons.Model>.weakToStrongObjects()

    private lazy var notificationCommentDetailCoordinator: NotificationCommentDetailCoordinator = {
        NotificationCommentDetailCoordinator(notificationsNavigationDataSource: self)
    }()

    /// Activity Indicator to be shown when refreshing a Jetpack site status.
    ///
    let activityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        return indicator
    }()

    /// Used by JPScrollViewDelegate to send scroll position
    internal let scrollViewTranslationPublisher = PassthroughSubject<Bool, Never>()

    lazy var viewModel: NotificationsViewModel = {
        NotificationsViewModel()
    }()

    var isSidebarModeEnabled = false
    var isReaderAppModeEnabled = false

    /// The account whose notifications the list shows. Passed with every
    /// activity-service callback so it can reject a list that has not rebound
    /// after an account change.
    private var boundAccountUUID: String?

    var activityService = NotificationActivityService.shared

    /// Set by the code that creates the list, before its view loads.
    var scope: NotificationsListScope = .all

    /// Decides whether the push notification permission primers may appear.
    var notificationMigrationService: any JetpackNotificationMigrationServiceProtocol =
        JetpackNotificationMigrationService.shared

    private var isNavigationItemsConfigured = false

    /// Whether the list is the supplementary column of an expanded split view, so it owns
    /// the detail column next to it and keeps a notification selected and displayed there.
    ///
    /// This is deliberately structural rather than based on the size class or device: the
    /// split view's columns are horizontally compact even when it's expanded, and the
    /// instance in the compact layout's tab bar becomes regular when the split view expands
    /// (as does a large iPhone in landscape) without having a detail column of its own.
    private var isShowingAlongsideDetailColumn: Bool {
        guard let splitViewController, !splitViewController.isCollapsed else {
            return false
        }
        return splitViewController.viewController(for: .supplementary) === navigationController
    }

    // MARK: - View Lifecycle

    /// Creates the list shown by the app's navigation: the tab bar, the iPad sidebar, the popover,
    /// and the Reader bell.
    @objc static func makeForAppNavigation() -> NotificationsViewController {
        let notificationsVC = Notifications.instantiateInitialViewController()
        notificationsVC.scope = .forAppNavigation()
        return notificationsVC
    }

    static func showInPopover(
        from presentingVC: UIViewController,
        sourceItem: UIPopoverPresentationControllerSourceItem
    ) {
        let notificationsVC = makeForAppNavigation()
        notificationsVC.isSidebarModeEnabled = true

        let navigationVC = UINavigationController(rootViewController: notificationsVC)
        navigationVC.modalPresentationStyle = .popover
        navigationVC.preferredContentSize = CGSize(width: 375, height: 800)
        navigationVC.popoverPresentationController?.sourceItem = sourceItem
        navigationVC.popoverPresentationController?.permittedArrowDirections = [.up]
        presentingVC.present(navigationVC, animated: true)
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)

        startListeningToAccountNotifications()
        startListeningToTimeChangeNotifications()
        bindToCurrentAccount()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupNavigationBar()
        setupTableHandler()
        setupTableView()
        setupTableFooterView()
        setupRefreshControl()
        setupFilterBar()

        tableView.tableHeaderView = tableHeaderView
        setupConstraints()
        configureJetpackBanner()

        reloadTableViewPreservingSelection()
        startListeningToCommentDeletedNotifications()

        // Resizing can add or remove the detail column next to the list, which changes
        // whether a row stays selected. `viewWillAppear` covers the list returning to the
        // screen; this covers it staying on screen while the layout changes around it.
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (self: Self, _) in
            self.tableView.reloadData()
            self.updateCommentPagingButtons()

            if !self.isShowingAlongsideDetailColumn {
                self.tableView.deselectSelectedRowWithAnimation(true)
            } else if let selectedNotification = self.selectedNotification {
                self.selectRow(for: selectedNotification, animated: true, scrollPosition: .middle)
            } else {
                self.selectFirstNotificationIfAppropriate()
            }

            DispatchQueue.main.async {
                self.showNoResultsViewIfNeeded()
            }
        }

        // The filter header resizes with the text size.
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.tableView.tableHeaderView = self.tableHeaderView
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        JetpackFeaturesRemovalCoordinator.presentOverlayIfNeeded(in: self, source: .notifications)

        syncNotificationsWithModeratedComments()
        setupInlinePrompt()

        // Manually deselect the selected row.
        if !isShowingAlongsideDetailColumn {
            // This is required due to a bug in iOS7 / iOS8
            tableView.deselectSelectedRowWithAnimation(true)

            selectedNotification = nil
        }

        // While we're onscreen, please, update rows with animations
        tableViewHandler?.updateRowAnimation = .fade

        // Tracking. The notifications list spans all sites, so there is no site truly
        // scoped to this event. Attach the currently visible site when there is one so
        // the event can carry a blog_id; when no site is on screen, track it without one.
        WPAppAnalytics.track(.openedNotificationsList, blog: RootViewCoordinator.sharedPresenter.currentlyVisibleBlog())

        // Notifications
        startListeningToNotifications()
        notificationsBecameVisible()

        // Refresh the UI
        reloadResultsControllerIfNeeded()

        if isShowingAlongsideDetailColumn {
            reloadTableViewPreservingSelection()
        }

        if shouldDisplayJetpackPrompt {
            promptForJetpackCredentials()
        } else {
            jetpackLoginViewController?.remove()
        }

        showNoResultsViewIfNeeded()
        selectFirstNotificationIfAppropriate()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        defer {
            if FeatureFlag.whatsNew.enabled {
                RootViewCoordinator.shared.presentWhatIsNew(on: self)
            }
        }

        if !isShowingAlongsideDetailColumn {
            refreshReaderNotificationIfNeeded()
        }
        syncNewNotifications()
        markSelectedNotificationAsRead()

        // The searchable "Notifications" activity opens the account-level list, which a
        // Reader notifications list is not.
        if scope == .all {
            registerUserActivity()
        }

        markWelcomeNotificationAsSeenIfNeeded()

        if userDefaults.notificationsTabAccessCount < Constants.inlineTabAccessCount {
            userDefaults.notificationsTabAccessCount += 1
        }

        showNotificationPrimersIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopListeningToNotifications()
        activityService.notificationsResignedVisible(self)

        dismissNoNetworkAlert()

        // If we're not onscreen, don't use row animations. Otherwise the fade animation might get animated incrementally
        tableViewHandler?.updateRowAnimation = .none
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        tableView.layoutHeaderView()
    }

    // MARK: - UITableViewDataSource Methods

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        tableViewHandler?.tableView(tableView, numberOfRowsInSection: section) ?? 0
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        tableViewHandler?.numberOfSections(in: tableView) ?? 0
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: TableViewCell.reuseIdentifier) as? TableViewCell,
            let note = tableViewHandler?.resultsController?.managedObject(atUnsafe: indexPath)
                as? WordPressData.Notification
        else {
            return UITableViewCell()
        }
        cell.selectionStyle = isShowingAlongsideDetailColumn ? .default : .none
        cell.accessibilityHint = Self.accessibilityHint(for: note)
        if let deletionRequest = notificationDeletionRequests[note.objectID] {
            cell.configure(with: note, deletionRequest: deletionRequest, parent: self) { [weak self] in
                self?.cancelDeletionRequestForNoteWithID(note.objectID)
            }
        } else {
            cell.configure(with: viewModel, notification: note, parent: self)
        }
        cell.backgroundColor = .systemBackground
        return cell
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        true
    }

    func tableView(
        _ tableView: UITableView,
        editingStyleForRowAt indexPath: IndexPath
    ) -> UITableViewCell.EditingStyle {
        .none
    }

    // MARK: - UITableViewDelegate Methods

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let sectionInfo = tableViewHandler?.resultsController?.sections?[section],
            let view = tableView.dequeueReusableHeaderFooterView(
                withIdentifier: NotificationsTableHeaderView.reuseIdentifier
            ) as? NotificationsTableHeaderView
        else {
            return nil
        }
        view.text = Notification.descriptionForSectionIdentifier(sectionInfo.name)
        return view
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        // Make sure no SectionFooter is rendered
        CGFloat.leastNormalMagnitude
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        // Make sure no SectionFooter is rendered
        nil
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        estimatedRowHeightsCache.setObject(cell.frame.height as AnyObject, forKey: indexPath as AnyObject)
    }

    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        if let height = estimatedRowHeightsCache.object(forKey: indexPath as AnyObject) as? CGFloat {
            return height
        }
        return Settings.estimatedRowHeight
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        // Failsafe: Make sure that the Notification (still) exists
        guard
            let note = tableViewHandler?.resultsController?.managedObject(atUnsafe: indexPath)
                as? WordPressData.Notification
        else {
            tableView.deselectSelectedRowWithAnimation(true)
            return
        }

        // Push the Details: Unless the note has a pending deletion!
        guard deletionRequestForNoteWithID(note.objectID) == nil else {
            return
        }

        showDetails(for: note)

        if !note.read {
            AppRatingUtility.shared.incrementSignificantEvent()
        }

        if isShowingAlongsideDetailColumn {
            syncNotificationsWithModeratedComments()
        }
    }

    func tableView(
        _ tableView: UITableView,
        leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        // skip when the notification is marked for deletion.
        guard
            let note = tableViewHandler?.resultsController?.managedObject(atUnsafe: indexPath)
                as? WordPressData.Notification,
            deletionRequestForNoteWithID(note.objectID) == nil
        else {
            return nil
        }

        let isRead = note.read

        let title =
            isRead
            ? NSLocalizedString("Mark Unread", comment: "Marks a notification as unread")
            : NSLocalizedString("Mark Read", comment: "Marks a notification as unread")

        let action = UIContextualAction(
            style: .normal,
            title: title,
            handler: { _, _, completionHandler in
                if isRead {
                    WPAnalytics.track(.notificationMarkAsUnreadTapped)
                    self.markAsUnread(note: note)
                } else {
                    WPAnalytics.track(.notificationMarkAsReadTapped)
                    self.markAsRead(note: note)
                }
                completionHandler(true)
            }
        )
        action.backgroundColor = UIAppColor.neutral(.shade50)

        return UISwipeActionsConfiguration(actions: [action])
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        // skip when the notification is marked for deletion.
        guard
            let note = tableViewHandler?.resultsController?.managedObject(atUnsafe: indexPath)
                as? WordPressData.Notification,
            let block: FormattableCommentContent = note.contentGroup(ofKind: .comment)?.blockOfKind(.comment),
            deletionRequestForNoteWithID(note.objectID) == nil
        else {
            return nil
        }

        // Approve comment
        guard let approveEnabled = block.action(id: ApproveCommentAction.actionIdentifier())?.enabled,
            approveEnabled == true,
            let approveAction = block.action(id: ApproveCommentAction.actionIdentifier()),
            let actionTitle = approveAction.command?.actionTitle
        else {
            return nil
        }

        let action = UIContextualAction(
            style: .normal,
            title: actionTitle,
            handler: { _, _, completionHandler in
                WPAppAnalytics.track(
                    approveAction.on ? .notificationsCommentUnapproved : .notificationsCommentApproved,
                    properties: [Stats.sourceKey: Stats.sourceValue],
                    blogID: block.metaSiteID
                )

                let actionContext = ActionContext(block: block)
                approveAction.execute(context: actionContext)
                completionHandler(true)
            }
        )
        action.backgroundColor = approveAction.command?.actionColor

        let configuration = UISwipeActionsConfiguration(actions: [action])
        configuration.performsFirstActionWithFullSwipe = false
        return configuration
    }

    fileprivate func configureDetailsViewController(
        _ detailsViewController: NotificationDetailsViewController,
        withNote note: WordPressData.Notification
    ) {
        detailsViewController.navigationItem.largeTitleDisplayMode = .never
        detailsViewController.hidesBottomBarWhenPushed = true
        detailsViewController.dataSource = self
        detailsViewController.notificationCommentDetailCoordinator = notificationCommentDetailCoordinator
        detailsViewController.openPagedComment = { [weak self] note in
            self?.showDetails(for: note, paging: true)
        }
        detailsViewController.note = note
        detailsViewController.onDeletionRequestCallback = { [weak self] request in
            guard let self else { return }

            self.showUndeleteForNoteWithID(note.objectID, request: request)
        }
        detailsViewController.onSelectedNoteChange = { [weak self] note in
            guard let self else { return }

            self.selectRow(for: note)
        }
    }
}

// MARK: - User Interface Initialization
//
private extension NotificationsViewController {

    func setupNavigationBar() {
        if !isReaderAppModeEnabled {
            // Only the list's own item: the Reader bell pushes the list onto Reader's stack,
            // and turning off the bar's large titles would remove them from Reader's screens too.
            navigationItem.largeTitleDisplayMode = .never
        }
        navigationItem.title = NSLocalizedString("Notifications", comment: "Notifications View Controller title")
    }

    func updateNavigationItems() {
        guard !isNavigationItemsConfigured else { return }
        isNavigationItemsConfigured = true

        let moreMenuItems = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else {
                completion([])
                return
            }
            WPAnalytics.track(.notificationMenuTapped)
            completion(self.makeMoreMenuElements())
        }
        navigationItem.rightBarButtonItem = {
            let menu = UIMenu(children: [moreMenuItems])
            let button = UIBarButtonItem(
                image: UIImage(systemName: "ellipsis"),
                menu: menu
            )
            button.accessibilityLabel = Strings.NavigationBar.menuButtonAccessibilityLabel
            return button
        }()
    }
}

extension NotificationsViewController {
    func makeMoreMenuElements() -> [UIAction] {
        // Mark All As Read
        let markAllAsRead: UIAction? = { () -> UIAction? in
            guard let notes = tableViewHandler?.resultsController?.fetchedObjects as? [WordPressData.Notification]
            else {
                return nil
            }
            let isEnabled = notes.contains { !$0.read }
            let attributes = isEnabled ? UIAction.Attributes(rawValue: 0) : .disabled
            return UIAction(
                title: Strings.NavigationBar.markAllAsReadActionTitle,
                image: UIImage(systemName: "checkmark.circle"),
                attributes: attributes
            ) { [weak self] _ in
                self?.showMarkAllAsReadConfirmation()
            }
        }()

        // Notifications Settings
        let settings: UIAction? = { () -> UIAction? in
            guard shouldDisplaySettingsButton, scope == .all else {
                return nil
            }
            return UIAction(
                title: Strings.NavigationBar.notificationSettingsActionTitle,
                image: UIImage(systemName: "gearshape")
            ) { [weak self] _ in
                self?.showNotificationSettings()
            }
        }()

        // Return
        return [markAllAsRead, settings].compactMap { $0 }
    }
}

private extension NotificationsViewController {
    @objc func closeNotificationSettings() {
        dismiss(animated: true, completion: nil)
    }

    func setupConstraints() {
        // Inline prompt is initially hidden!
        inlinePromptView.translatesAutoresizingMaskIntoConstraints = false
        filterTabBar.tabBarHeightConstraintPriority = 999

        let leading = tableHeaderView.safeAreaLayoutGuide.leadingAnchor.constraint(
            equalTo: tableView.safeAreaLayoutGuide.leadingAnchor
        )
        let trailing = tableHeaderView.safeAreaLayoutGuide.trailingAnchor.constraint(
            equalTo: tableView.safeAreaLayoutGuide.trailingAnchor
        )

        leading.priority = UILayoutPriority(999)
        trailing.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            tableHeaderView.topAnchor.constraint(equalTo: tableView.topAnchor),
            leading,
            trailing
        ])
    }

    func setupTableView() {
        // Register the cells
        tableView.register(
            NotificationsTableHeaderView.self,
            forHeaderFooterViewReuseIdentifier: NotificationsTableHeaderView.reuseIdentifier
        )
        tableView.register(TableViewCell.self, forCellReuseIdentifier: TableViewCell.reuseIdentifier)

        // UITableView
        tableView.accessibilityIdentifier = "notifications-table"
        tableView.cellLayoutMarginsFollowReadableWidth = false
        tableView.estimatedSectionHeaderHeight = UITableView.automaticDimension
        tableView.backgroundColor = .systemBackground
        tableView.separatorStyle = .none
        view.backgroundColor = .systemBackground
        WPStyleGuide.configureAutomaticHeightRows(for: tableView)
    }

    func setupTableFooterView() {
        //  Fix: Hide the cellSeparators, when the table is empty
        tableView.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: self.tableView.frame.size.width, height: 1))
    }

    func setupTableHandler() {
        let handler = WPTableViewHandler(tableView: tableView)
        handler.delegate = self
        tableViewHandler = handler
    }

    func setupInlinePrompt() {
        precondition(inlinePromptView != nil)

        inlinePromptView.alpha = 0

        inlinePromptView.isHidden = true
    }

    func setupRefreshControl() {
        let control = UIRefreshControl()
        control.addTarget(self, action: #selector(refresh), for: .valueChanged)
        tableView.refreshControl = control
    }

    func setupFilterBar() {
        WPStyleGuide.configureFilterTabBar(filterTabBar)
        filterTabBar.superview?.backgroundColor = .systemBackground
        filterTabBar.backgroundColor = .systemBackground

        filterTabBar.items = filters
        filterTabBar.addTarget(self, action: #selector(selectedFilterDidChange(_:)), for: .valueChanged)
    }
}

// MARK: - Jetpack banner UI Initialization
//
extension NotificationsViewController {

    /// Called on view load to determine whether the Jetpack banner should be shown on the view
    /// Also called in the completion block of the JetpackLoginViewController to show the banner once the user connects to a .com account
    func configureJetpackBanner() {
        guard JetpackBrandingVisibility.all.enabled else {
            return
        }
        let textProvider = JetpackBrandingTextProvider()
        jetpackBannerView.configure(title: textProvider.brandingText()) { [unowned self] in
            JetpackBrandingCoordinator.presentOverlay(from: self)
            JetpackBrandingAnalyticsHelper.trackJetpackPoweredBannerTapped(screen: .notifications)
        }
        jetpackBannerView.isHidden = false
        addTranslationObserver(jetpackBannerView)
    }
}

// MARK: - Notifications
//
private extension NotificationsViewController {
    func startListeningToNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(dynamicTypeDidChange),
            name: UIContentSizeCategory.didChangeNotification,
            object: nil
        )
        // Observe the context, not the table's results controller: that sees only
        // notes matching the selected filter, and the single-note sync posts no
        // update notification.
        nc.addObserver(
            self,
            selector: #selector(managedObjectContextObjectsDidChange),
            name: .NSManagedObjectContextObjectsDidChange,
            object: mainContext
        )
    }

    func startListeningToAccountNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(defaultAccountDidChange),
            name: .wpAccountDefaultWordPressComAccountChanged,
            object: nil
        )
    }

    func startListeningToTimeChangeNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(significantTimeChange),
            name: UIApplication.significantTimeChangeNotification,
            object: nil
        )
    }

    func startListeningToCommentDeletedNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(removeDeletedNotification),
            name: .NotificationCommentDeletedNotification,
            object: nil
        )
    }

    func stopListeningToNotifications() {
        let nc = NotificationCenter.default
        nc.removeObserver(
            self,
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        nc.removeObserver(
            self,
            name: .NSManagedObjectContextObjectsDidChange,
            object: mainContext
        )
    }

    @objc func managedObjectContextObjectsDidChange(_ note: Foundation.Notification) {
        let keys = [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSRefreshedObjectsKey]
        let changesNotifications = keys.contains { key in
            (note.userInfo?[key] as? Set<NSManagedObject>)?.contains { $0 is WordPressData.Notification } ?? false
        }
        if changesNotifications {
            notificationsListDidUpdate()
        }
    }

    @objc func applicationDidBecomeActive(_ note: Foundation.Notification) {
        // Let's reset the badge, whenever the app comes back to FG, and this view was upfront!
        guard isViewLoaded == true && view.window != nil else {
            return
        }

        notificationsBecameVisible()
        reloadResultsControllerIfNeeded()
    }

    @objc func defaultAccountDidChange(_ note: Foundation.Notification) {
        // The account-scoped bell state and icon clear are owned by
        // NotificationActivityService, which observes the same notification. It
        // keeps a visible list's visibility, so rebinding here is enough for the
        // new account's content to be marked seen, whichever observer runs first.
        readerNotificationToRefresh = nil
        commentDetails.removeAllObjects()
        commentContexts = NotificationCommentContexts()
        resetNotifications()
        bindToCurrentAccount()
        guard isViewLoaded == true && view.window != nil else {
            needsReloadResults = true
            return
        }
        reloadResultsController()
        syncNewNotifications()
    }

    @objc func significantTimeChange(_ note: Foundation.Notification) {
        needsReloadResults = true
        if UIApplication.shared.applicationState == .active
            && isViewLoaded == true
            && view.window != nil
        {
            reloadResultsControllerIfNeeded()
        }
    }

    @objc func dynamicTypeDidChange() {
        tableViewHandler?.resultsController?.fetchedObjects?
            .forEach {
                ($0 as? WordPressData.Notification)?.resetCachedAttributes()
            }
    }
}

// MARK: - Public Methods
//
extension NotificationsViewController {
    /// Pushes the Details for a given notificationID, immediately, if the notification is already available.
    /// Otherwise, will attempt to Sync the Notification. If this cannot be achieved before the timeout defined
    /// by `Syncing.pushMaxWait` kicks in, we'll just do nothing (in order not to disrupt the UX!).
    ///
    /// - Parameter notificationID: The ID of the Notification that should be rendered onscreen.
    ///
    @objc
    func showDetailsForNotificationWithID(_ noteId: String) {
        if let note = loadNotification(with: noteId) {
            showDetails(for: note)
            return
        }

        syncNotification(with: noteId, timeout: Syncing.pushMaxWait) { [weak self] note in
            guard let self else { return }

            self.showDetails(for: note)
        }
    }

    /// Pushes the details for a given Notification Instance.
    ///
    private func showDetails(for note: WordPressData.Notification, paging: Bool = false) {
        Loggers.app.info("Pushing Notification Details for: [\(note.notificationId)]")

        // Before trying to show the details of a notification, we need to make sure the view is loaded.
        //
        // Ref: https://github.com/wordpress-mobile/WordPress-iOS/issues/12669#issuecomment-561579415
        // Ref: https://sentry.io/organizations/a8c/issues/1329631657/
        //
        loadViewIfNeeded()
        let destination = commentContexts.destination(for: note, in: mainContext)
        guard destination != .none else { return }
        if case .detail = destination {
            navigationItem.backButtonDisplayMode = .minimal
        } else {
            navigationItem.backButtonDisplayMode = .default
        }
        refreshReaderNotificationIfNeeded()

        // The `selectedNotification` property will be set to `note` later in the `selectRow` functioin call. The reason
        // we duplicate the assignment here (explicityly before the `markAsRead` function call) is to workaround a crash
        // caused by recursive `NSManagedObjectContext.save` calls.
        //
        // Here is the recursive call chain:
        // markAsRead(note) -> NSManagedObjectContext.save -> NSFetchedResultControllerDelegate.controllerDidChangeContent
        // -> tableViewDidChangeContent -> markAsRead(selectedNotification) -> NSManagedObjectContext.save
        //
        // If the two Notication instances passed to the two `markAsRead` function calls are the same object, the last `save`
        // call won't happen because `selectedNotification.read` is already true and `markAsRead(selectedNotification)` does nothing.
        //
        // Considering the `selectedNotification` will be set to `note` later, it should be safe to duplicate that assignment
        // here, just for the sake of breaking the recursive calls.
        //
        // The ideal solution would be not updating and saving `Notification.read` property in the main context.
        // Use `CoreDataStack.performAndSave` to do it in a background context instead. However, based on the comments on
        // `markAsRead` function call below, it appears we intentionally save the main context to maintain some undocumented
        // but apperently important "side effects". We may need more careful testing around moving the saving operation from
        // the main context to a background context.
        //
        // See also https://github.com/wordpress-mobile/WordPress-iOS/issues/20850
        selectedNotification = note

        /// Note: markAsRead should be the *first* thing we do. This triggers a context save, and may have many side effects that
        /// could affect the OP's that go below!!!.
        ///
        /// YES figuring that out took me +90 minutes of debugger time!!!
        ///
        markAsRead(note: note)
        trackWillPushDetails(for: note)

        if !paging {
            ensureNotificationsListIsOnscreen()
            ensureNoteIsNotBeingFiltered(note)
        }
        selectRow(for: note, animated: false, scrollPosition: .top)

        // Display Details
        //
        if !paging, let postID = note.metaPostID,
            let siteID = note.metaSiteID,
            note.kind == .matcher || note.kind == .newPost
        {

            if isSidebarModeEnabled && splitViewController == nil {
                presentingViewController?.dismiss(animated: true)
                RootViewCoordinator.sharedPresenter.showReader(
                    path: .post(postID: postID.intValue, siteID: siteID.intValue)
                )
            } else {
                let readerViewController = ReaderDetailViewController.controllerWithPostID(postID, siteID: siteID)
                readerViewController.navigationItem.largeTitleDisplayMode = .never
                readerViewController.hidesBottomBarWhenPushed = true
                readerViewController.coordinator?.notificationID = note.notificationId
                displayViewController(readerViewController)
            }
            return
        }

        presentDetails(for: note, destination: destination, paging: paging)
    }

    private func presentDetails(
        for note: WordPressData.Notification,
        destination: CommentDestination,
        paging: Bool
    ) {
        // This dispatch avoids a bug that was occurring occasionally where navigation (nav bar and tab bar)
        // would be missing entirely when launching the app from the background and presenting a notification.
        // The issue seems tied to performing a `pop` in `prepareToShowDetails` and presenting
        // the new detail view controller at the same time. More info: https://github.com/wordpress-mobile/WordPress-iOS/issues/6976
        //
        // Plus: Avoid pushing multiple DetailsViewController's, upon quick & repeated touch events.

        view.isUserInteractionEnabled = false

        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.view.isUserInteractionEnabled = true
            guard !note.isDeleted else { return }
            guard let controller = makeNotificationDetail(for: note, destination: destination) else { return }
            if paging, !isShowingAlongsideDetailColumn, let navigationController,
                navigationController.topViewController !== self
            {
                let previous = navigationController.viewControllers.dropLast()
                navigationController.setViewControllers(Array(previous) + [controller], animated: false)
            } else {
                displayViewController(controller)
            }
        }
    }

    private func makeNotificationDetail(
        for note: WordPressData.Notification,
        destination: CommentDestination
    ) -> UIViewController? {
        let controller: UIViewController?
        switch destination {
        case .legacy:
            return getNotificationCommentDetailViewController(for: note)
        case .unchanged:
            return getNotificationDetailsViewController(for: note)
        case .detail(let blog, let commentID):
            let id = note.notificationId
            let accountID = boundAccountUUID
            let viewOnWeb: (@MainActor () -> Void)? = note.resourceURL.map { url in
                { CommentsRouting.openWebView(url) }
            }
            controller = makePagedCommentDetail(for: note) { buttons in
                commentContexts.makeViewController(
                    for: blog,
                    commentID: commentID,
                    onChange: { [weak self] change in
                        guard let self, boundAccountUUID == accountID else { return }
                        commentDidChange(change, notificationID: id)
                    },
                    onLikeChanged: { [weak self] in
                        guard let self, boundAccountUUID == accountID else { return }
                        refreshCommentNotification(id)
                    },
                    viewOnWeb: viewOnWeb,
                    hostBarContent: buttons.map { AnyView($0) }
                )
            }
        case .reader(let siteID, let postID, let commentID):
            controller = try? DefaultContentCoordinator(controller: self, context: mainContext)
                .makeCommentsViewController(
                    postID: NSNumber(value: postID),
                    siteID: NSNumber(value: siteID),
                    commentID: NSNumber(value: commentID),
                    source: .commentNotification,
                    notificationURL: note.resourceURL
                )
            readerNotificationToRefresh = note.notificationId
        case .web(let url):
            controller = WebViewControllerFactory.controllerAuthenticatedWithDefaultAccount(
                url: url,
                source: "notifications"
            )
        case .none:
            return nil
        }
        controller?.navigationItem.largeTitleDisplayMode = .never
        controller?.navigationItem.backButtonDisplayMode = .minimal
        controller?.hidesBottomBarWhenPushed = true
        return controller
    }

    func makePagedCommentDetail(
        for note: WordPressData.Notification,
        makeController: (NotificationPagingButtons?) -> UIViewController?
    ) -> UIViewController? {
        let model = NotificationPagingButtons.Model(notificationID: note.notificationId)
        updateCommentPagingButtons(model)
        let buttons =
            model.isVisible
            ? NotificationPagingButtons(
                model: model,
                previous: { [weak self] in
                    guard let self else { return }
                    page(to: notification(preceding: note), tracking: .notificationsPreviousTapped)
                },
                next: { [weak self] in
                    guard let self else { return }
                    page(to: notification(succeeding: note), tracking: .notificationsNextTapped)
                }
            ) : nil
        guard let controller = makeController(buttons) else { return nil }
        commentDetails.setObject(model, forKey: controller)
        return controller
    }

    private func page(to note: WordPressData.Notification?, tracking event: WPAnalyticsEvent) {
        guard let note else { return }
        WPAnalytics.track(event)
        showDetails(for: note, paging: true)
    }

    private func updateCommentPagingButtons() {
        for case let controller as UIViewController in commentDetails.keyEnumerator() {
            if let model = commentDetails.object(forKey: controller) {
                updateCommentPagingButtons(model)
            }
        }
    }

    private func updateCommentPagingButtons(_ model: NotificationPagingButtons.Model) {
        model.isVisible = splitViewController?.isCollapsed ?? true
        guard model.isVisible else { return }
        let note = loadNotification(with: model.notificationID)
        model.hasPrevious = note.flatMap { notification(preceding: $0) } != nil
        model.hasNext = note.flatMap { notification(succeeding: $0) } != nil
    }

    private func refreshReaderNotificationIfNeeded() {
        guard let id = readerNotificationToRefresh else { return }
        readerNotificationToRefresh = nil
        refreshCommentNotification(id)
    }

    private func refreshCommentNotification(
        _ id: String,
        completion: ((NotificationSyncMediator) -> Void)? = nil
    ) {
        guard let mediator = NotificationSyncMediator() else { return }
        mediator.invalidateCacheForNotification(id) {
            mediator.syncNote(with: id) { _, _ in completion?(mediator) }
        }
    }

    func commentDidChange(_ change: CommentDetailChange, notificationID id: String) {
        guard change == .deleted else {
            refreshCommentNotification(id)
            return
        }
        let note = loadNotification(with: id)
        let objectID = note?.objectID
        if let objectID {
            notificationIdsBeingDeleted.insert(objectID)
        }
        if isShowingAlongsideDetailColumn {
            if let note, selectedNotification == note {
                selectNextAvailableNotification(ignoring: [note])
                if selectedNotification == nil {
                    splitViewController?.setViewController(UINavigationController(), for: .secondary)
                }
            }
        } else if let navigationController {
            let stack = navigationController.viewControllers
            let remaining = stack.filter { commentDetails.object(forKey: $0)?.notificationID != id }
            if remaining.count < stack.count {
                navigationController.setViewControllers(remaining, animated: remaining.last !== stack.last)
            }
        }
        if objectID != nil {
            reloadResultsController()
        }
        refreshCommentNotification(id) { [weak self] mediator in
            mediator.deleteNote(noteID: id) {
                if let objectID { self?.notificationIdsBeingDeleted.remove(objectID) }
            }
        }
    }

    private func getNotificationCommentDetailViewController(
        for note: WordPressData.Notification
    ) -> NotificationCommentDetailViewController? {
        guard
            let commentDetailViewController = self.notificationCommentDetailCoordinator.createViewController(with: note)
        else {
            Loggers.app.error("Notifications: failed creating Comment Detail view.")
            return nil
        }

        self.notificationCommentDetailCoordinator.onSelectedNoteChange = { [weak self] note in
            self?.selectRow(for: note)
        }
        commentDetailViewController.navigationItem.largeTitleDisplayMode = .never
        commentDetailViewController.hidesBottomBarWhenPushed = true
        return commentDetailViewController
    }

    private func getNotificationDetailsViewController(
        for note: WordPressData.Notification
    ) -> NotificationDetailsViewController? {
        let viewControllerID = NotificationDetailsViewController.classNameWithoutNamespaces()
        let detailsViewController = storyboard?.instantiateViewController(withIdentifier: viewControllerID)
        guard let detailsViewController = detailsViewController as? NotificationDetailsViewController else {
            return nil
        }
        configureDetailsViewController(detailsViewController, withNote: note)
        return detailsViewController
    }

    private func displayViewController(_ controller: UIViewController) {
        if isShowingAlongsideDetailColumn, let splitViewController {
            splitViewController.setViewController(controller, for: .secondary)
        } else {
            navigationController?.pushViewController(controller, animated: true)
        }
    }

    /// Tracks: Details Event!
    ///
    private func trackWillPushDetails(for note: WordPressData.Notification) {
        // Ensure we don't track if the app has been launched by a push notification in the background
        if UIApplication.shared.applicationState != .background {
            let properties = [Stats.noteTypeKey: note.type ?? Stats.noteTypeUnknown]
            WPAnalytics.track(.openedNotificationDetails, withProperties: properties)
        }
    }

    /// Failsafe: Make sure the Notifications List is onscreen!
    ///
    private func ensureNotificationsListIsOnscreen() {
        guard navigationController?.visibleViewController != self else {
            return
        }

        _ = navigationController?.popViewController(animated: false)
    }

    /// This method will make sure the Notification that's about to be displayed is not currently being filtered.
    ///
    private func ensureNoteIsNotBeingFiltered(_ note: WordPressData.Notification) {
        guard filter != .none else {
            return
        }

        let noteIndexPath = tableView.indexPathsForVisibleRows?
            .first { indexPath in
                note == tableViewHandler?.resultsController?.managedObject(atUnsafe: indexPath)
                    as? WordPressData.Notification
            }

        guard noteIndexPath == nil else {
            return
        }

        filter = .none
    }

    /// Will display an Undelete button on top of a given notification.
    /// On timeout, the destructive action (received via parameter) will be executed, and the notification
    /// will (supposedly) get deleted.
    ///
    /// -   Parameters:
    ///     -   noteObjectID: The Core Data ObjectID associated to a given notification.
    ///     -   request: A DeletionRequest Struct
    ///
    private func showUndeleteForNoteWithID(_ noteObjectID: NSManagedObjectID, request: NotificationDeletionRequest) {
        // Mark this note as Pending Deletion and Reload
        notificationDeletionRequests[noteObjectID] = request
        reloadRowForNotificationWithID(noteObjectID)

        // Dispatch the Action block
        perform(#selector(deleteNoteWithID), with: noteObjectID, afterDelay: Syncing.undoTimeout)
    }

    /// Presents the Notifications Settings screen.
    ///
    @objc func showNotificationSettings() {
        let controller = NotificationSettingsViewController()
        controller.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: self,
            action: #selector(closeNotificationSettings)
        )

        let navigationController = UINavigationController(rootViewController: controller)
        navigationController.modalPresentationStyle = .formSheet
        navigationController.modalTransitionStyle = .coverVertical

        present(navigationController, animated: true, completion: nil)
    }

    func cancelNextUpdateAnimation() {
        shouldCancelNextUpdateAnimation = true
    }
}

// MARK: - Notifications Deletion Mechanism
//
private extension NotificationsViewController {
    @objc func deleteNoteWithID(_ noteObjectID: NSManagedObjectID) {
        // Was the Deletion Canceled?
        guard let request = deletionRequestForNoteWithID(noteObjectID) else {
            return
        }

        // Hide the Notification
        notificationIdsBeingDeleted.insert(noteObjectID)
        reloadResultsController()

        // Hit the Deletion Action
        request.action { [weak self] success in
            guard let self else { return }

            self.notificationDeletionRequests.removeValue(forKey: noteObjectID)
            self.notificationIdsBeingDeleted.remove(noteObjectID)

            // Error: let's unhide the row
            if success == false {
                self.reloadResultsController()
            }
        }
    }

    func cancelDeletionRequestForNoteWithID(_ noteObjectID: NSManagedObjectID) {
        notificationDeletionRequests.removeValue(forKey: noteObjectID)
        reloadRowForNotificationWithID(noteObjectID)

        NSObject.cancelPreviousPerformRequests(
            withTarget: self,
            selector: #selector(deleteNoteWithID),
            object: noteObjectID
        )
    }

    func deletionRequestForNoteWithID(_ noteObjectID: NSManagedObjectID) -> NotificationDeletionRequest? {
        notificationDeletionRequests[noteObjectID]
    }

    // MARK: - Notifications Deletion from CommentDetailViewController

    // Comment moderation is handled by the view.
    // To avoid updating the Notifications here prematurely, affecting the previous/next buttons,
    // the Notifications are tracked in NotificationCommentDetailCoordinator when their comments are moderated.
    // Those Notifications are updated here when the view is shown to update the list accordingly.
    func syncNotificationsWithModeratedComments() {
        selectNextAvailableNotification(ignoring: notificationCommentDetailCoordinator.notificationsCommentModerated)

        notificationCommentDetailCoordinator.notificationsCommentModerated.forEach {
            syncNotification(with: $0.notificationId, timeout: Syncing.pushMaxWait, success: { _ in })
        }

        notificationCommentDetailCoordinator.notificationsCommentModerated = []
    }

    @objc func removeDeletedNotification(notification: NSNotification) {
        guard let userInfo = notification.userInfo,
            let deletedCommentID = userInfo[userInfoCommentIdKey] as? Int32,
            let notifications = tableViewHandler?.resultsController?.fetchedObjects as? [WordPressData.Notification]
        else {
            return
        }

        let notification = notifications.first(where: { notification -> Bool in
            guard let commentID = notification.metaCommentID else {
                return false
            }

            return commentID.intValue == deletedCommentID
        })

        syncDeletedNotification(notification)
    }

    func syncDeletedNotification(_ notification: WordPressData.Notification?) {
        guard let notification else {
            return
        }

        selectNextAvailableNotification(ignoring: [notification])

        syncNotification(
            with: notification.notificationId,
            timeout: Syncing.pushMaxWait,
            success: { [weak self] notification in
                self?.notificationCommentDetailCoordinator.notificationsCommentModerated
                    .removeAll(where: { $0.notificationId == notification.notificationId })
            }
        )
    }

    func selectNextAvailableNotification(ignoring: [WordPressData.Notification]) {
        // If the currently selected notification is about to be removed, find the next available and select it.
        // This is only necessary for split view to prevent the details from showing for removed notifications.
        if isShowingAlongsideDetailColumn,
            let selectedNotification,
            ignoring.contains(selectedNotification)
        {

            guard
                let notifications = tableViewHandler?.resultsController?.fetchedObjects
                    as? [WordPressData.Notification],
                let nextAvailable = notifications.first(where: { !ignoring.contains($0) }),
                let indexPath = tableViewHandler?.resultsController?.indexPath(forObject: nextAvailable)
            else {
                self.selectedNotification = nil
                return
            }

            self.selectedNotification = nextAvailable
            tableView(tableView, didSelectRowAt: indexPath)
        }
    }
}

// MARK: - Marking as Read
//
private extension NotificationsViewController {
    private enum Localization {
        static let markAllAsReadNoticeSuccess = NSLocalizedString(
            "Notifications marked as read",
            comment: "Title for mark all as read success notice"
        )

        static let markAllAsReadNoticeFailure = NSLocalizedString(
            "Failed marking Notifications as read",
            comment: "Message for mark all as read success notice"
        )
    }

    func markSelectedNotificationAsRead() {
        guard let note = selectedNotification else {
            return
        }

        markAsRead(note: note)
    }

    func markAsRead(note: WordPressData.Notification) {
        guard !note.read else {
            return
        }

        NotificationSyncMediator()?.markAsRead(note)
    }
}

extension NotificationsViewController {
    /// Marks all messages as read under the selected filter.
    ///
    @objc func markAllAsRead() {
        guard let notes = tableViewHandler?.resultsController?.fetchedObjects as? [WordPressData.Notification] else {
            return
        }

        WPAnalytics.track(.notificationsMarkAllReadTapped)

        let unreadNotifications = notes.filter {
            !$0.read
        }

        NotificationSyncMediator()?
            .markAsRead(
                unreadNotifications,
                completion: { error in
                    let notice = Notice(
                        title: error != nil
                            ? Localization.markAllAsReadNoticeFailure : Localization.markAllAsReadNoticeSuccess
                    )
                    ActionDispatcherFacade().dispatch(NoticeAction.post(notice))
                }
            )
    }
}

private extension NotificationsViewController {
    /// Presents a confirmation action sheet for mark all as read action.
    @objc func showMarkAllAsReadConfirmation() {
        let title: String

        switch filter {
        case .none:
            title = NSLocalizedString(
                "Mark all notifications as read?",
                comment: "Confirmation title for marking all notifications as read."
            )

        default:
            title = NSLocalizedString(
                "Mark all %1$@ notifications as read?",
                comment:
                    "Confirmation title for marking all notifications under a filter as read. %1$@ is replaced by the filter name."
            )
        }

        let alertController = UIAlertController(
            title: String.localizedStringWithFormat(title, filter.confirmationMessageTitle),
            message: nil,
            preferredStyle: .alert
        )
        alertController.view.accessibilityIdentifier = "mark-all-as-read-alert"

        alertController.addCancelActionWithTitle(SharedStrings.Button.cancel)

        alertController.addActionWithTitle(SharedStrings.Button.ok, style: .default) { [weak self] _ in
            self?.markAllAsRead()
        }

        present(alertController, animated: true, completion: nil)
    }

    func markAsUnread(note: WordPressData.Notification) {
        guard note.read else {
            return
        }

        NotificationSyncMediator()?.markAsUnread(note)
    }

    func markWelcomeNotificationAsSeenIfNeeded() {
        let welcomeNotificationSeenKey = userDefaults.welcomeNotificationSeenKey
        if !userDefaults.bool(forKey: welcomeNotificationSeenKey) {
            userDefaults.set(true, forKey: welcomeNotificationSeenKey)
            activityService.requestIconClear()
            // The tab-bar unread state also depends on this flag, so re-render it.
            activityService.refreshIndicators()
        }
    }
}

// MARK: - Unread notifications caching
//
private extension NotificationsViewController {
    /// Updates the cached list of unread notifications, and optionally reloads the results controller.
    ///
    func refreshUnreadNotifications(reloadingResultsController: Bool = true) {
        guard let notes = tableViewHandler?.resultsController?.fetchedObjects as? [WordPressData.Notification] else {
            return
        }

        let previous = unreadNotificationIds

        // This is additive because we don't want to remove anything
        // from the list unless we explicitly call
        // clearUnreadNotifications()
        notes.lazy.filter({ !$0.read })
            .forEach { note in
                unreadNotificationIds.insert(note.objectID)
            }
        if previous != unreadNotificationIds && reloadingResultsController {
            reloadResultsController()
        }
    }

    /// Empties the cached list of unread notifications.
    ///
    func clearUnreadNotifications() {
        let shouldReload = !unreadNotificationIds.isEmpty
        unreadNotificationIds.removeAll()
        if shouldReload {
            reloadResultsController()
        }
    }
}

// MARK: - WPTableViewHandler Helpers
//
private extension NotificationsViewController {
    func reloadResultsControllerIfNeeded() {
        // NSFetchedResultsController groups notifications based on a transient property ("sectionIdentifier").
        // Simply calling reloadData doesn't make the FRC recalculate the sections.
        // For that reason, let's force a reload, only when 1 day has elapsed, and sections would have changed.
        //
        let daysElapsed = Calendar.current.daysElapsedSinceDate(lastReloadDate)
        guard daysElapsed != 0 || needsReloadResults else {
            return
        }

        reloadResultsController()
    }

    func reloadResultsController() {
        // Update the Predicate: We can't replace the previous fetchRequest, since it's readonly!
        let fetchRequest = tableViewHandler?.resultsController?.fetchRequest
        fetchRequest?.predicate = predicateForFetchRequest()

        /// Refetch + Reload
        _ = try? tableViewHandler?.resultsController?.performFetch()

        reloadTableViewPreservingSelection()

        // Empty State?
        showNoResultsViewIfNeeded()

        // Don't overwork!
        lastReloadDate = Date()
        needsReloadResults = false
    }

    func reloadRowForNotificationWithID(_ noteObjectID: NSManagedObjectID) {
        do {
            let note = try mainContext.existingObject(with: noteObjectID)

            if let indexPath = tableViewHandler?.resultsController?.indexPath(forObject: note) {
                tableView.reloadRows(at: [indexPath], with: .fade)
            }
        } catch {
            Loggers.app.error("Error refreshing Notification Row \(error)")
        }
    }

    func selectRow(
        for notification: WordPressData.Notification,
        animated: Bool = true,
        scrollPosition: UITableView.ScrollPosition = .none
    ) {
        selectedNotification = notification

        // also ensure that the index path returned from results controller does not have negative row index.
        // ref: https://github.com/wordpress-mobile/WordPress-iOS/issues/15370
        guard let indexPath = tableViewHandler?.resultsController?.indexPath(forObject: notification),
            indexPath != tableView.indexPathForSelectedRow,
            0..<tableView.numberOfSections ~= indexPath.section,
            0..<tableView.numberOfRows(inSection: indexPath.section) ~= indexPath.row
        else {
            return
        }

        Loggers.app.info(
            "\(self) \(#function) Selecting row at \(indexPath) for Notification: \(notification.notificationId) (\(notification.type ?? "Unknown type")) - \(notification.title ?? "No title")"
        )
        tableView.selectRow(at: indexPath, animated: animated, scrollPosition: scrollPosition)
    }

    func reloadTableViewPreservingSelection() {
        tableView.reloadData()

        // Show the current selection if our split view isn't collapsed
        if isShowingAlongsideDetailColumn, let notification = selectedNotification {
            selectRow(for: notification, animated: false, scrollPosition: .none)
        }
    }
}

// MARK: - UIRefreshControl Methods
//
extension NotificationsViewController {
    @objc func refresh() {
        guard let mediator = NotificationSyncMediator() else {
            tableView.refreshControl?.endRefreshing()
            return
        }

        let start = Date()

        mediator.sync { [weak self] error, _ in

            let delta = max(Syncing.minimumPullToRefreshDelay + start.timeIntervalSinceNow, 0)
            let delay = DispatchTime.now() + Double(Int64(delta * Double(NSEC_PER_SEC))) / Double(NSEC_PER_SEC)

            DispatchQueue.main.asyncAfter(deadline: delay) {
                self?.tableView.refreshControl?.endRefreshing()
                self?.clearUnreadNotifications()

                if let _ = error {
                    self?.handleConnectionError()
                }
            }
        }
    }
}

extension NotificationsViewController: NetworkAwareUI {
    func contentIsEmpty() -> Bool {
        tableViewHandler?.resultsController?.isEmpty() ?? true
    }

    func noConnectionMessage() -> String {
        NSLocalizedString(
            "No internet connection. Some content may be unavailable while offline.",
            comment: "Error message shown when the user is browsing Notifications without an internet connection."
        )
    }
}

extension NotificationsViewController: NetworkStatusDelegate {
    func networkStatusDidChange(active: Bool) {
        reloadResultsControllerIfNeeded()
    }
}

// MARK: - FilterTabBar Methods
//
extension NotificationsViewController {

    @objc func selectedFilterDidChange(_ filterBar: FilterTabBar) {
        selectedNotification = nil

        let properties = [Stats.selectedFilter: filter.analyticsTitle]
        WPAnalytics.track(.notificationsTappedSegmentedControl, withProperties: properties)

        updateUnreadNotificationsForFilterTabChange()

        reloadResultsController()

        selectFirstNotificationIfAppropriate()
    }

    @objc func selectFirstNotificationIfAppropriate() {
        guard isShowingAlongsideDetailColumn && selectedNotification == nil else {
            return
        }

        // If we don't currently have a selected notification and there is a notification in the list, then select it.
        if let firstNotification = tableViewHandler?.resultsController?.fetchedObjects?.first
            as? WordPressData.Notification,
            let indexPath = tableViewHandler?.resultsController?.indexPath(forObject: firstNotification)
        {
            selectRow(for: firstNotification, animated: false, scrollPosition: .none)
            self.tableView(tableView, didSelectRowAt: indexPath)
            return
        }
    }

    @objc func updateUnreadNotificationsForFilterTabChange() {
        if filter == .unread {
            refreshUnreadNotifications(reloadingResultsController: false)
        } else {
            clearUnreadNotifications()
        }
    }
}

// MARK: - WPTableViewHandlerDelegate Methods
//
extension NotificationsViewController: WPTableViewHandlerDelegate {
    func managedObjectContext() -> NSManagedObjectContext {
        ContextManager.shared.mainContext
    }

    func fetchRequest() -> NSFetchRequest<NSFetchRequestResult>? {
        let request = NSFetchRequest<NSFetchRequestResult>(entityName: entityName())
        request.sortDescriptors = [NSSortDescriptor(key: Filter.sortKey, ascending: false)]
        request.predicate = predicateForFetchRequest()

        return request
    }

    @objc func predicateForFetchRequest() -> NSPredicate {
        let deletedIdsPredicate = NSPredicate(format: "NOT (SELF IN %@)", Array(notificationIdsBeingDeleted))
        let selectedFilterPredicate = predicateForSelectedFilters()
        return NSCompoundPredicate(
            andPredicateWithSubpredicates: [deletedIdsPredicate, selectedFilterPredicate, scope.predicate]
        )
    }

    @objc func predicateForSelectedFilters() -> NSPredicate {
        guard let condition = filter.condition else {
            return NSPredicate(value: true)
        }

        var subpredicates: [NSPredicate] = [NSPredicate(format: condition)]

        if filter == .unread {
            subpredicates.append(NSPredicate(format: "SELF IN %@", Array(unreadNotificationIds)))
        }
        return NSCompoundPredicate(orPredicateWithSubpredicates: subpredicates)
    }

    func configureCell(_ cell: UITableViewCell, at indexPath: IndexPath) {
        // Required by `WPTableViewHandlerDelegate`. The cells are configured in `tableView(_:cellForRowAt:)`.
    }

    func sectionNameKeyPath() -> String {
        "sectionIdentifier"
    }

    @objc func entityName() -> String {
        Notification.classNameWithoutNamespaces()
    }

    private var shouldCountNotificationsForSecondAlert: Bool {
        userDefaults.notificationPrimerInlineWasAcknowledged
            && userDefaults.secondNotificationsAlertCount != Constants.secondNotificationsAlertDisabled
    }

    func tableViewWillChangeContent(_ tableView: UITableView) {
        guard shouldCountNotificationsForSecondAlert,
            let notification = tableViewHandler?.resultsController?.fetchedObjects?.first
                as? WordPressData.Notification,
            let timestamp = notification.timestamp
        else {
            timestampBeforeUpdatesForSecondAlert = nil
            return
        }

        timestampBeforeUpdatesForSecondAlert = timestamp
    }

    func tableViewDidChangeContent(_ tableView: UITableView) {
        guard shouldCancelNextUpdateAnimation == false else {
            shouldCancelNextUpdateAnimation = false
            return
        }
        refreshUnreadNotifications()
        updateCommentPagingButtons()

        // Update NoResults View
        showNoResultsViewIfNeeded()

        if let selectedNotification {
            selectRow(for: selectedNotification, animated: false, scrollPosition: .none)
        } else {
            selectFirstNotificationIfAppropriate()
        }
        // count new notifications for second alert
        guard shouldCountNotificationsForSecondAlert else {
            return
        }

        userDefaults.secondNotificationsAlertCount += newNotificationsForSecondAlert

        if isViewOnScreen() {
            showSecondNotificationsAlertIfNeeded()
        }
    }

    func shouldCancelUpdateAnimation() -> Bool {
        shouldCancelNextUpdateAnimation
    }

    // counts the new notifications for the second alert
    private var newNotificationsForSecondAlert: Int {

        guard let previousTimestamp = timestampBeforeUpdatesForSecondAlert,
            let notifications = tableViewHandler?.resultsController?.fetchedObjects as? [WordPressData.Notification]
        else {

            return 0
        }
        for notification in notifications.enumerated() {
            if let timestamp = notification.element.timestamp, timestamp <= previousTimestamp {
                return notification.offset
            }
        }
        return 0
    }

    private static func accessibilityHint(for note: WordPressData.Notification) -> String? {
        switch note.kind {
        case .comment:
            return NSLocalizedString(
                "Shows details and moderation actions.",
                comment: "Accessibility hint for a comment notification."
            )
        case .commentLike, .like:
            return NSLocalizedString(
                "Shows all likes.",
                comment: "Accessibility hint for a post or comment “like” notification."
            )
        case .follow:
            return NSLocalizedString(
                "Shows all followers",
                comment: "Accessibility hint for a follow notification."
            )
        case .matcher, .newPost:
            return NSLocalizedString(
                "Shows the post",
                comment: "Accessibility hint for a match/mention on a post notification."
            )
        default:
            return nil
        }
    }
}

// MARK: - Filter Helpers
//
private extension NotificationsViewController {
    func showFiltersSegmentedControlIfApplicable() {
        guard filterTabBar.isHidden == true && shouldDisplayFilters == true else {
            return
        }

        UIView.animate(
            withDuration: 0.33,
            animations: {
                self.filterTabBar.isHidden = false
            }
        )
    }

    func hideFiltersSegmentedControlIfApplicable() {
        if filterTabBar.isHidden == false && shouldDisplayFilters == false {
            self.filterTabBar.isHidden = true
        }
    }

    var shouldDisplayFilters: Bool {
        // Filters should only be hidden whenever there are no Notifications in the bucket (contrary to the FRC's
        // results, which are filtered by the active predicate!).
        //
        mainContext.countObjects(ofType: Notification.self) > 0 && !shouldDisplayJetpackPrompt
    }
}

// MARK: - NoResults Helpers
//
private extension NotificationsViewController {
    func showNoResultsViewIfNeeded() {
        noResultsViewController.remove()
        updateNavigationItems()

        // Hide the filter header if we're showing the Jetpack prompt
        hideFiltersSegmentedControlIfApplicable()

        // Show Filters if needed
        guard shouldDisplayNoResultsView == true else {
            showFiltersSegmentedControlIfApplicable()
            return
        }

        guard connectionAvailable() else {
            showNoConnectionView()
            return
        }

        // Refresh its properties: The user may have signed into WordPress.com
        noResultsViewController.rootView = AnyView(makeEmptyStateView(for: filter))
        addNoResultsToView()
    }

    private func makeEmptyStateView(for filter: Filter) -> some View {
        EmptyStateView {
            EmptyStateScaledImageLabel(filter.noResultsTitle, imageName: "wpl-bell")
        } description: {
            Text(filter.noResultsMessage)
        } actions: {
            Group {
                switch filter {
                case .none, .comment, .follow, .like:
                    Button(Strings.openReader) {
                        WPAnalytics.track(
                            .notificationsTappedViewReader,
                            withProperties: [Stats.sourceKey: Stats.sourceValue]
                        )
                        RootViewCoordinator.sharedPresenter.showReader()
                    }
                case .unread:
                    Button(Strings.createPost) {
                        WPAnalytics.track(
                            .notificationsTappedNewPost,
                            withProperties: [Stats.sourceKey: Stats.sourceValue]
                        )
                        RootViewCoordinator.sharedPresenter.showNewPostEditor()
                    }
                }
            }
            .font(.headline)
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
        }
    }

    func showNoConnectionView() {
        noResultsViewController.rootView = AnyView(
            EmptyStateView(noConnectionTitleText, systemImage: "network.slash", description: noConnectionMessage())
        )
        addNoResultsToView()
    }

    func addNoResultsToView() {
        addChild(noResultsViewController)
        tableView.insertSubview(noResultsViewController.view, belowSubview: tableHeaderView)
        noResultsViewController.view.frame = tableView.frame
        setupNoResultsViewConstraints()
        noResultsViewController.didMove(toParent: self)
    }

    func setupNoResultsViewConstraints() {
        guard let nrv = noResultsViewController.view else {
            return
        }
        tableHeaderView.translatesAutoresizingMaskIntoConstraints = false
        nrv.pinEdges(relation: .lessThanOrEqual)
        nrv.pinCenter(offset: UIOffset(horizontal: 0, vertical: -32))
    }

    var noConnectionTitleText: String {
        NSLocalizedString(
            "Unable to Sync",
            comment: "Title of error prompt shown when a sync the user initiated fails."
        )
    }

    var noResultsButtonText: String? {
        filter.noResultsButtonTitle
    }

    var shouldDisplayJetpackPrompt: Bool {
        AccountHelper.isDotcomAvailable() == false && blogForJetpackPrompt != nil
    }

    var shouldDisplaySettingsButton: Bool {
        AccountHelper.isDotcomAvailable()
    }

    var shouldDisplayNoResultsView: Bool {
        tableViewHandler?.resultsController?.fetchedObjects?.isEmpty == true && !shouldDisplayJetpackPrompt
    }

    var shouldDisplayFullscreenNoResultsView: Bool {
        shouldDisplayNoResultsView && filter == .none
    }
}

// MARK: - Inline Prompt Helpers
//
internal extension NotificationsViewController {
    func showInlinePrompt() {
        guard inlinePromptView.alpha != 1,
            userDefaults.notificationPrimerAlertWasDisplayed,
            userDefaults.notificationsTabAccessCount >= Constants.inlineTabAccessCount
        else {
            return
        }

        UIView.animate(
            withDuration: 0.33,
            delay: 0,
            options: .curveEaseIn,
            animations: {
                self.inlinePromptView.isHidden = false
            }
        )

        UIView.animate(
            withDuration: 0.33 * 0.5,
            delay: 0.33 * 0.75,
            options: .curveEaseIn,
            animations: {
                self.inlinePromptView.alpha = 1
            }
        )
    }

    func hideInlinePrompt(delay: TimeInterval) {
        UIView.animate(
            withDuration: 0.33 * 0.75,
            delay: delay,
            animations: {
                self.inlinePromptView.alpha = 0
            }
        )

        UIView.animate(
            withDuration: 0.33,
            delay: delay + 0.33 * 0.5,
            animations: {
                self.inlinePromptView.isHidden = true
            }
        )
    }
}

// MARK: - Sync'ing Helpers
//
private extension NotificationsViewController {
    func syncNewNotifications() {
        guard connectionAvailable() else {
            return
        }

        let mediator = NotificationSyncMediator()
        mediator?.sync()
    }

    func syncNotification(
        with noteId: String,
        timeout: TimeInterval,
        success: @escaping (_ note: WordPressData.Notification) -> Void
    ) {
        let mediator = NotificationSyncMediator()
        let startDate = Date()

        Loggers.app.info("Sync'ing Notification [\(noteId)]")

        mediator?
            .syncNote(with: noteId) { _, note in
                guard abs(startDate.timeIntervalSinceNow) <= timeout else {
                    Loggers.app.error("Error: Timeout while trying to load Notification [\(noteId)]")
                    return
                }

                guard let note else {
                    Loggers.app.error("Error: Couldn't load Notification [\(noteId)]")
                    return
                }

                Loggers.app.info("Notification Sync'ed in \(startDate.timeIntervalSinceNow) seconds")
                success(note)
            }
    }

    /// Notifications became visible: hand the newest observed timestamp to the
    /// activity service, which clears the bell, clears the icon, and submits seen.
    func notificationsBecameVisible() {
        guard scope.tracksAccountActivity else {
            return
        }
        activityService.notificationsBecameVisible(
            self,
            accountUUID: boundAccountUUID,
            newestTimestamp: newestNotificationTimestamp()
        )
    }

    /// While the list is visible, hands its newest timestamp to the activity
    /// service to submit as seen. The context observer that calls this exists
    /// only while the list is on screen.
    func notificationsListDidUpdate() {
        guard scope.tracksAccountActivity, UIApplication.shared.applicationState == .active else {
            return
        }
        activityService.notificationsListDidUpdate(
            self,
            accountUUID: boundAccountUUID,
            newestTimestamp: newestNotificationTimestamp()
        )
    }

    func bindToCurrentAccount() {
        boundAccountUUID = (try? WPAccount.lookupDefaultWordPressComAccount(in: mainContext))?.uuid
    }

    /// The newest stored notification timestamp, if any. Ignores the selected
    /// filter: the backend clears its unseen flag only when the newest
    /// notification is marked seen.
    func newestNotificationTimestamp() -> Date? {
        let request = NSFetchRequest<WordPressData.Notification>(entityName: entityName())
        request.sortDescriptors = [NSSortDescriptor(key: Filter.sortKey, ascending: false)]
        request.fetchLimit = 1
        // Not `timestampAsDate`: it substitutes the current date when the stored
        // string does not parse, which would mark unseen notifications seen.
        guard let timestamp = (try? mainContext.fetch(request))?.first?.timestamp else {
            return nil
        }
        return Date.dateWithISO8601String(timestamp)
    }

    func loadNotification(with noteId: String) -> WordPressData.Notification? {
        let predicate = NSPredicate(format: "(notificationId == %@)", noteId)

        return mainContext.firstObject(ofType: Notification.self, matching: predicate)
    }

    func loadNotification(
        near note: WordPressData.Notification,
        withIndexDelta delta: Int
    ) -> WordPressData.Notification? {
        guard let notifications = tableViewHandler?.resultsController?.fetchedObjects as? [WordPressData.Notification]
        else {
            return nil
        }

        return viewModel.loadNotification(
            near: note,
            allNotifications: notifications,
            withIndexDelta: delta
        )
    }

    func resetNotifications() {
        do {
            selectedNotification = nil
            mainContext.deleteAllObjects(ofType: Notification.self)
            try mainContext.save()
        } catch {
            Loggers.app.error("Error while trying to nuke Notifications Collection: [\(error)]")
        }
    }
}

// MARK: - Details Navigation Datasource
//
extension NotificationsViewController: NotificationsNavigationDataSource {
    @objc func notification(succeeding note: WordPressData.Notification) -> WordPressData.Notification? {
        loadNotification(near: note, withIndexDelta: -1)
    }

    @objc func notification(preceding note: WordPressData.Notification) -> WordPressData.Notification? {
        loadNotification(near: note, withIndexDelta: +1)
    }
}

// MARK: - SearchableActivity Conformance
//
extension NotificationsViewController: SearchableActivityConvertable {
    var activityType: String {
        WPActivityType.notifications.rawValue
    }

    var activityTitle: String {
        NSLocalizedString(
            "Notifications",
            comment: "Title of the 'Notifications' tab - used for spotlight indexing on iOS."
        )
    }

    var activityKeywords: Set<String>? {
        let keyWordString = NSLocalizedString(
            "wordpress, notifications, alerts, updates",
            comment:
                "This is a comma separated list of keywords used for spotlight indexing of the 'Notifications' tab."
        )
        let keywordArray = keyWordString.arrayOfTags()

        guard !keywordArray.isEmpty else {
            return nil
        }

        return Set(keywordArray)
    }
}

// MARK: - Private Properties
//
private extension NotificationsViewController {
    var mainContext: NSManagedObjectContext {
        ContextManager.shared.mainContext
    }

    var userDefaults: UserPersistentRepository {
        UserPersistentStoreFactory.instance()
    }

    /// The filters installed in the filter bar. The bar's selected index is an index into this
    /// array, not a `Filter` raw value.
    var filters: [Filter] {
        switch scope {
        case .all: Filter.allCases
        case .reader: [.none, .unread]
        }
    }

    var filter: Filter {
        get {
            guard let selectedIndex = filterTabBar?.selectedIndex, filters.indices.contains(selectedIndex) else {
                return .none
            }
            return filters[selectedIndex]
        }
        set {
            filterTabBar?.setSelectedIndex(filters.firstIndex(of: newValue) ?? 0)
            reloadResultsController()
        }
    }

    enum Filter: Int, FilterTabBarItem, CaseIterable {
        case none = 0
        case unread = 1
        case comment = 2
        case follow = 3
        case like = 4

        var condition: String? {
            switch self {
            case .none: return nil
            case .unread: return "read = NO"
            case .comment: return "type = '\(NotificationKind.comment.rawValue)'"
            case .follow: return "type = '\(NotificationKind.follow.rawValue)'"
            case .like:
                return "type = '\(NotificationKind.like.rawValue)' OR type = '\(NotificationKind.commentLike.rawValue)'"
            }
        }

        var title: String {
            switch self {
            case .none: return NSLocalizedString("All", comment: "Displays all of the Notifications, unfiltered")
            case .unread: return NSLocalizedString("Unread", comment: "Filters Unread Notifications")
            case .comment: return NSLocalizedString("Comments", comment: "Filters Comments Notifications")
            case .follow:
                return NSLocalizedString(
                    "notifications.filter.subscribers.title",
                    value: "Subscribers",
                    comment: "Filters Subscribers Notifications"
                )
            case .like: return NSLocalizedString("Likes", comment: "Filters Likes Notifications")
            }
        }

        var analyticsTitle: String {
            switch self {
            case .none: return "All"
            case .unread: return "Unread"
            case .comment: return "Comments"
            case .follow: return "Follows"
            case .like: return "Likes"
            }
        }

        var confirmationMessageTitle: String {
            switch self {
            case .none: return ""
            case .unread:
                return NSLocalizedString(
                    "unread",
                    comment: "Displayed in the confirmation alert when marking unread notifications as read."
                )
            case .comment:
                return NSLocalizedString(
                    "comment",
                    comment: "Displayed in the confirmation alert when marking comment notifications as read."
                )
            case .follow:
                return NSLocalizedString(
                    "notifications.filter.subscriptions.confirmationMessageTitle",
                    value: "subscribe",
                    comment: "Displayed in the confirmation alert when marking follow notifications as read."
                )
            case .like:
                return NSLocalizedString(
                    "like",
                    comment: "Displayed in the confirmation alert when marking like notifications as read."
                )
            }
        }

        var noResultsTitle: String {
            switch self {
            case .none:
                return NSLocalizedString(
                    "No notifications yet",
                    comment: "Displayed in the Notifications Tab as a title, when there are no notifications"
                )
            case .unread:
                return NSLocalizedString(
                    "You're all up to date!",
                    comment:
                        "Displayed in the Notifications Tab as a title, when the Unread Filter shows no unread notifications as a title"
                )
            case .comment:
                return NSLocalizedString(
                    "No comments yet",
                    comment:
                        "Displayed in the Notifications Tab as a title, when the Comments Filter shows no notifications"
                )
            case .follow:
                return NSLocalizedString(
                    "notifications.noresults.subscribers",
                    value: "No subscribers yet",
                    comment:
                        "Displayed in the Notifications Tab as a title, when the Subscriber Filter shows no notifications"
                )
            case .like:
                return NSLocalizedString(
                    "No likes yet",
                    comment:
                        "Displayed in the Notifications Tab as a title, when the Likes Filter shows no notifications"
                )
            }
        }

        var noResultsMessage: String {
            switch self {
            case .none:
                return NSLocalizedString(
                    "Get active! Comment on posts from blogs you follow.",
                    comment: "Displayed in the Notifications Tab as a message, when there are no notifications"
                )
            case .unread:
                return NSLocalizedString(
                    "Reignite the conversation: write a new post.",
                    comment:
                        "Displayed in the Notifications Tab as a message, when the Unread Filter shows no notifications"
                )
            case .comment:
                return NSLocalizedString(
                    "Join a conversation: comment on posts from blogs you follow.",
                    comment:
                        "Displayed in the Notifications Tab as a message, when the Comments Filter shows no notifications"
                )
            case .follow,
                .like:
                return NSLocalizedString(
                    "Get noticed: comment on posts you've read.",
                    comment:
                        "Displayed in the Notifications Tab as a message, when the Follow Filter shows no notifications"
                )
            }
        }

        var noResultsButtonTitle: String {
            switch self {
            case .none,
                .comment,
                .follow,
                .like:
                return NSLocalizedString(
                    "Go to Reader",
                    comment: "Displayed in the Notifications Tab as a button title, when there are no notifications"
                )
            case .unread:
                return NSLocalizedString(
                    "Create a Post",
                    comment:
                        "Displayed in the Notifications Tab as a button title, when the Unread Filter shows no notifications"
                )
            }
        }

        static let sortKey = "timestamp"
    }

    enum Settings {
        static let estimatedRowHeight = CGFloat(60)
    }

    enum Stats {
        static let noteTypeKey = "notification_type"
        static let noteTypeUnknown = "unknown"
        static let sourceKey = "source"
        static let sourceValue = "notifications"
        static let selectedFilter = "selected_filter"
    }

    enum Syncing {
        static let minimumPullToRefreshDelay = TimeInterval(1.5)
        static let pushMaxWait = TimeInterval(1.5)
        static let undoTimeout = TimeInterval(4)
    }

    enum InlinePrompt {
        static let section = "notifications"
    }
}

// MARK: - Push Notifications Permission Alert
extension NotificationsViewController {
    func showNotificationPrimersIfNeeded() {
        // Don't show the notification primers if we already asked during onboarding
        if userDefaults.onboardingNotificationsPromptDisplayed, userDefaults.notificationsTabAccessCount == 1 {
            return
        }

        guard canShowNotificationPrimers else {
            return
        }

        if shouldShowPrimeForPush {
            setupNotificationPrompt()
        }
        showNotificationPrimerAlertIfNeeded()
        showSecondNotificationsAlertIfNeeded()
    }

    private func showNotificationPrimerAlertIfNeeded() {
        guard shouldShowPrimeForPush, !userDefaults.notificationPrimerAlertWasDisplayed else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Constants.displayAlertDelay) {
            self.showNotificationPrimerAlert()
        }
    }

    private func didApproveNotificationAuthorization() {
        InteractiveNotificationsManager.shared.requestAuthorization { allowed in
            if allowed {
                // User has allowed notifications so we don't need to show the inline prompt
                UserPersistentStoreFactory.instance().notificationPrimerInlineWasAcknowledged = true
            }
            DispatchQueue.main.async {
                self.dismiss(animated: true)
            }
        }
    }

    private func showNotificationPrimerAlert() {
        let alertController = NotificationsViewController.makeNotificationPrimerAlertController { [weak self] in
            self?.didApproveNotificationAuthorization()
        }
        showNotificationAlert(alertController)
    }

    private func showSecondNotificationAlert() {
        let alertController = NotificationsViewController.makeNotificationSecondAlertController { [weak self] in
            self?.didApproveNotificationAuthorization()
        }
        showNotificationAlert(alertController)
    }

    private func showNotificationAlert(_ alertController: UIViewController) {
        let mainContext = ContextManager.shared.mainContext
        guard (try? WPAccount.lookupDefaultWordPressComAccount(in: mainContext)) != nil else {
            return
        }
        PushNotificationsManager.shared.loadAuthorizationStatus { [weak self] enabled in
            guard enabled == .notDetermined else {
                return
            }
            UserPersistentStoreFactory.instance().notificationPrimerAlertWasDisplayed = true
            self?.tabBarController?.present(alertController, animated: true)
        }
    }

    /// False while the app doesn't present push notifications, as in the WordPress app, so that the
    /// primers don't ask for a permission the app won't use.
    private var canShowNotificationPrimers: Bool {
        notificationMigrationService.shouldPresentNotifications()
    }

    private func showSecondNotificationsAlertIfNeeded() {
        guard userDefaults.secondNotificationsAlertCount >= Constants.secondNotificationsAlertThreshold,
            canShowNotificationPrimers
        else {
            return
        }
        showSecondNotificationAlert()
        userDefaults.secondNotificationsAlertCount = Constants.secondNotificationsAlertDisabled
    }

    private enum Constants {
        static let inlineTabAccessCount = 6
        static let displayAlertDelay = 0.2
        // number of notifications after which the second alert will show up
        static let secondNotificationsAlertThreshold = 10
        static let secondNotificationsAlertDisabled = -1
    }
}

// MARK: - Scrolling
//
extension NotificationsViewController: ScrollableViewController {
    // Used to scroll view to top when tapping on tab bar item when VC is already visible.
    func scrollViewToTop() {
        if isViewLoaded {
            tableView.scrollRectToVisible(CGRect(x: 0, y: 0, width: 1, height: 1), animated: true)
        }
    }
}

// MARK: - Jetpack banner delegate
//
extension NotificationsViewController: JPScrollViewDelegate {
    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        processJetpackBannerVisibility(scrollView)
    }
}

// MARK: - StoryboardLoadable

extension NotificationsViewController: StoryboardLoadable {
    static var defaultStoryboardName: String {
        "Notifications"
    }
}

private enum Strings {
    static let openReader = NSLocalizedString(
        "notifications.emptyState.buttonOpenReader",
        value: "Open Reader",
        comment: "Displayed in the Notifications Tab as a button title, when there are no notifications"
    )
    static let createPost = NSLocalizedString(
        "notifications.emptyState.buttonCreatePost",
        value: "Create Post",
        comment: "Displayed in the Notifications Tab as a button title, when the Unread Filter shows no notifications"
    )

    enum NavigationBar {
        static let notificationSettingsActionTitle = NSLocalizedString(
            "notificationsViewController.navigationBar.action.settings",
            value: "Notification Settings",
            comment: "Link to Notification Settings section"
        )
        static let markAllAsReadActionTitle = NSLocalizedString(
            "notificationsViewController.navigationBar.action.markAllAsRead",
            value: "Mark All As Read",
            comment: "Marks all notifications under the filter as read"
        )
        static let menuButtonAccessibilityLabel = NSLocalizedString(
            "notificationsViewController.navigationBar.menu.accessibilityLabel",
            value: "Navigation Bar Menu Button",
            comment: "Accessibility label for the navigation bar menu button"
        )
    }
}
