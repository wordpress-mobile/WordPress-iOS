import CoreData
import OHHTTPStubs
import OHHTTPStubsSwift
import Testing
import XCTest
@testable import WordPress
@testable import WordPressData

// These controller tests replace the app's shared store and default account.
// Run them with XCTest so concurrent Swift Testing suites keep their own account and HTTP stubs.
@MainActor
final class NotificationCommentDeletionTests: CoreDataTestCase {
    override func setUp() async throws {
        try await super.setUp()
        contextManager.useAsSharedInstance(untilTestFinished: self)
    }

    func testDeletionTargetsTheOriginatingNotificationAcrossSites() async throws {
        let previousAccount = UserSettings.defaultDotComUUID
        defer { UserSettings.defaultDotComUUID = previousAccount }
        let account = AccountBuilder(mainContext)
            .with(username: "NotificationCommentDeletionTests")
            .with(authToken: "token")
            .build()
        defer { account.authToken = nil }
        UserSettings.defaultDotComUUID = account.uuid

        let utility = NotificationUtility(coreDataStack: contextManager)
        let origin = try utility.loadCommentNotification()
        origin.notificationId = "1001"
        origin.meta = ["ids": ["site": 11, "comment": 7, "post": 3] as NSDictionary]
        let unrelated = try utility.loadCommentNotification()
        unrelated.notificationId = "1002"
        unrelated.meta = ["ids": ["site": 22, "comment": 7, "post": 3] as NSDictionary]
        contextManager.saveContextAndWait(mainContext)
        XCTAssertEqual(origin.metaCommentID, unrelated.metaCommentID)
        XCTAssertNotEqual(origin.metaSiteID, unrelated.metaSiteID)

        let resynced = XCTestExpectation(description: "Originating notification re-synced")
        let getNotes = isMethodGET() && isHost("public-api.wordpress.com") && isPath("/rest/v1.1/notifications")
        let stubbedNotes = stub(condition: getNotes) { request in
            let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
            if let ids = query?.first(where: { $0.name == "ids" })?.value {
                XCTAssertEqual(ids, "1001")
                resynced.fulfill()
            }
            return HTTPStubsResponse(jsonObject: ["notes": [], "success": true], statusCode: 200, headers: nil)
        }

        defer { HTTPStubs.removeStub(stubbedNotes) }

        let controller = NotificationsViewController.loadFromStoryboard()
        controller.loadViewIfNeeded()
        controller.commentDidChange(.deleted, notificationID: origin.notificationId)

        let request = try XCTUnwrap(controller.fetchRequest())
        let visible = try mainContext.fetch(request).compactMap { $0 as? WordPressData.Notification }
        XCTAssertEqual(visible.map(\.notificationId), ["1002"])
        await fulfillment(of: [resynced], timeout: 3)

        func storedNote(_ id: String) -> WordPressData.Notification? {
            mainContext.firstObject(
                ofType: WordPressData.Notification.self,
                matching: NSPredicate(format: "notificationId == %@", id)
            )
        }
        let deadline = Date().addingTimeInterval(3)
        while storedNote("1001") != nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(storedNote("1001"))
        XCTAssertEqual(storedNote("1002"), unrelated)
    }

    private enum DetailAction {
        case previous, next, delete
    }

    func testPagesToPreviousAfterCanceledBackSwipe() async throws {
        try await detailActionAfterCanceledBackSwipe(.previous)
    }

    func testPagesToNextAfterCanceledBackSwipe() async throws {
        try await detailActionAfterCanceledBackSwipe(.next)
    }

    func testDeletesAfterCanceledBackSwipe() async throws {
        try await detailActionAfterCanceledBackSwipe(.delete)
    }

    private func detailActionAfterCanceledBackSwipe(_ action: DetailAction) async throws {
        let utility = NotificationUtility(coreDataStack: contextManager)
        let comment = try utility.loadCommentNotification()
        let neighbor = try utility.loadBadgeNotification()
        neighbor.read = true
        comment.timestamp = "2020-01-02T00:00:00Z"
        neighbor.timestamp = action == .next ? "2020-01-03T00:00:00Z" : "2020-01-01T00:00:00Z"
        contextManager.saveContextAndWait(mainContext)

        let list = NotificationsViewController.loadFromStoryboard()
        let window = UIWindow(frame: UIScreen.main.bounds)
        defer { window.isHidden = true }
        let (navigation, buttons) = try pushCommentAndBeginBackSwipe(comment, in: list, window: window)
        switch action {
        case .next:
            buttons.next()
        case .previous:
            buttons.previous()
        case .delete:
            list.commentDidChange(.deleted, notificationID: comment.notificationId)
            await waitForNavigation(navigation)
            XCTAssertTrue(navigation.topViewController === list)
            return
        }
        await waitForPresentation()
        let detail = try XCTUnwrap(navigation.topViewController as? NotificationDetailsViewController)
        XCTAssertEqual(detail.note, neighbor)
        XCTAssertEqual(navigation.viewControllers.count, 2)
    }

    private enum StackedAction {
        case previous, next, deleteOlder, deleteNewer, deleteOlderInBackground, refreshArrows
    }

    func testOlderDetailPagesToPrevious() async throws {
        try await stackedDetailsKeepTheirOwnNavigation(.previous)
    }

    func testOlderDetailPagesToNext() async throws {
        try await stackedDetailsKeepTheirOwnNavigation(.next)
    }

    func testDeletesOlderDetailAfterGoingBack() async throws {
        try await stackedDetailsKeepTheirOwnNavigation(.deleteOlder)
    }

    func testDeletesNewerDetail() async throws {
        try await stackedDetailsKeepTheirOwnNavigation(.deleteNewer)
    }

    func testDeletesOlderDetailInBackground() async throws {
        try await stackedDetailsKeepTheirOwnNavigation(.deleteOlderInBackground)
    }

    func testRefreshesOlderDetailArrows() async throws {
        try await stackedDetailsKeepTheirOwnNavigation(.refreshArrows)
    }

    private func stackedDetailsKeepTheirOwnNavigation(_ action: StackedAction) async throws {
        let utility = NotificationUtility(coreDataStack: contextManager)
        let older = try utility.loadCommentNotification()
        let newer = try utility.loadUnapprovedCommentNotification()
        let before = try utility.loadBadgeNotification()
        let after = try utility.loadLikeNotification()
        older.timestamp = "2020-01-02T00:00:00Z"
        newer.timestamp = "2020-01-04T00:00:00Z"
        after.timestamp = "2020-01-03T00:00:00Z"
        before.timestamp = "2020-01-01T00:00:00Z"
        before.read = true
        after.read = true
        contextManager.saveContextAndWait(mainContext)

        let list = NotificationsViewController.loadFromStoryboard()
        let window = UIWindow(frame: UIScreen.main.bounds)
        defer { window.isHidden = true }
        let navigation = UINavigationController(rootViewController: list)
        navigation.loadViewIfNeeded()
        list.loadViewIfNeeded()
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        let first = try makeDetail(for: older, in: list)
        navigation.pushViewController(first.controller, animated: false)
        navigation.pushViewController(UIViewController(), animated: false)
        // Opening the push pops the parent screen and pushes a second detail above the first.
        navigation.popViewController(animated: false)
        let second = try makeDetail(for: newer, in: list)
        navigation.pushViewController(second.controller, animated: false)
        XCTAssertTrue(first.buttons.model.hasNext)
        XCTAssertFalse(second.buttons.model.hasNext)

        switch action {
        case .refreshArrows:
            XCTAssertTrue(first.buttons.model.hasPrevious)
            mainContext.delete(before)
            contextManager.saveContextAndWait(mainContext)
            mainContext.processPendingChanges()
            list.tableViewDidChangeContent(list.tableView)
            XCTAssertFalse(first.buttons.model.hasPrevious)
            XCTAssertTrue(second.buttons.model.hasPrevious)
        case .deleteOlderInBackground:
            list.commentDidChange(.deleted, notificationID: older.notificationId)
            await waitForNavigation(navigation)
            XCTAssertEqual(navigation.viewControllers, [list, second.controller])
        case .deleteNewer:
            list.commentDidChange(.deleted, notificationID: newer.notificationId)
            await waitForNavigation(navigation)
            XCTAssertEqual(navigation.viewControllers, [list, first.controller])
        case .deleteOlder:
            navigation.popViewController(animated: false)
            list.commentDidChange(.deleted, notificationID: older.notificationId)
            await waitForNavigation(navigation)
            XCTAssertEqual(navigation.viewControllers, [list])
        case .previous, .next:
            navigation.popViewController(animated: false)
            if action == .previous {
                first.buttons.previous()
            } else {
                first.buttons.next()
            }
            await waitForPresentation()
            let detail = try XCTUnwrap(navigation.topViewController as? NotificationDetailsViewController)
            XCTAssertEqual(detail.note, action == .previous ? before : after)
            XCTAssertEqual(navigation.viewControllers.count, 2)
        }
    }

    private func makeDetail(
        for note: WordPressData.Notification,
        in list: NotificationsViewController
    ) throws -> (controller: UIViewController, buttons: NotificationPagingButtons) {
        var controls: NotificationPagingButtons?
        let controller = try XCTUnwrap(
            list.makePagedCommentDetail(for: note) { buttons in
                controls = buttons
                return UIViewController()
            }
        )
        return (controller, try XCTUnwrap(controls))
    }

    private func waitForNavigation(_ navigation: UINavigationController) async {
        if let transition = navigation.transitionCoordinator {
            await withCheckedContinuation { continuation in
                if !transition.animate(alongsideTransition: nil, completion: { _ in continuation.resume() }) {
                    continuation.resume()
                }
            }
        }
        await waitForPresentation()
    }

    private func pushCommentAndBeginBackSwipe(
        _ note: WordPressData.Notification,
        in list: NotificationsViewController,
        window: UIWindow
    ) throws -> (UINavigationController, NotificationPagingButtons) {
        let navigation = UINavigationController(rootViewController: list)
        navigation.loadViewIfNeeded()
        list.loadViewIfNeeded()
        let detail = try makeDetail(for: note, in: list)
        navigation.setViewControllers([list, detail.controller], animated: false)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        // UIKit starts the list appearance but keeps the detail on top when the swipe is canceled.
        list.beginAppearanceTransition(true, animated: true)
        list.beginAppearanceTransition(false, animated: true)
        list.endAppearanceTransition()
        XCTAssertTrue(navigation.topViewController === detail.controller)
        return (navigation, detail.buttons)
    }

    private func waitForPresentation() async {
        // The list schedules detail presentation on the main queue after selection.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
