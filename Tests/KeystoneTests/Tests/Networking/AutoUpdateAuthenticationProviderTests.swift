import Foundation
import Testing
import WordPressAPI
import WordPressCore
import WordPressShared
@testable import WordPress
@testable import WordPressData

@MainActor
struct AutoUpdateAuthenticationProviderTests {
    private let coreDataStack = ContextManager.forTesting()
    private let keychain = TestKeychain()
    private let notificationCenter = NotificationCenter()

    @Test func refreshReturnsTrueWhenNotificationUpdatesAuthBeforeRefreshResumes() async throws {
        let (blogID, site) = try makeDirectSite(password: "old-password")
        let provider = AutoUpdateAuthenticationProvider(
            site: site,
            coreDataStack: coreDataStack,
            keychain: keychain,
            notificationCenter: notificationCenter,
            createPasswordIfNeeded: { [coreDataStack, keychain, notificationCenter] id in
                try await coreDataStack.performAndSave { context in
                    let blog = try context.existingObject(with: id)
                    try blog.setApplicationToken("new-password", using: keychain)
                }
                // Simulate the notification arriving before `refresh()` resumes.
                notificationCenter.post(name: SelfHostedSiteAuthenticator.applicationPasswordUpdated, object: nil)
            }
        )

        let refreshed = await provider.refresh()

        #expect(refreshed)
        #expect(provider.auth() == WpAuthentication(username: "demo", password: "new-password"))
        #expect(try await storedPassword(of: blogID) == "new-password")
    }

    @Test func concurrentRefreshesAllReturnTrueWhenAuthRotates() async throws {
        let (_, site) = try makeDirectSite(password: "old-password")
        let gate = RefreshGate(expectedCallers: 2)
        let provider = AutoUpdateAuthenticationProvider(
            site: site,
            coreDataStack: coreDataStack,
            keychain: keychain,
            notificationCenter: notificationCenter,
            createPasswordIfNeeded: { [coreDataStack, keychain, notificationCenter] id in
                let isLeader = await gate.arrive()
                if isLeader {
                    try await coreDataStack.performAndSave { context in
                        let blog = try context.existingObject(with: id)
                        try blog.setApplicationToken("new-password", using: keychain)
                    }
                    notificationCenter.post(name: SelfHostedSiteAuthenticator.applicationPasswordUpdated, object: nil)
                    await gate.releaseAll()
                } else {
                    await gate.waitForRelease()
                }
            }
        )

        async let first = provider.refresh()
        async let second = provider.refresh()
        let results = await [first, second]

        #expect(results == [true, true])
        #expect(provider.auth() == WpAuthentication(username: "demo", password: "new-password"))
    }

    @Test func refreshReturnsFalseWhenCredentialIsUnchanged() async throws {
        let (_, site) = try makeDirectSite(password: "same-password")
        let provider = AutoUpdateAuthenticationProvider(
            site: site,
            coreDataStack: coreDataStack,
            keychain: keychain,
            notificationCenter: notificationCenter,
            createPasswordIfNeeded: { _ in }
        )

        let refreshed = await provider.refresh()

        #expect(!refreshed)
        #expect(provider.auth() == WpAuthentication(username: "demo", password: "same-password"))
    }

    @Test func refreshReturnsFalseWhenCredentialIsDeleted() async throws {
        let (_, site) = try makeDirectSite(password: "old-password")
        let provider = AutoUpdateAuthenticationProvider(
            site: site,
            coreDataStack: coreDataStack,
            keychain: keychain,
            notificationCenter: notificationCenter,
            createPasswordIfNeeded: { [coreDataStack, keychain] id in
                try await coreDataStack.performAndSave { context in
                    let blog = try context.existingObject(with: id)
                    try blog.deleteApplicationToken(using: keychain)
                }
            }
        )

        let refreshed = await provider.refresh()

        #expect(!refreshed)
        #expect(provider.auth() == .none)
    }

    @Test func refreshReturnsFalseWhenCreatePasswordFails() async throws {
        struct StubError: Error {}

        let (_, site) = try makeDirectSite(password: "old-password")
        let provider = AutoUpdateAuthenticationProvider(
            site: site,
            coreDataStack: coreDataStack,
            keychain: keychain,
            notificationCenter: notificationCenter,
            createPasswordIfNeeded: { _ in throw StubError() }
        )

        let refreshed = await provider.refresh()

        #expect(!refreshed)
        #expect(provider.auth() == WpAuthentication(username: "demo", password: "old-password"))
    }

    // MARK: - Helpers

    private func makeDirectSite(password: String) throws -> (TaggedManagedObjectID<Blog>, WordPressSite) {
        let blog = BlogBuilder(coreDataStack.mainContext, dotComID: nil)
            .with(url: "https://example.test")
            .with(username: "demo")
            .build()
        blog.restApiRootURL = "https://example.test/wp-json/"
        try blog.setApplicationToken(password, using: keychain)
        try coreDataStack.mainContext.save()

        let blogID = TaggedManagedObjectID(blog)
        let site = try WordPressSite(
            blogId: blogID,
            siteURL: URL(string: "https://example.test")!,
            flavor: .selfHosted(
                .init(
                    apiRootURL: .parse(input: "https://example.test/wp-json/"),
                    username: "demo",
                    token: password
                )
            )
        )
        return (blogID, site)
    }

    private func storedPassword(of blogID: TaggedManagedObjectID<Blog>) async throws -> String? {
        await coreDataStack.performQuery { [keychain] context in
            try? context.existingObject(with: blogID).getApplicationToken(using: keychain)
        }
    }
}

/// Synchronizes concurrent `refresh()` callers so all enter `createPasswordIfNeeded` before
/// the leader rotates the stored password.
private actor RefreshGate {
    private let expectedCallers: Int
    private var arrived = 0
    private var leaderWaiter: CheckedContinuation<Void, Never>?
    private var released = false
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    init(expectedCallers: Int) {
        self.expectedCallers = expectedCallers
    }

    func arrive() async -> Bool {
        arrived += 1
        let isLeader = arrived == 1
        if arrived == expectedCallers {
            leaderWaiter?.resume()
            leaderWaiter = nil
        } else if isLeader {
            await withCheckedContinuation { continuation in
                leaderWaiter = continuation
            }
        }
        return isLeader
    }

    func waitForRelease() async {
        guard !released else { return }
        await withCheckedContinuation { continuation in
            releaseWaiters.append(continuation)
        }
    }

    func releaseAll() {
        released = true
        let waiters = releaseWaiters
        releaseWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }
}
