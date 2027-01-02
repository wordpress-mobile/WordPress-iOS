import CoreData
import Foundation
import SwiftUI
import Testing
import UIKit
import WordPressData
import WordPressShared
@testable import WordPress

@MainActor
struct WordPressCoreRestApiGateTests {
    private struct StubDependencies: Equatable {
        let blogId: TaggedManagedObjectID<Blog>
        let siteURL: URL
    }

    private enum StubError: Error {
        case failed
    }

    @Test func siteValueBuilds_passesAndRunsDependenciesOnce() throws {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = BlogBuilder(contextManager.mainContext)
            .isHostedAtWPcom()
            .withAnAccount(username: "gate-pass-\(UUID().uuidString)", authToken: "valid-token")
            .with(dotComID: 1001)
            .build()
        let presenter = UIViewController()

        var callCount = 0
        var receivedSite: WordPressSite?
        let state = WordPressCoreRestApiGateState<StubDependencies>(
            blog: blog,
            source: "media_library",
            presentingViewController: presenter,
            keychain: keychain
        ) { site in
            callCount += 1
            receivedSite = site
            return StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
        }

        let expectedSite = try WordPressSite(blog: blog, keychain: keychain)
        #expect(callCount == 1)
        #expect(receivedSite?.blogId == expectedSite.blogId)
        #expect(receivedSite?.siteURL == expectedSite.siteURL)
        guard case .passed(let dependencies) = state.state else {
            Issue.record("Expected .passed state, got \(state.state)")
            return
        }
        #expect(dependencies == StubDependencies(blogId: expectedSite.blogId, siteURL: expectedSite.siteURL))
    }

    @Test func dependenciesThrow_entersFailureAndRetryPasses() {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = BlogBuilder(contextManager.mainContext)
            .isHostedAtWPcom()
            .withAnAccount(username: "gate-retry-\(UUID().uuidString)", authToken: "valid-token")
            .with(dotComID: 1002)
            .build()
        let presenter = UIViewController()

        var callCount = 0
        var shouldThrow = true
        let state = WordPressCoreRestApiGateState<StubDependencies>(
            blog: blog,
            source: "media_library",
            presentingViewController: presenter,
            keychain: keychain
        ) { site in
            callCount += 1
            if shouldThrow {
                throw StubError.failed
            }
            return StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
        }

        #expect(callCount == 1)
        guard case .failure = state.state else {
            Issue.record("Expected .failure state, got \(state.state)")
            return
        }

        shouldThrow = false
        state.retry()

        #expect(callCount == 2)
        guard case .passed = state.state else {
            Issue.record("Expected .passed state after retry, got \(state.state)")
            return
        }
    }

    @Test func xmlRpcOnlySite_entersApplicationPasswordWithoutBuildingDependencies() {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = makeXmlRpcOnlyBlog(in: contextManager.mainContext)
        let presenter = UIViewController()

        var callCount = 0
        let state = WordPressCoreRestApiGateState<StubDependencies>(
            blog: blog,
            source: "media_library",
            presentingViewController: presenter,
            keychain: keychain
        ) { site in
            callCount += 1
            return StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
        }

        #expect(callCount == 0)
        guard case .applicationPassword = state.state else {
            Issue.record("Expected .applicationPassword state, got \(state.state)")
            return
        }
    }

    @Test func xmlRpcOnlySite_afterAuthorizationPassesOnceAndIgnoresSecondReport() throws {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = makeXmlRpcOnlyBlog(in: contextManager.mainContext)
        let presenter = UIViewController()

        var callCount = 0
        let state = WordPressCoreRestApiGateState<StubDependencies>(
            blog: blog,
            source: "media_library",
            presentingViewController: presenter,
            keychain: keychain
        ) { site in
            callCount += 1
            return StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
        }

        guard case .applicationPassword = state.state else {
            Issue.record("Expected .applicationPassword state, got \(state.state)")
            return
        }

        blog.restApiRootURL = "https://selfhosted.example.com/wp-json/"
        try blog.setApplicationToken("app-password-token", using: keychain)

        state.handleApplicationPasswordAuthorized()
        #expect(callCount == 1)
        guard case .passed = state.state else {
            Issue.record("Expected .passed state after authorization, got \(state.state)")
            return
        }

        state.handleApplicationPasswordAuthorized()
        #expect(callCount == 1)
        guard case .passed = state.state else {
            Issue.record("Expected .passed state to remain after duplicate report, got \(state.state)")
            return
        }
    }

    @Test func xmlRpcOnlySite_authorizationReportWithUnchangedBlogEntersFailureNotLoop() {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = makeXmlRpcOnlyBlog(in: contextManager.mainContext)
        let presenter = UIViewController()

        var callCount = 0
        let state = WordPressCoreRestApiGateState<StubDependencies>(
            blog: blog,
            source: "media_library",
            presentingViewController: presenter,
            keychain: keychain
        ) { site in
            callCount += 1
            return StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
        }

        guard case .applicationPassword = state.state else {
            Issue.record("Expected initial .applicationPassword state, got \(state.state)")
            return
        }

        state.handleApplicationPasswordAuthorized()

        #expect(callCount == 0)
        guard case .failure = state.state else {
            Issue.record("Expected .failure state when site still lacks credentials, got \(state.state)")
            return
        }
    }

    @Test func tokenlessAccount_startsInFailureAndPassesAfterTokenRestoredOnRetry() {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = BlogBuilder(contextManager.mainContext)
            .isHostedAtWPcom()
            .withAnAccount(username: "gate-notoken-\(UUID().uuidString)", authToken: "initial")
            .with(dotComID: 1003)
            .build()
        blog.account?.authToken = nil
        let presenter = UIViewController()

        var callCount = 0
        let state = WordPressCoreRestApiGateState<StubDependencies>(
            blog: blog,
            source: "media_library",
            presentingViewController: presenter,
            keychain: keychain
        ) { site in
            callCount += 1
            return StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
        }

        #expect(callCount == 0)
        guard case .failure = state.state else {
            Issue.record("Expected .failure state for token-less account, got \(state.state)")
            return
        }

        state.retry()
        #expect(callCount == 0)
        guard case .failure = state.state else {
            Issue.record("Expected .failure state on retry with unchanged blog, got \(state.state)")
            return
        }

        blog.account?.authToken = "restored-token"
        state.retry()

        #expect(callCount == 1)
        guard case .passed = state.state else {
            Issue.record("Expected .passed state after restoring token and retrying, got \(state.state)")
            return
        }
    }

    @Test func unparseableUrl_startsInFailureAndEntersApplicationPasswordAfterUrlFixedOnRetry() {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = BlogBuilder(contextManager.mainContext, dotComID: nil)
            .isNotHostedAtWPcom()
            .with(username: "admin")
            .with(url: "http://[::1")
            .build()
        #expect((try? blog.getUrl()) == nil)
        let presenter = UIViewController()

        var callCount = 0
        let state = WordPressCoreRestApiGateState<StubDependencies>(
            blog: blog,
            source: "media_library",
            presentingViewController: presenter,
            keychain: keychain
        ) { site in
            callCount += 1
            return StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
        }

        #expect(callCount == 0)
        guard case .failure = state.state else {
            Issue.record("Expected .failure state for unparseable URL, got \(state.state)")
            return
        }

        blog.url = "https://repaired.example.com"
        state.retry()

        #expect(callCount == 0)
        guard case .applicationPassword = state.state else {
            Issue.record("Expected .applicationPassword state after fixing URL, got \(state.state)")
            return
        }
    }

    @Test func xmlRpcOnlySite_releasedPresenterBeforeInitEntersFailure() {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = makeXmlRpcOnlyBlog(in: contextManager.mainContext)

        let presenterReference: WeakViewControllerReference
        weak var weakPresenter: UIViewController?
        do {
            let presenter = UIViewController()
            weakPresenter = presenter
            presenterReference = WeakViewControllerReference(presenter)
        }
        #expect(weakPresenter == nil)

        var callCount = 0
        let state = WordPressCoreRestApiGateState<StubDependencies>(
            blog: blog,
            source: "media_library",
            presenterReference: presenterReference,
            keychain: keychain
        ) { site in
            callCount += 1
            return StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
        }

        #expect(callCount == 0)
        guard case .failure = state.state else {
            Issue.record("Expected .failure state when presenter is nil, got \(state.state)")
            return
        }
    }

    @Test func xmlRpcOnlySite_presenterLostWhileShowingPromptEntersFailure() {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = makeXmlRpcOnlyBlog(in: contextManager.mainContext)
        let presenter = UIViewController()

        let state = WordPressCoreRestApiGateState<StubDependencies>(
            blog: blog,
            source: "media_library",
            presentingViewController: presenter,
            keychain: keychain
        ) { site in
            StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
        }

        guard case .applicationPassword = state.state else {
            Issue.record("Expected .applicationPassword state, got \(state.state)")
            return
        }

        state.handlePresenterLost()

        guard case .failure = state.state else {
            Issue.record("Expected .failure state after presenter is lost, got \(state.state)")
            return
        }
    }

    @Test func gateView_holdsPresentingViewControllerWeakly() {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = makeXmlRpcOnlyBlog(in: contextManager.mainContext)

        weak var weakPresenter: UIViewController?
        var keptView: WordPressCoreRestApiRequiredView<StubDependencies, EmptyView>?

        do {
            let presenter = UIViewController()
            weakPresenter = presenter
            keptView = WordPressCoreRestApiRequiredView(
                blog: blog,
                localizedFeatureName: "Media Library",
                source: "media_library",
                presentingViewController: presenter,
                navigationTitle: "Media",
                failureMessage: "Failure",
                keychain: keychain,
                makeDependencies: { site in
                    StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
                },
                content: { _ in
                    EmptyView()
                }
            )
        }

        #expect(keptView != nil)
        #expect(weakPresenter == nil)
    }

    @Test func passedState_doesNotGoBackWhenApplicationPasswordIsRemoved() throws {
        let contextManager = ContextManager.forTesting()
        let keychain = TestKeychain()
        let blog = BlogBuilder(contextManager.mainContext, dotComID: nil)
            .isNotHostedAtWPcom()
            .with(url: "https://selfhosted-revoke.example.com")
            .with(username: "admin")
            .with(restApiRootURL: "https://selfhosted-revoke.example.com/wp-json/")
            .withApplicationPassword("initial-app-password", using: keychain)
            .build()
        let presenter = UIViewController()

        var callCount = 0
        let state = WordPressCoreRestApiGateState<StubDependencies>(
            blog: blog,
            source: "media_library",
            presentingViewController: presenter,
            keychain: keychain
        ) { site in
            callCount += 1
            return StubDependencies(blogId: site.blogId, siteURL: site.siteURL)
        }

        #expect(callCount == 1)
        guard case .passed = state.state else {
            Issue.record("Expected .passed state, got \(state.state)")
            return
        }

        try blog.deleteApplicationToken(using: keychain)

        state.retry()
        state.handlePresenterLost()
        state.handleApplicationPasswordAuthorized()

        #expect(callCount == 1)
        guard case .passed = state.state else {
            Issue.record("Expected .passed state to stay after password removal, got \(state.state)")
            return
        }
    }

    private func makeXmlRpcOnlyBlog(in context: NSManagedObjectContext) -> Blog {
        BlogBuilder(context, dotComID: nil)
            .isNotHostedAtWPcom()
            .with(url: "https://selfhosted.example.com")
            .with(username: "admin")
            .build()
    }
}
