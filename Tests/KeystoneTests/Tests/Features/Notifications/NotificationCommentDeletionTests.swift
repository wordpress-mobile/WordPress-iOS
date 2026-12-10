import CoreData
import OHHTTPStubs
import OHHTTPStubsSwift
import Testing
import XCTest
@testable import WordPress
@testable import WordPressData

@MainActor
@Suite(.serialized)
struct NotificationCommentDeletionTests {
    @Test func deletionTargetsTheOriginatingNotificationAcrossSites() async throws {
        let stack = ContextManager.forTesting()
        let previousStack = ContextManager.overrideInstance
        let previousAccount = UserSettings.defaultDotComUUID
        ContextManager.overrideInstance = stack
        defer {
            UserSettings.defaultDotComUUID = previousAccount
            ContextManager.overrideInstance = previousStack
        }
        let account = AccountBuilder(stack.mainContext)
            .with(username: "NotificationCommentDeletionTests")
            .with(authToken: "token")
            .build()
        UserSettings.defaultDotComUUID = account.uuid

        let utility = NotificationUtility(coreDataStack: stack)
        let origin = try utility.loadCommentNotification()
        origin.notificationId = "1001"
        origin.meta = ["ids": ["site": 11, "comment": 7, "post": 3] as NSDictionary]
        let unrelated = try utility.loadCommentNotification()
        unrelated.notificationId = "1002"
        unrelated.meta = ["ids": ["site": 22, "comment": 7, "post": 3] as NSDictionary]
        stack.saveContextAndWait(stack.mainContext)
        #expect(origin.metaCommentID == unrelated.metaCommentID)
        #expect(origin.metaSiteID != unrelated.metaSiteID)

        let resynced = XCTestExpectation(description: "Originating notification re-synced")
        let stubbedNotes = stub(condition: isHost("public-api.wordpress.com")) { request in
            let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            if let ids = query.first(where: { $0.name == "ids" })?.value {
                #expect(ids == "1001")
                resynced.fulfill()
            }
            return HTTPStubsResponse(jsonObject: ["notes": [], "success": true], statusCode: 200, headers: nil)
        }

        defer { HTTPStubs.removeStub(stubbedNotes) }

        let controller = NotificationsViewController.loadFromStoryboard()
        controller.loadViewIfNeeded()
        controller.commentDidChange(.deleted, notificationID: origin.notificationId)

        let request = try #require(controller.fetchRequest())
        let visible = try stack.mainContext.fetch(request).compactMap { $0 as? WordPressData.Notification }
        #expect(visible.map(\.notificationId) == ["1002"])
        #expect(await XCTWaiter.fulfillment(of: [resynced], timeout: 3) == .completed)

        func storedNote(_ id: String) -> WordPressData.Notification? {
            stack.mainContext.firstObject(
                ofType: WordPressData.Notification.self,
                matching: NSPredicate(format: "notificationId == %@", id)
            )
        }
        let deadline = Date().addingTimeInterval(3)
        while storedNote("1001") != nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(storedNote("1001") == nil)
        #expect(storedNote("1002") == unrelated)
    }

    enum DetailAction: CaseIterable {
        case previous, next, delete
    }

    @Test(arguments: DetailAction.allCases)
    func detailActionAfterCanceledBackSwipe(_ action: DetailAction) async throws {
        let stack = ContextManager.forTesting()
        let previousStack = ContextManager.overrideInstance
        ContextManager.overrideInstance = stack
        defer { ContextManager.overrideInstance = previousStack }
        let stubbed = stub(condition: isHost("public-api.wordpress.com")) { _ in
            HTTPStubsResponse(jsonObject: ["notes": []], statusCode: 200, headers: nil)
        }
        defer { HTTPStubs.removeStub(stubbed) }

        let utility = NotificationUtility(coreDataStack: stack)
        let comment = try utility.loadCommentNotification()
        let neighbor = try utility.loadBadgeNotification()
        neighbor.read = true
        comment.timestamp = "2020-01-02T00:00:00Z"
        neighbor.timestamp = action == .next ? "2020-01-03T00:00:00Z" : "2020-01-01T00:00:00Z"
        stack.saveContextAndWait(stack.mainContext)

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
            #expect(navigation.topViewController === list)
            return
        }
        await waitForPresentation()
        let detail = try #require(navigation.topViewController as? NotificationDetailsViewController)
        #expect(detail.note == neighbor)
        #expect(navigation.viewControllers.count == 2)
    }

    enum StackedAction: CaseIterable {
        case previous, next, deleteOlder, deleteNewer, deleteOlderInBackground, refreshArrows
    }

    @Test(arguments: StackedAction.allCases)
    func stackedDetailsKeepTheirOwnNavigation(_ action: StackedAction) async throws {
        let stack = ContextManager.forTesting()
        let previousStack = ContextManager.overrideInstance
        ContextManager.overrideInstance = stack
        defer { ContextManager.overrideInstance = previousStack }
        let stubbed = stub(condition: isHost("public-api.wordpress.com")) { _ in
            HTTPStubsResponse(jsonObject: ["notes": []], statusCode: 200, headers: nil)
        }
        defer { HTTPStubs.removeStub(stubbed) }

        let utility = NotificationUtility(coreDataStack: stack)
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
        stack.saveContextAndWait(stack.mainContext)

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
        #expect(first.buttons.model.hasNext)
        #expect(!second.buttons.model.hasNext)

        switch action {
        case .refreshArrows:
            #expect(first.buttons.model.hasPrevious)
            stack.mainContext.delete(before)
            stack.saveContextAndWait(stack.mainContext)
            stack.mainContext.processPendingChanges()
            list.tableViewDidChangeContent(list.tableView)
            #expect(!first.buttons.model.hasPrevious)
            #expect(second.buttons.model.hasPrevious)
        case .deleteOlderInBackground:
            list.commentDidChange(.deleted, notificationID: older.notificationId)
            await waitForNavigation(navigation)
            #expect(navigation.viewControllers == [list, second.controller])
        case .deleteNewer:
            list.commentDidChange(.deleted, notificationID: newer.notificationId)
            await waitForNavigation(navigation)
            #expect(navigation.viewControllers == [list, first.controller])
        case .deleteOlder:
            navigation.popViewController(animated: false)
            list.commentDidChange(.deleted, notificationID: older.notificationId)
            await waitForNavigation(navigation)
            #expect(navigation.viewControllers == [list])
        case .previous, .next:
            navigation.popViewController(animated: false)
            if action == .previous {
                first.buttons.previous()
            } else {
                first.buttons.next()
            }
            await waitForPresentation()
            let detail = try #require(navigation.topViewController as? NotificationDetailsViewController)
            #expect(detail.note == (action == .previous ? before : after))
            #expect(navigation.viewControllers.count == 2)
        }
    }

    private func makeDetail(
        for note: WordPressData.Notification,
        in list: NotificationsViewController
    ) throws -> (controller: UIViewController, buttons: NotificationPagingButtons) {
        var controls: NotificationPagingButtons?
        let controller = try #require(
            list.makePagedCommentDetail(for: note) { buttons in
                controls = buttons
                return UIViewController()
            }
        )
        return (controller, try #require(controls))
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
        #expect(navigation.topViewController === detail.controller)
        return (navigation, detail.buttons)
    }

    private func waitForPresentation() async {
        // The list schedules detail presentation on the main queue after selection.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
