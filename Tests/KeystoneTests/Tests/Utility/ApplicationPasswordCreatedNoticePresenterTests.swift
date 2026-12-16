import BuildSettingsKit
import Foundation
import Testing
import UIKit
import WordPressData

@testable import WordPress

struct ApplicationPasswordCreatedNoticeContentTests {
    @Test(arguments: [
        (AppBrand.wordpress, "WordPress uses it to connect to devin.org."),
        (AppBrand.jetpack, "Jetpack uses it to connect to devin.org."),
        (AppBrand.reader, "WordPress Reader uses it to connect to devin.org.")
    ])
    func noticeContentMatchesExpectedWording(brand: AppBrand, expectedMessage: String) {
        let content = ApplicationPasswordCreatedNoticePresenter.makeNoticeContent(
            appName: SelfHostedSiteAuthenticator.appName(for: brand),
            siteAddress: "devin.org"
        )

        #expect(content.title == "Application password created")
        #expect(content.message == expectedMessage)
    }
}

@MainActor
struct ApplicationPasswordCreatedNoticePresenterTests {
    @Test("Posts an in-app Notice with View action when the app is in the foreground")
    func postsNoticeInForeground() async throws {
        let coreDataStack = ContextManager.forTesting()
        let blogID = try await createBlog(url: "https://devin.org/", in: coreDataStack)
        var postedNotices: [Notice] = []

        let presenter = ApplicationPasswordCreatedNoticePresenter(
            coreDataStack: coreDataStack,
            appBrand: .jetpack,
            applicationState: { .active },
            notificationCenter: NotificationCenter(),
            windowManager: { nil },
            postNotice: { postedNotices.append($0) }
        )

        presenter.present(for: blogID)

        #expect(postedNotices.count == 1)
        let notice = try #require(postedNotices.first)
        #expect(notice.title == "Application password created")
        #expect(notice.message == "Jetpack uses it to connect to devin.org.")
        #expect(notice.actionTitle == "View")
        #expect(notice.notificationInfo == nil)
    }

    @Test("Holds the Notice in memory while in the background and posts it when active")
    func holdsNoticeInBackgroundUntilAppBecomesActive() async throws {
        let coreDataStack = ContextManager.forTesting()
        let blogID = try await createBlog(url: "https://devin.org/", in: coreDataStack)
        let notificationCenter = NotificationCenter()
        var state: UIApplication.State = .background
        var postedNotices: [Notice] = []

        let presenter = ApplicationPasswordCreatedNoticePresenter(
            coreDataStack: coreDataStack,
            appBrand: .wordpress,
            applicationState: { state },
            notificationCenter: notificationCenter,
            windowManager: { nil },
            postNotice: { postedNotices.append($0) }
        )

        presenter.present(for: blogID)
        #expect(postedNotices.isEmpty)

        state = .active
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        #expect(postedNotices.count == 1)
        let notice = try #require(postedNotices.first)
        #expect(notice.title == "Application password created")
        #expect(notice.message == "WordPress uses it to connect to devin.org.")

        // Becoming active again does not repost the same Notice.
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        #expect(postedNotices.count == 1)
    }

    @Test("Does not post a held Notice if the site was removed before the app became active")
    func dropsHeldNoticeIfSiteDeletedBeforeAppBecomesActive() async throws {
        let coreDataStack = ContextManager.forTesting()
        let blogID = try await createBlog(url: "https://devin.org/", in: coreDataStack)
        let notificationCenter = NotificationCenter()
        var postedNotices: [Notice] = []

        let presenter = ApplicationPasswordCreatedNoticePresenter(
            coreDataStack: coreDataStack,
            appBrand: .jetpack,
            applicationState: { .background },
            notificationCenter: notificationCenter,
            windowManager: { nil },
            postNotice: { postedNotices.append($0) }
        )

        presenter.present(for: blogID)
        try await deleteBlog(blogID, in: coreDataStack)

        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        #expect(postedNotices.isEmpty)
    }

    @Test("Tapping View looks up the app window when the site still exists")
    func tappingViewLooksUpWindowManagerWhenSiteExists() async throws {
        let coreDataStack = ContextManager.forTesting()
        let blogID = try await createBlog(url: "https://devin.org/", in: coreDataStack)
        var postedNotices: [Notice] = []
        var windowManagerLookupCount = 0

        let presenter = ApplicationPasswordCreatedNoticePresenter(
            coreDataStack: coreDataStack,
            appBrand: .jetpack,
            applicationState: { .active },
            notificationCenter: NotificationCenter(),
            windowManager: {
                windowManagerLookupCount += 1
                return nil
            },
            postNotice: { postedNotices.append($0) }
        )

        presenter.present(for: blogID)
        let notice = try #require(postedNotices.first)

        let actionHandler = try #require(notice.actionHandler)
        actionHandler(false)
        #expect(windowManagerLookupCount == 0)

        actionHandler(true)
        #expect(windowManagerLookupCount == 1)
    }

    @Test("Tapping View does nothing when the site was removed before the tap")
    func tappingViewDoesNothingWhenSiteRemoved() async throws {
        let coreDataStack = ContextManager.forTesting()
        let blogID = try await createBlog(url: "https://devin.org/", in: coreDataStack)
        var postedNotices: [Notice] = []
        var windowManagerLookupCount = 0

        let presenter = ApplicationPasswordCreatedNoticePresenter(
            coreDataStack: coreDataStack,
            appBrand: .jetpack,
            applicationState: { .active },
            notificationCenter: NotificationCenter(),
            windowManager: {
                windowManagerLookupCount += 1
                return nil
            },
            postNotice: { postedNotices.append($0) }
        )

        presenter.present(for: blogID)
        let notice = try #require(postedNotices.first)

        try await deleteBlog(blogID, in: coreDataStack)
        let actionHandler = try #require(notice.actionHandler)
        actionHandler(true)

        #expect(windowManagerLookupCount == 0)
    }

    private func createBlog(
        url: String,
        in coreDataStack: CoreDataStack
    ) async throws -> TaggedManagedObjectID<Blog> {
        try await coreDataStack.performAndSave { context in
            let blog = Blog(context: context)
            blog.url = url
            blog.xmlrpc = "\(url)xmlrpc.php"
            return TaggedManagedObjectID(blog)
        }
    }

    private func deleteBlog(
        _ blogID: TaggedManagedObjectID<Blog>,
        in coreDataStack: CoreDataStack
    ) async throws {
        try await coreDataStack.performAndSave { context in
            let blog = try context.existingObject(with: blogID)
            context.delete(blog)
        }
    }
}
