import CoreData
import Foundation
import Testing
import UIKit
import WordPressData
import WordPressMediaLibrary
import WordPressShared
@testable import WordPress

@MainActor
struct MediaLibraryRoutingTests {
    @Test func simpleSite_routesToLibrary() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = makeSimpleBlog(in: context)

        let route = MediaLibraryRouting.route(
            for: blog,
            isMediaLibraryV2Enabled: true,
            keychain: keychain
        )

        #expect(route == .library)
    }

    @Test func atomicSiteWithoutApplicationPassword_routesToLibrary() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = BlogBuilder(context)
            .isHostedAtWPcom()
            .with(atomic: true)
            .withAnAccount(username: "route-atomic-no-pw-\(UUID().uuidString)", authToken: "valid-token")
            .with(dotComID: 2002)
            .build()

        let route = MediaLibraryRouting.route(
            for: blog,
            isMediaLibraryV2Enabled: true,
            keychain: keychain
        )

        #expect(route == .library)
    }

    @Test func atomicSiteWithApplicationPassword_routesToLibrary() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = BlogBuilder(context)
            .isHostedAtWPcom()
            .with(atomic: true)
            .withAnAccount(username: "route-atomic-pw-\(UUID().uuidString)", authToken: "valid-token")
            .with(dotComID: 2003)
            .with(username: "admin")
            .with(restApiRootURL: "https://atomic.example.com/wp-json/")
            .withApplicationPassword("atomic-app-password", using: keychain)
            .build()

        let route = MediaLibraryRouting.route(
            for: blog,
            isMediaLibraryV2Enabled: true,
            keychain: keychain
        )

        #expect(route == .library)
    }

    @Test func jetpackConnectedSite_routesToLibrary() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = BlogBuilder(context)
            .isNotHostedAtWPcom()
            .withJetpack(version: "16.5")
            .withAnAccount(username: "route-jetpack-\(UUID().uuidString)", authToken: "valid-token")
            .with(dotComID: 2004)
            .build()

        let route = MediaLibraryRouting.route(
            for: blog,
            isMediaLibraryV2Enabled: true,
            keychain: keychain
        )

        #expect(route == .library)
    }

    @Test func selfHostedSiteWithApplicationPassword_routesToLibrary() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = makeSelfHostedBlogWithApplicationPassword(in: context, keychain: keychain)

        let route = MediaLibraryRouting.route(
            for: blog,
            isMediaLibraryV2Enabled: true,
            keychain: keychain
        )

        #expect(route == .library)
    }

    @Test func selfHostedSiteWithoutApplicationPassword_routesToApplicationPassword() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = makeXmlRpcOnlyBlog(in: context)

        let route = MediaLibraryRouting.route(
            for: blog,
            isMediaLibraryV2Enabled: true,
            keychain: keychain
        )

        #expect(route == .applicationPassword)
    }

    @Test func selfHostedSiteWithApplicationPasswordButNoRestApiRoot_routesToApplicationPassword() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = BlogBuilder(context, dotComID: nil)
            .isNotHostedAtWPcom()
            .with(url: "https://incomplete-rest.example.com")
            .with(username: "admin")
            .withApplicationPassword("app-password", using: keychain)
            .build()
        blog.restApiRootURL = nil

        let route = MediaLibraryRouting.route(
            for: blog,
            isMediaLibraryV2Enabled: true,
            keychain: keychain
        )

        #expect(route == .applicationPassword)
    }

    @Test func wpcomAccountWithoutToken_routesToFailure() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = makeTokenlessAccountBlog(in: context)

        let route = MediaLibraryRouting.route(
            for: blog,
            isMediaLibraryV2Enabled: true,
            keychain: keychain
        )

        #expect(route == .failure)
    }

    @Test func wpcomAccountWithoutDotComIDOrApplicationPassword_routesToFailure() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = BlogBuilder(context, dotComID: nil)
            .isHostedAtWPcom()
            .withAnAccount(username: "route-no-id-\(UUID().uuidString)", authToken: "valid-token")
            .build()

        let route = MediaLibraryRouting.route(
            for: blog,
            isMediaLibraryV2Enabled: true,
            keychain: keychain
        )

        #expect(route == .failure)
    }

    @Test func selfHostedSiteWithUnparseableUrl_routesToFailure() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = BlogBuilder(context, dotComID: nil)
            .isNotHostedAtWPcom()
            .with(username: "admin")
            .with(url: "http://[::1")
            .build()
        #expect((try? blog.getUrl()) == nil)

        let route = MediaLibraryRouting.route(
            for: blog,
            isMediaLibraryV2Enabled: true,
            keychain: keychain
        )

        #expect(route == .failure)
    }

    @Test func flagOff_routesAllSiteTypesToLegacy() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blogs = [
            makeSimpleBlog(in: context),
            makeSelfHostedBlogWithApplicationPassword(in: context, keychain: keychain),
            makeXmlRpcOnlyBlog(in: context)
        ]

        for blog in blogs {
            let route = MediaLibraryRouting.route(
                for: blog,
                isMediaLibraryV2Enabled: false,
                keychain: keychain
            )
            #expect(route == .legacy)
        }
    }

    @Test func entryPoints_flagOn_neverReturnNilForAnySiteType() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let presenter = UIViewController()
        let blogs = [
            makeSimpleBlog(in: context),
            makeSelfHostedBlogWithApplicationPassword(in: context, keychain: keychain),
            makeXmlRpcOnlyBlog(in: context),
            makeTokenlessAccountBlog(in: context)
        ]

        for blog in blogs {
            #expect(
                MediaLibraryRouting.makeViewController(
                    for: blog,
                    baseAnalyticsProperties: [:],
                    isMediaLibraryV2Enabled: true,
                    keychain: keychain
                ) != nil
            )
            #expect(
                MediaLibraryRouting.makeView(
                    for: blog,
                    baseAnalyticsProperties: [:],
                    presentingViewController: presenter,
                    isMediaLibraryV2Enabled: true,
                    keychain: keychain
                ) != nil
            )
        }
    }

    @Test func entryPoints_flagOff_returnNilForAllSiteTypes() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let presenter = UIViewController()
        let blogs = [
            makeSimpleBlog(in: context),
            makeSelfHostedBlogWithApplicationPassword(in: context, keychain: keychain),
            makeXmlRpcOnlyBlog(in: context),
            makeTokenlessAccountBlog(in: context)
        ]

        for blog in blogs {
            #expect(
                MediaLibraryRouting.makeViewController(
                    for: blog,
                    baseAnalyticsProperties: [:],
                    isMediaLibraryV2Enabled: false,
                    keychain: keychain
                ) == nil
            )
            #expect(
                MediaLibraryRouting.makeView(
                    for: blog,
                    baseAnalyticsProperties: [:],
                    presentingViewController: presenter,
                    isMediaLibraryV2Enabled: false,
                    keychain: keychain
                ) == nil
            )
        }
    }

    @Test func makeViewController_withOpenPhotosPicker_flagOn_neverReturnsNilForAnySiteType() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blogs = [
            makeSimpleBlog(in: context),
            makeSelfHostedBlogWithApplicationPassword(in: context, keychain: keychain),
            makeXmlRpcOnlyBlog(in: context),
            makeTokenlessAccountBlog(in: context)
        ]

        for blog in blogs {
            #expect(
                MediaLibraryRouting.makeViewController(
                    for: blog,
                    baseAnalyticsProperties: [:],
                    initialAction: .openPhotosPicker,
                    isMediaLibraryV2Enabled: true,
                    keychain: keychain
                ) != nil
            )
        }
    }

    @Test func makeViewController_withOpenPhotosPicker_flagOff_returnsNilForAllSiteTypes() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blogs = [
            makeSimpleBlog(in: context),
            makeSelfHostedBlogWithApplicationPassword(in: context, keychain: keychain),
            makeXmlRpcOnlyBlog(in: context),
            makeTokenlessAccountBlog(in: context)
        ]

        for blog in blogs {
            #expect(
                MediaLibraryRouting.makeViewController(
                    for: blog,
                    baseAnalyticsProperties: [:],
                    initialAction: .openPhotosPicker,
                    isMediaLibraryV2Enabled: false,
                    keychain: keychain
                ) == nil
            )
        }
    }

    @Test func makeViewController_disablesLargeTitleDisplayMode() throws {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = makeSimpleBlog(in: context)

        let viewController = try #require(
            MediaLibraryRouting.makeViewController(
                for: blog,
                baseAnalyticsProperties: [:],
                isMediaLibraryV2Enabled: true,
                keychain: keychain
            )
        )

        #expect(viewController.navigationItem.largeTitleDisplayMode == .never)
    }

    @Test func presentingViewController_prefersNavigationControllerAndFallsBackToSelf() {
        let standalone = UIViewController()
        #expect(MediaLibraryRouting.presentingViewController(for: standalone) === standalone)

        let child = UIViewController()
        let navigationController = UINavigationController(rootViewController: child)
        #expect(MediaLibraryRouting.presentingViewController(for: child) === navigationController)
    }

    @Test func makeViewController_releasesWhenDropped() {
        let context = ContextManager.forTesting().mainContext
        let keychain = TestKeychain()
        let blog = makeXmlRpcOnlyBlog(in: context)

        weak var weakController: UIViewController?
        do {
            let controller = MediaLibraryRouting.makeViewController(
                for: blog,
                baseAnalyticsProperties: [:],
                isMediaLibraryV2Enabled: true,
                keychain: keychain
            )
            #expect(controller != nil)
            weakController = controller
        }

        #expect(weakController == nil)
    }

    private func makeSimpleBlog(in context: NSManagedObjectContext) -> Blog {
        BlogBuilder(context)
            .isHostedAtWPcom()
            .withAnAccount(username: "route-simple-\(UUID().uuidString)", authToken: "valid-token")
            .with(dotComID: 2001)
            .build()
    }

    private func makeSelfHostedBlogWithApplicationPassword(
        in context: NSManagedObjectContext,
        keychain: any KeychainAccessible
    ) -> Blog {
        BlogBuilder(context, dotComID: nil)
            .isNotHostedAtWPcom()
            .with(url: "https://selfhosted-app-pw.example.com")
            .with(username: "admin")
            .with(restApiRootURL: "https://selfhosted-app-pw.example.com/wp-json/")
            .withApplicationPassword("selfhosted-app-password", using: keychain)
            .build()
    }

    private func makeXmlRpcOnlyBlog(in context: NSManagedObjectContext) -> Blog {
        BlogBuilder(context, dotComID: nil)
            .isNotHostedAtWPcom()
            .with(url: "https://xmlrpc-only.example.com")
            .with(username: "admin")
            .build()
    }

    private func makeTokenlessAccountBlog(in context: NSManagedObjectContext) -> Blog {
        let blog = BlogBuilder(context)
            .isHostedAtWPcom()
            .withAnAccount(username: "route-notoken-\(UUID().uuidString)", authToken: "initial")
            .with(dotComID: 2008)
            .build()
        blog.account?.authToken = nil
        return blog
    }
}
