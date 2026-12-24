import Foundation
import Combine
import Testing
import WordPressData
import WordPressAPI
import OHHTTPStubs
import OHHTTPStubsSwift
import os

@testable import WordPress

@Suite(.serialized)
class ApplicationPasswordsRepositoryTests {
    let coreDataStack = ContextManager.forTesting()
    let keychain = TestKeychain()
    let userDefaults = InMemoryUserDefaults()

    /// Stubs registered by this test instance. Other Swift Testing suites run concurrently
    /// and share the process-wide `HTTPStubs` registry, so tests must only remove their own
    /// stubs instead of calling `HTTPStubs.removeAllStubs()`.
    private var stubs: [HTTPStubsDescriptor] = []

    @discardableResult
    private func stub(
        condition: @escaping HTTPStubsTestBlock,
        response: @escaping HTTPStubsResponseBlock
    ) -> HTTPStubsDescriptor {
        let descriptor = OHHTTPStubsSwift.stub(condition: condition, response: response)
        stubs.append(descriptor)
        return descriptor
    }

    private func removeStubs() {
        for descriptor in stubs {
            HTTPStubs.removeStub(descriptor)
        }
        stubs.removeAll()
    }

    func password(of blog: TaggedManagedObjectID<Blog>) async -> String? {
        await coreDataStack.performQuery { [keychain] context in
            try? context.existingObject(with: blog).getApplicationToken(using: keychain)
        }
    }

    @Test
    func simpleSite() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createSimpleSite()

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(
            throws: AutoDiscoveryAttemptFailure.self,
            "Simple site does not support application passwords",
            performing: {
                try await repository.createPasswordIfNeeded(for: blog)
            }
        )
    }

    @Test
    func atomicSite() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite()

        stubApiDiscovery(siteHost: "atomic.com")
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "abcd efgh")
        stubCurrentApplicationPassword(host: "atomic.com")
        stubWPComWpV2GetUser(siteId: 456)

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.createPasswordIfNeeded(for: blog)

        let password = await password(of: blog)
        #expect(password == "abcd efgh")
    }

    @Test
    func atomicSiteWithExistingApplicationPassword() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite(existingApplicationPassword: "existing token")

        let validationMonitor = Monitor()
        let creationMonitor = Monitor()
        stubCurrentApplicationPassword(host: "atomic.com", monitor: validationMonitor)
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token", monitor: creationMonitor)

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.createPasswordIfNeeded(for: blog)

        let password = await password(of: blog)
        #expect(password == "existing token")
        #expect(validationMonitor.numberOfRequests > 0)
        #expect(creationMonitor.numberOfRequests == 0)
    }

    @Test
    func staleRestApiRootUrlIsRediscovered() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite(existingApplicationPassword: "existing token")
        // A WP.com proxy API root saved while the site was a Simple site (CMM-2282).
        try await setRestApiRootURL("https://public-api.wordpress.com/wp-json/?rest_route=/sites/atomic.com", of: blog)

        stubWPComProxyRestNoRoute()
        stubApiDiscovery(siteHost: "atomic.com")
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token")
        stubCurrentApplicationPassword(host: "atomic.com")

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.createPasswordIfNeeded(for: blog)

        let restApiRootURL = await restApiRootURL(of: blog)
        #expect(restApiRootURL == "https://atomic.com/wp-json/")
    }

    @Test
    func matchingRestApiRootUrlSkipsRediscovery() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite(existingApplicationPassword: "existing token")

        let discoveryMonitor = Monitor()
        stubApiDiscovery(siteHost: "atomic.com", monitor: discoveryMonitor)
        stubCurrentApplicationPassword(host: "atomic.com")
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token")

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.createPasswordIfNeeded(for: blog)

        #expect(discoveryMonitor.numberOfRequests == 0)

        let restApiRootURL = await restApiRootURL(of: blog)
        #expect(restApiRootURL == "https://atomic.com/wp-json")
    }

    @Test
    func staleRestApiRootUrlKeptWhenRediscoveryFails() async throws {
        defer { removeStubs() }

        let staleRootURL = "https://public-api.wordpress.com/wp-json/?rest_route=/sites/atomic.com"

        try await signInWPComAccount()
        let blog = try await createAtomicSite(existingApplicationPassword: "existing token")
        try await setRestApiRootURL(staleRootURL, of: blog)

        stubWPComProxyRestNoRoute()
        stubApiDiscoveryFailure(siteHost: "atomic.com")
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token")

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.createPasswordIfNeeded(for: blog)

        let restApiRootURL = await restApiRootURL(of: blog)
        #expect(restApiRootURL == staleRootURL)
    }

    @Test
    func cancelDuringStaleRestApiRootUrlRediscovery() async throws {
        defer { removeStubs() }

        let staleRootURL = "https://public-api.wordpress.com/wp-json/?rest_route=/sites/atomic.com"

        try await signInWPComAccount()
        let blog = try await createAtomicSite(existingApplicationPassword: "existing token")
        try await setRestApiRootURL(staleRootURL, of: blog)

        // Discovery that can never succeed: a slow homepage and a 404 API root. Without this,
        // discovery may still succeed after cancellation and `WordPressLoginClient.details`
        // itself reports the cancellation, hiding the fallback path under test.
        let discoveryMonitor = Monitor(delay: 0.5)
        stubWPComProxyRestNoRoute()
        stub(condition: isHost("atomic.com") && isPath("/")) { _ in
            discoveryMonitor.requestReceived()

            let response = HTTPStubsResponse(
                data: "<html>homepage</html>".data(using: .utf8)!,
                statusCode: 200,
                headers: ["Link": "<https://atomic.com/wp-json/>; rel=\"https://api.w.org/\""]
            )
            response.responseTime = 0.5
            return response
        }
        stub(condition: isHost("atomic.com") && isPath("/wp-json")) { _ in
            HTTPStubsResponse(data: "<html>page not found</html>".data(using: .utf8)!, statusCode: 404, headers: nil)
        }
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token")

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        let task = Task {
            try await repository.createPasswordIfNeeded(for: blog)
        }

        await discoveryMonitor.hasReceivedRequest()
        task.cancel()

        let result = await task.result
        #expect(result.isCancellationError())

        let restApiRootURL = await restApiRootURL(of: blog)
        #expect(restApiRootURL == staleRootURL)
    }

    @Test
    func selfHostedSite() async throws {
        defer { removeStubs() }

        let uuid = UUID().uuidString.lowercased()
        let host = "\(uuid).example.com"
        let blog = try await createSelfHostedSite(host: host)

        stubApiDiscovery(siteHost: host)
        stubSelfHostedSiteWpV2GetUser()
        stubSelfHostedSiteCreateApplicationPassword(host: host, password: uuid)
        stubCurrentApplicationPassword(host: host)

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.createPasswordIfNeeded(for: blog)

        let password = await password(of: blog)
        #expect(password == uuid)
    }

    @Test
    func selfHostedSiteWithInaccessibleRestApi() async throws {
        defer { removeStubs() }

        let host = "2.example.com"
        let blog = try await createSelfHostedSite(host: host)

        stubApiDiscovery(siteHost: host)

        stub(condition: isHost(host) && isPath("/wp-login.php")) { _ in
            HTTPStubsResponse(data: "<html>Logged in</html>".data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(
            condition: isHost(host) && isPath("/wp-admin/admin-ajax.php")
                && containsQueryParams(["action": "rest-nonce"])
        ) { _ in
            HTTPStubsResponse(data: "<html>not allowed</html>".data(using: .utf8)!, statusCode: 400, headers: nil)
        }
        stub(condition: isHost(host) && isPath("/wp-admin/post-new.php")) { _ in
            HTTPStubsResponse(data: "<html>not allowed</html>".data(using: .utf8)!, statusCode: 400, headers: nil)
        }
        stub(condition: isHost(host) && isPath("/wp-json/wp/v2/users/me")) { _ in
            let json =
                #"{"code":"rest_not_logged_in","message":"You are not currently logged in.","data":{"status":401}}"#
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 401, headers: nil)
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )

        await #expect(throws: ApplicationPasswordRepositoryError.restApiInaccessible) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
    }

    @Test("A Jetpack-connected site whose server blocks the Authorization header keeps using the WP.com proxy")
    func blockedAuthorizationHeaderOnJetpackSite() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite()

        let creationMonitor = Monitor()
        let revocationMonitor = Monitor()
        let probeMonitor = Monitor()
        stubApiDiscovery(siteHost: "atomic.com")
        stubJetpackProxyCreateApplicationPassword(
            siteId: 456,
            password: "new token",
            monitor: creationMonitor,
            revocationMonitor: revocationMonitor
        )
        stubWPComWpV2GetUser(siteId: 456)
        stubCurrentApplicationPasswordNotLoggedIn(host: "atomic.com")
        stub(condition: isHost("atomic.com") && isPath("/wp-json/wp/v2/users/me")) { _ in
            probeMonitor.requestReceived()
            return Self.notLoggedInResponse()
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }

        #expect(creationMonitor.numberOfRequests == 1)
        #expect(revocationMonitor.numberOfRequests == 1)
        #expect(probeMonitor.numberOfRequests == 0)
        #expect(await password(of: blog) == nil)

        // The repository probes without creating another password on a site it knows is blocked.
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }

        #expect(creationMonitor.numberOfRequests == 1)
        #expect(probeMonitor.numberOfRequests == 1)

        // A new repository instance (simulating an app relaunch) still remembers the site is blocked.
        let relaunched = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await relaunched.createPasswordIfNeeded(for: blog)
        }

        #expect(creationMonitor.numberOfRequests == 1)
        #expect(probeMonitor.numberOfRequests == 2)
    }

    @Test(
        "The zero-creation probe clears the blocked flag once the Authorization header reaches WordPress",
        arguments: ["invalid_username", "invalid_email", "incorrect_password"]
    )
    func probeClearsBlockedFlagWhenHeaderReachesWordPress(errorCode: String) async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite()

        let isHeaderBlocked = OSAllocatedUnfairLock(initialState: true)
        let creationMonitor = Monitor()
        let probeCredentials = OSAllocatedUnfairLock(initialState: [String]())

        stubApiDiscovery(siteHost: "atomic.com")
        stubWPComWpV2GetUser(siteId: 456)
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "working token", monitor: creationMonitor)
        stubCurrentApplicationPassword(host: "atomic.com")
        stub(
            condition: { request in
                isHeaderBlocked.withLock { $0 } && request.url?.host == "atomic.com"
                    && request.url?.path == "/wp-json/wp/v2/users/me/application-passwords/introspect"
            },
            response: { _ in Self.notLoggedInResponse() }
        )
        stub(condition: isHost("atomic.com") && isPath("/wp-json/wp/v2/users/me")) { request in
            if let auth = request.value(forHTTPHeaderField: "Authorization") {
                probeCredentials.withLock { $0.append(auth) }
            }
            if isHeaderBlocked.withLock({ $0 }) {
                return Self.notLoggedInResponse()
            }
            let json = #"{"code":"\#(errorCode)","message":"Invalid credentials.","data":{"status":401}}"#
            return HTTPStubsResponse(
                data: json.data(using: .utf8)!,
                statusCode: 401,
                headers: ["Content-Type": "application/json"]
            )
        }

        let notificationCenter = NotificationCenter()
        let changeCount = OSAllocatedUnfairLock(initialState: 0)
        let observer = notificationCenter.addObserver(
            forName: ApplicationPasswordRepository.authorizationHeaderBlockedChanged,
            object: nil,
            queue: nil
        ) { _ in
            changeCount.withLock { $0 += 1 }
        }
        defer { notificationCenter.removeObserver(observer) }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults,
            notificationCenter: notificationCenter
        )
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(creationMonitor.numberOfRequests == 1)

        // Simulate the hosting provider allowing the Authorization header, then relaunching.
        isHeaderBlocked.withLock { $0 = false }
        let relaunched = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults,
            notificationCenter: notificationCenter
        )
        try await relaunched.createPasswordIfNeeded(for: blog)

        #expect(creationMonitor.numberOfRequests == 2)
        #expect(await password(of: blog) == "working token")
        let isBlocked = await coreDataStack.performQuery { [userDefaults] context in
            guard let blog = try? context.existingObject(with: blog) else { return true }
            return ApplicationPasswordRepository.isAuthorizationHeaderBlocked(for: blog, userDefaults: userDefaults)
        }
        #expect(!isBlocked)

        // Verify the probe sent synthetic Basic credentials rather than the real user's login.
        let sentAuth = try #require(probeCredentials.withLock { $0.first })
        #expect(sentAuth.hasPrefix("Basic "))
        let decoded = Data(base64Encoded: String(sentAuth.dropFirst("Basic ".count)))
            .flatMap { String(data: $0, encoding: .utf8) }
        #expect(decoded?.hasPrefix("wordpress-app-header-check-") == true)

        await Task.yield()
        #expect(changeCount.withLock { $0 } >= 1)
    }

    @Test(
        "An inconclusive probe response keeps the blocked flag without creating a password",
        arguments: [
            (500, "application/json", #"{"code":"internal_error","message":"Server error"}"#),
            (401, "text/html", "<html><body>Unauthorized</body></html>"),
            (
                401, "application/json",
                #"{"code":"application_passwords_disabled","message":"Disabled.","data":{"status":401}}"#
            )
        ]
    )
    func inconclusiveProbeKeepsBlockedFlag(statusCode: Int32, contentType: String, body: String) async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite()

        let creationMonitor = Monitor()
        stubApiDiscovery(siteHost: "atomic.com")
        stubWPComWpV2GetUser(siteId: 456)
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token", monitor: creationMonitor)
        stubCurrentApplicationPasswordNotLoggedIn(host: "atomic.com")
        stub(condition: isHost("atomic.com") && isPath("/wp-json/wp/v2/users/me")) { _ in
            HTTPStubsResponse(
                data: body.data(using: .utf8)!,
                statusCode: statusCode,
                headers: ["Content-Type": contentType]
            )
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(creationMonitor.numberOfRequests == 1)

        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(creationMonitor.numberOfRequests == 1)
    }

    @Test("A cross-origin REST API root keeps the blocked flag without probing across origins")
    func crossOriginRestApiRootDoesNotClearBlockedFlag() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite()

        let creationMonitor = Monitor()
        stubApiDiscovery(siteHost: "atomic.com")
        stubWPComWpV2GetUser(siteId: 456)
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token", monitor: creationMonitor)
        stubCurrentApplicationPasswordNotLoggedIn(host: "atomic.com")

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(creationMonitor.numberOfRequests == 1)

        // Point the stored root at a different origin while discovery fails, forcing fallback to the
        // cross-origin root. Even if that origin answered invalid_username, the probe must stay blocked.
        try await setRestApiRootURL("https://other-origin.example/wp-json/", of: blog)
        stubApiDiscoveryFailure(siteHost: "atomic.com")
        stub(condition: isHost("other-origin.example")) { _ in
            Issue.record("The probe should not trust or contact a cross-origin API root")
            let json = #"{"code":"invalid_username","message":"Unknown username.","data":{"status":401}}"#
            return HTTPStubsResponse(
                data: json.data(using: .utf8)!,
                statusCode: 401,
                headers: ["Content-Type": "application/json"]
            )
        }

        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(creationMonitor.numberOfRequests == 1)
    }

    @Test("The blocked callback fires once on transition to blocked and not on repeated blocked calls")
    func blockedHandlerFiresOncePerTransition() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite()

        stubApiDiscovery(siteHost: "atomic.com")
        stubWPComWpV2GetUser(siteId: 456)
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token")
        stubCurrentApplicationPasswordNotLoggedIn(host: "atomic.com")
        stub(condition: isHost("atomic.com") && isPath("/wp-json/wp/v2/users/me")) { _ in
            Self.notLoggedInResponse()
        }

        let flaggedBlogs = OSAllocatedUnfairLock(initialState: [TaggedManagedObjectID<Blog>]())
        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults,
            onAuthorizationHeaderBlocked: { blogID in
                flaggedBlogs.withLock { $0.append(blogID) }
            }
        )

        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(flaggedBlogs.withLock { $0 } == [blog])

        let isBlocked = await coreDataStack.performQuery { [userDefaults] context in
            guard let blog = try? context.existingObject(with: blog) else { return false }
            return ApplicationPasswordRepository.isAuthorizationHeaderBlocked(for: blog, userDefaults: userDefaults)
        }
        #expect(isBlocked)

        // Repeated calls while still blocked do not fire the handler again.
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(flaggedBlogs.withLock { $0 } == [blog])
    }

    @Test("The blocked flag matches normalized site URLs across relaunches without affecting other sites")
    func blockedAuthorizationHeaderNormalizationAndIsolation() async throws {
        defer { removeStubs() }

        let blockedBlog = try await coreDataStack.performAndSave { context in
            let blog = Blog(context: context)
            blog.url = "https://Blocked.Example.com:443/subsite/"
            blog.xmlrpc = "https://blocked.example.com/subsite/xmlrpc.php"
            blog.restApiRootURL = "https://blocked.example.com/subsite/wp-json/"
            blog.username = "demo"
            blog.password = "pass"
            return TaggedManagedObjectID(blog)
        }

        let blockedCreationMonitor = Monitor()
        stub(condition: isHost("blocked.example.com") && isPath("/subsite/wp-login.php")) { _ in
            HTTPStubsResponse(data: "<html>Logged in</html>".data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(
            condition: isHost("blocked.example.com") && isPath("/subsite/wp-admin/admin-ajax.php")
                && containsQueryParams(["action": "rest-nonce"])
        ) { _ in
            HTTPStubsResponse(data: "abcd".data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(condition: isHost("blocked.example.com") && isPath("/subsite/wp-json/wp/v2/users/me")) { request in
            if request.value(forHTTPHeaderField: "Authorization") != nil {
                return Self.notLoggedInResponse()
            }
            return HTTPStubsResponse(
                data: #"{"id":1,"username":"demo"}"#.data(using: .utf8)!,
                statusCode: 200,
                headers: nil
            )
        }
        stub(
            condition: isHost("blocked.example.com")
                && isPath("/subsite/wp-json/wp/v2/users/me/application-passwords")
        ) { _ in
            blockedCreationMonitor.requestReceived()
            let json = """
                {
                    "uuid": "56cadaa8-e810-4752-abf9-cc39e120ea97",
                    "app_id": "",
                    "name": "Test",
                    "password": "temp token"
                }
                """
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(
            condition: isHost("blocked.example.com")
                && isPath("/subsite/wp-json/wp/v2/users/me/application-passwords/introspect")
        ) { _ in
            Self.notLoggedInResponse()
        }
        stub(
            condition: isHost("blocked.example.com") && isMethodDELETE()
                && isPath(
                    "/subsite/wp-json/wp/v2/users/me/application-passwords/56cadaa8-e810-4752-abf9-cc39e120ea97"
                )
        ) { _ in
            HTTPStubsResponse(data: #"{"deleted":true}"#.data(using: .utf8)!, statusCode: 200, headers: nil)
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blockedBlog)
        }
        #expect(blockedCreationMonitor.numberOfRequests == 1)

        // Same site represented with lowercase host, no explicit default port, and no trailing slash.
        let sameSiteBlog = try await coreDataStack.performAndSave { context in
            let blog = Blog(context: context)
            blog.url = "https://blocked.example.com/subsite"
            blog.xmlrpc = "https://blocked.example.com/subsite/xmlrpc.php"
            blog.restApiRootURL = "https://blocked.example.com/subsite/wp-json/"
            blog.username = "demo"
            blog.password = "pass"
            return TaggedManagedObjectID(blog)
        }

        let relaunched = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await relaunched.createPasswordIfNeeded(for: sameSiteBlog)
        }
        #expect(blockedCreationMonitor.numberOfRequests == 1)

        // A sibling subdirectory on the same host has its own flag entry and is not blocked.
        let siblingBlog = try await coreDataStack.performAndSave { context in
            let blog = Blog(context: context)
            blog.url = "https://blocked.example.com/other"
            blog.xmlrpc = "https://blocked.example.com/other/xmlrpc.php"
            blog.restApiRootURL = "https://blocked.example.com/other/wp-json/"
            blog.username = "demo"
            blog.password = "pass"
            return TaggedManagedObjectID(blog)
        }
        stub(condition: isHost("blocked.example.com") && isPath("/other/wp-login.php")) { _ in
            HTTPStubsResponse(data: "<html>Logged in</html>".data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(
            condition: isHost("blocked.example.com") && isPath("/other/wp-admin/admin-ajax.php")
                && containsQueryParams(["action": "rest-nonce"])
        ) { _ in
            HTTPStubsResponse(data: "abcd".data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(condition: isHost("blocked.example.com") && isPath("/other/wp-json/wp/v2/users/me")) { _ in
            HTTPStubsResponse(data: #"{"id":1,"username":"demo"}"#.data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(
            condition: isHost("blocked.example.com")
                && isPath("/other/wp-json/wp/v2/users/me/application-passwords")
        ) { _ in
            let json = """
                {
                    "uuid": "79f1b6cb-0a84-4e33-a530-4f7c14830445",
                    "app_id": "",
                    "name": "Test",
                    "password": "other token"
                }
                """
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(
            condition: isHost("blocked.example.com")
                && isPath("/other/wp-json/wp/v2/users/me/application-passwords/introspect")
        ) { _ in
            let json = """
                {
                    "uuid": "79f1b6cb-0a84-4e33-a530-4f7c14830445",
                    "app_id": "",
                    "name": "Test",
                    "created": "2025-07-15T22:14:13",
                    "last_used": "2025-07-25T02:43:58",
                    "last_ip": "127.0.0.1",
                    "_links": {}
                }
                """
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 200, headers: nil)
        }

        try await relaunched.createPasswordIfNeeded(for: siblingBlog)
        #expect(await password(of: siblingBlog) == "other token")
    }

    @Test("Saving a verified application password clears the persisted blocked flag")
    func savingVerifiedPasswordClearsPersistedBlockedFlag() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite()

        let isHeaderBlocked = OSAllocatedUnfairLock(initialState: true)
        let creationMonitor = Monitor()
        stubApiDiscovery(siteHost: "atomic.com")
        stubWPComWpV2GetUser(siteId: 456)
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token", monitor: creationMonitor)
        stubCurrentApplicationPassword(host: "atomic.com")
        stub(
            condition: { request in
                isHeaderBlocked.withLock { $0 } && request.url?.host == "atomic.com"
                    && request.url?.path == "/wp-json/wp/v2/users/me/application-passwords/introspect"
            },
            response: { _ in Self.notLoggedInResponse() }
        )

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(creationMonitor.numberOfRequests == 1)

        // Simulate interactive sign-in storing a working password after the host is fixed.
        isHeaderBlocked.withLock { $0 = false }
        try await coreDataStack.performAndSave { [keychain] context in
            let blog = try context.existingObject(with: blog)
            try blog.setApplicationToken("interactive token", using: keychain)
        }

        let relaunched = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await relaunched.saveApplicationPassword(of: blog)

        // Clear the stored tokens so `createPasswordIfNeeded` must create a new password, proving
        // the persisted blocked flag was removed rather than bypassed by an existing token.
        try await coreDataStack.performAndSave { [keychain] context in
            try context.existingObject(with: blog).deleteApplicationToken(using: keychain)
        }
        let freshKeychain = TestKeychain()
        let afterClear = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: freshKeychain,
            userDefaults: userDefaults
        )
        try await afterClear.createPasswordIfNeeded(for: blog)

        #expect(creationMonitor.numberOfRequests == 2)
    }

    @Test("A self-hosted site whose server blocks the Authorization header gets the new password revoked")
    func blockedAuthorizationHeaderOnSelfHostedSite() async throws {
        defer { removeStubs() }

        let uuid = UUID().uuidString.lowercased()
        let host = "\(uuid).example.com"
        let blog = try await createSelfHostedSite(host: host)

        let revocationMonitor = Monitor()
        stubApiDiscovery(siteHost: host)
        stubSelfHostedSiteWpV2GetUser()
        stubSelfHostedSiteCreateApplicationPassword(host: host, password: uuid)
        stubCurrentApplicationPasswordNotLoggedIn(host: host)
        stub(
            condition: isHost(host) && isMethodDELETE()
                && isPath("/wp-json/wp/v2/users/me/application-passwords/56cadaa8-e810-4752-abf9-cc39e120ea97")
        ) { _ in
            revocationMonitor.requestReceived()
            return HTTPStubsResponse(data: #"{"deleted":true}"#.data(using: .utf8)!, statusCode: 200, headers: nil)
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }

        #expect(revocationMonitor.numberOfRequests == 1)
        #expect(await password(of: blog) == nil)
    }

    @Test("A stored password rejected while the Authorization header is blocked is used again afterwards")
    func storedPasswordSurvivesBlockedAuthorizationHeader() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite(existingApplicationPassword: "existing token")

        let isHeaderBlocked = OSAllocatedUnfairLock(initialState: false)
        let creationMonitor = Monitor()
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token", monitor: creationMonitor)
        stubCurrentApplicationPassword(host: "atomic.com")
        stub(
            condition: { request in
                isHeaderBlocked.withLock { $0 } && request.url?.host == "atomic.com"
                    && request.url?.path == "/wp-json/wp/v2/users/me/application-passwords/introspect"
            },
            response: { _ in Self.notLoggedInResponse() }
        )

        // Copies the site's password to the repository's store.
        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.createPasswordIfNeeded(for: blog)

        // Only the repository's store has the password now, like a site that was removed and added again.
        try await coreDataStack.performAndSave { [keychain] context in
            try context.existingObject(with: blog).deleteApplicationToken(using: keychain)
        }

        isHeaderBlocked.withLock { $0 = true }
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(creationMonitor.numberOfRequests == 1)

        isHeaderBlocked.withLock { $0 = false }
        try await repository.createPasswordIfNeeded(for: blog)

        #expect(await password(of: blog) == "existing token")
        #expect(creationMonitor.numberOfRequests == 1)
    }

    @Test("A Jetpack-connected site with an assigned password goes back to the WP.com proxy when the header is blocked")
    func jetpackSiteWithRejectedTokenFallsBackToProxy() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let blog = try await createAtomicSite(existingApplicationPassword: "unusable token")
        stubApiDiscovery(siteHost: "atomic.com")
        stubJetpackProxyCreateApplicationPassword(siteId: 456, password: "new token")
        stubCurrentApplicationPasswordNotLoggedIn(host: "atomic.com")

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.authorizationHeaderBlocked) {
            try await repository.createPasswordIfNeeded(for: blog)
        }

        let transport = try await coreDataStack.performQuery { [keychain] context in
            try WordPressSite(blog: context.existingObject(with: blog), keychain: keychain).transport
        }
        #expect(await password(of: blog) == nil)
        #expect(transport == .dotComProxy(siteId: 456, oAuthToken: "token"))
    }

    @Test
    func concurrentCalls() async throws {
        defer { removeStubs() }

        let host = "3.example.com"
        let blog = try await createSelfHostedSite(host: host)

        let monitor = Monitor(delay: 0.1)
        stubApiDiscovery(siteHost: host)
        stubSelfHostedSiteWpV2GetUser()
        stubSelfHostedSiteCreateApplicationPassword(host: host, password: "1234 5678", monitor: monitor)
        stubCurrentApplicationPassword(host: host)

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )

        await withThrowingTaskGroup(of: Void.self) { group in
            for index in 1...5 {
                group.addTask {
                    try await Task.sleep(for: .milliseconds(10))

                    do {
                        try await repository.createPasswordIfNeeded(for: blog)
                    } catch {
                        Issue.record("Task \(index) receives an unexpected error: \(error)")
                    }
                }
            }
        }

        #expect(monitor.numberOfRequests == 1)

        let password = await password(of: blog)
        #expect(password == "1234 5678")
    }

    @Test
    func cancel() async throws {
        defer { removeStubs() }

        let uuid = UUID().uuidString.lowercased()
        let host = "\(uuid).example.com"
        let blog = try await createSelfHostedSite(host: host)

        let monitor = Monitor(delay: 0.1)
        stubApiDiscovery(siteHost: host)
        stubSelfHostedSiteWpV2GetUser()
        stubSelfHostedSiteCreateApplicationPassword(host: host, password: uuid, monitor: monitor)
        stubCurrentApplicationPassword(host: host)

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        let task = Task {
            try await repository.createPasswordIfNeeded(for: blog)
        }

        try await Task.sleep(for: .milliseconds(50))
        task.cancel()

        let result = await task.result
        #expect(result.isCancellationError())

        let password = await password(of: blog)
        #expect(password == nil)
    }

    @Test
    func cancelFirstCall() async throws {
        defer { removeStubs() }

        let uuid = UUID().uuidString.lowercased()
        let host = "\(uuid).example.com"
        let blog = try await createSelfHostedSite(host: host)

        let monitor = Monitor(delay: 0.5)
        stubApiDiscovery(siteHost: host)
        stubSelfHostedSiteWpV2GetUser()
        stubSelfHostedSiteCreateApplicationPassword(host: host, password: uuid, monitor: monitor)
        stubCurrentApplicationPassword(host: host)

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )

        let first = Task { try await repository.createPasswordIfNeeded(for: blog) }
        await monitor.hasReceivedRequest()

        let second = Task { try await repository.createPasswordIfNeeded(for: blog) }

        first.cancel()

        let firstResult = await first.result
        let secondResult = await second.result

        #expect(firstResult.isCancellationError())
        #expect(secondResult.isSuccess())

        #expect(monitor.numberOfRequests == 2)

        let password = await password(of: blog)
        #expect(password == uuid)
    }

    @Test(arguments: [1, 2, 3, 4])
    func cancelConcurrentCall(nthTaskToBeCancelled: Int) async throws {
        defer { removeStubs() }

        let uuid = UUID().uuidString.lowercased()
        let host = "\(uuid).example.com"
        let blog = try await createSelfHostedSite(host: host)

        let monitor = Monitor(delay: 0.5)
        stubApiDiscovery(siteHost: host)
        stubSelfHostedSiteWpV2GetUser()
        stubSelfHostedSiteCreateApplicationPassword(host: host, password: uuid, monitor: monitor)
        stubCurrentApplicationPassword(host: host)

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )

        let numberOfTasks = 5
        var tasks: [Task<Void, Error>] = []
        // Start a few tasks and ensure they all have started at the end of the for-loop
        for _ in 0..<numberOfTasks {
            let started = CurrentValueSubject<_, Never>(false)
            let task = Task {
                started.value = true
                try await repository.createPasswordIfNeeded(for: blog)
            }
            tasks.append(task)

            _ = await started.values.first(where: { $0 })
            try await Task.sleep(for: .milliseconds(10))
        }

        _ = await monitor.hasReceivedRequest()

        tasks[nthTaskToBeCancelled].cancel()

        for (index, task) in tasks.enumerated() {
            let result = await task.result
            if index == nthTaskToBeCancelled {
                #expect(result.isCancellationError())
            } else {
                #expect(result.isSuccess())
            }
        }

        // If the first call is cancelled, then another password creation attempt should be made by one of the
        // waiting callers. And the rest of the callers should wait on the second attempt.
        if nthTaskToBeCancelled == 0 {
            #expect(monitor.numberOfRequests == 2)
        } else {
            #expect(monitor.numberOfRequests == 1)
        }

        let password = await password(of: blog)
        #expect(password == uuid)
    }

    @Test
    func insecureSiteDoesNotTransmitCredentials() async throws {
        defer { HTTPStubs.removeAllStubs() }

        let host = "insecure.example.com"
        stub(condition: isHost(host)) { _ in
            Issue.record("No request should be sent to an insecure site")
            return HTTPStubsResponse(error: URLError(.notConnectedToInternet))
        }

        let blog = try await coreDataStack.performAndSave { context in
            let blog = Blog(context: context)
            blog.url = "http://\(host)"
            blog.xmlrpc = "http://\(host)/xmlrpc.php"
            blog.username = "demo"
            blog.password = "pass"
            return TaggedManagedObjectID(blog)
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.insecureConnection) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
    }

    @Test("A stale HTTP root is repaired before credentials are sent", arguments: [true, false])
    @MainActor
    func staleInsecureRestApiRootIsRediscovered(hasStoredPassword: Bool) async throws {
        defer { removeStubs() }

        let newHost = "new-domain.example"
        let oldHost = "old-domain.example"
        let oldRequests = Monitor()
        let discovery = Monitor()
        stub(condition: isHost(oldHost)) { _ in
            oldRequests.requestReceived()
            return HTTPStubsResponse(error: URLError(.cannotFindHost))
        }
        stubApiDiscovery(siteHost: newHost, monitor: discovery)
        stubCurrentApplicationPassword(host: newHost)
        stub(condition: isHost(newHost) && isScheme("http")) { _ in
            Issue.record("No request should use HTTP")
            return HTTPStubsResponse(error: URLError(.notConnectedToInternet))
        }

        let blog = try await coreDataStack.performAndSave { [keychain] context in
            let blog = Blog(context: context)
            blog.url = "https://\(newHost)"
            blog.xmlrpc = "https://\(newHost)/xmlrpc.php"
            blog.restApiRootURL = "https://\(newHost)/wp-json/"
            blog.username = "demo"
            try blog.setApplicationToken("valid token", using: keychain)
            return TaggedManagedObjectID(blog)
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        if hasStoredPassword {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(discovery.numberOfRequests == 0)
        try await setRestApiRootURL("http://\(oldHost)/wp-json/", of: blog)
        try await repository.createPasswordIfNeeded(for: blog)

        #expect(discovery.numberOfRequests > 0)
        #expect(oldRequests.numberOfRequests == 0)
        #expect(await restApiRootURL(of: blog) == "https://\(newHost)/wp-json/")
        #expect(await password(of: blog) == "valid token")
    }

    @Test("A connected site's domain move retains its stored password")
    @MainActor
    func connectedSiteDomainMoveRediscoversInsecureRoot() async throws {
        defer { removeStubs() }

        try await signInWPComAccount()
        let oldHost = "old-connected.example"
        let newHost = "new-connected.example"
        let blog = try await coreDataStack.performAndSave { [keychain] context in
            let account = try #require(try WPAccount.lookupDefaultWordPressComAccount(in: context))
            let blog = try BlogBuilder(context, dotComID: 456)
                .with(url: "http://\(oldHost)")
                .withAccount(id: account.objectID)
                .build()
            blog.username = "demo"
            blog.restApiRootURL = "http://\(oldHost)/wp-json/"
            try blog.setApplicationToken("valid token", using: keychain)
            return TaggedManagedObjectID(blog)
        }

        // Seed the persisted entry as an older app could, before the domain move.
        stubCurrentApplicationPassword(host: oldHost)
        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.saveApplicationPassword(of: blog)

        let oldRequests = Monitor()
        let discovery = Monitor()
        stub(condition: isHost(oldHost)) { _ in
            oldRequests.requestReceived()
            return HTTPStubsResponse(error: URLError(.cannotFindHost))
        }
        stubApiDiscovery(siteHost: newHost, monitor: discovery)
        stubCurrentApplicationPassword(host: newHost)
        // BlogService updates the site URL without clearing the stored REST root.
        try await coreDataStack.performAndSave { context in
            let blog = try context.existingObject(with: blog)
            blog.url = "https://\(newHost)"
        }
        #expect(await password(of: blog) == nil)
        try await repository.createPasswordIfNeeded(for: blog)

        #expect(discovery.numberOfRequests > 0)
        #expect(oldRequests.numberOfRequests == 0)
        #expect(await restApiRootURL(of: blog) == "https://\(newHost)/wp-json/")
        #expect(await password(of: blog) == "valid token")
    }

    @Test("Failed rediscovery cannot send credentials to an HTTP fallback", arguments: [true, false])
    @MainActor
    func failedRediscoveryRejectsInsecureFallback(hasStoredPassword: Bool) async throws {
        defer { removeStubs() }

        let host = "failed-rediscovery.example"
        let oldHost = "insecure-fallback.example"
        let staleRoot = "http://\(oldHost)/wp-json/"
        let blog = try await coreDataStack.performAndSave { [keychain] context in
            let blog = Blog(context: context)
            blog.url = "https://\(host)"
            blog.xmlrpc = "https://\(host)/xmlrpc.php"
            blog.restApiRootURL = "https://\(host)/wp-json/"
            blog.username = "demo"
            try blog.setApplicationToken("valid token", using: keychain)
            return TaggedManagedObjectID(blog)
        }
        stubCurrentApplicationPassword(host: host)
        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        if hasStoredPassword {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        try await setRestApiRootURL(staleRoot, of: blog)

        let discovery = Monitor()
        stub(condition: isHost(host)) { request in
            discovery.requestReceived()
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            return HTTPStubsResponse(error: URLError(.notConnectedToInternet))
        }
        stub(condition: isHost(oldHost)) { _ in
            Issue.record("No request should reach the insecure fallback")
            return HTTPStubsResponse(error: URLError(.notConnectedToInternet))
        }

        await #expect(throws: ApplicationPasswordRepositoryError.insecureConnection) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
        #expect(discovery.numberOfRequests > 0)
        #expect(await restApiRootURL(of: blog) == staleRoot)
        #expect(await password(of: blog) == "valid token")
    }

    @Test
    @MainActor
    func insecureRestApiRootOnSameHostDoesNotTransmitCredentials() async throws {
        defer { removeStubs() }

        let host = "insecure-same-host.example"
        stub(condition: isHost(host)) { _ in
            Issue.record("A matching insecure root must be rejected before any request")
            return HTTPStubsResponse(error: URLError(.notConnectedToInternet))
        }
        let blog = try await coreDataStack.performAndSave { [keychain] context in
            let blog = Blog(context: context)
            blog.url = "https://\(host)"
            blog.xmlrpc = "https://\(host)/xmlrpc.php"
            blog.restApiRootURL = "http://\(host)/wp-json/"
            blog.username = "demo"
            try blog.setApplicationToken("valid token", using: keychain)
            return TaggedManagedObjectID(blog)
        }
        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.insecureConnection) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
    }

    @Test("Consented HTTP sign-in can verify and save its password")
    @MainActor
    func consentedHTTPPasswordIsSaved() async throws {
        defer { removeStubs() }

        let host = "consented-http.example"
        let requests = Monitor()
        stubCurrentApplicationPassword(host: host, monitor: requests)
        let credentials = WpApiApplicationPasswordDetails(
            siteUrl: "http://\(host)",
            userLogin: "demo",
            password: "valid token"
        )
        let apiRoot = try ParsedUrl.parse(input: "http://\(host)/wp-json/")

        // These are the sign-in steps after the user has consented and authorized the app.
        try await SelfHostedSiteAuthenticator().verifyIssuedApplicationPassword(credentials, apiRootUrl: apiRoot)
        let blog = try await Blog.createRestApiBlog(
            with: credentials,
            restApiRootURL: apiRoot.asURL(),
            xmlrpcEndpointURL: URL(string: "http://\(host)/xmlrpc.php")!,
            blogID: nil,
            in: coreDataStack,
            using: keychain
        )
        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.saveApplicationPassword(of: blog)
        #expect(requests.numberOfRequests == 2)
        #expect(await password(of: blog) == credentials.password)

        // A new repository reads the saved entry without another credential-bearing request.
        let restored = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await restored.saveApplicationPassword(of: blog)
        #expect(requests.numberOfRequests == 2)
        await #expect(throws: ApplicationPasswordRepositoryError.insecureConnection) {
            try await restored.createPasswordIfNeeded(for: blog)
        }
        #expect(requests.numberOfRequests == 2)
    }

    @Test
    func insecureXMLRPCDerivedDestinationDoesNotTransmitCredentials() async throws {
        defer { HTTPStubs.removeAllStubs() }

        // The site URL is https, so validation proceeds through an unauthenticated discovery over
        // https. But login_url and admin_url fall back to the http xmlrpc endpoint, so self-hosted
        // password creation is rejected before any credential-bearing request reaches the insecure
        // host.
        let secureHost = "secure-site.example.com"
        let insecureHost = "insecure-xmlrpc.example.com"
        stubApiDiscovery(siteHost: secureHost)
        stub(condition: isHost(insecureHost)) { _ in
            Issue.record("No request should be sent to an xmlrpc-derived insecure destination")
            return HTTPStubsResponse(error: URLError(.notConnectedToInternet))
        }

        let blog = try await coreDataStack.performAndSave { context in
            let blog = Blog(context: context)
            blog.url = "https://\(secureHost)"
            blog.xmlrpc = "http://\(insecureHost)/xmlrpc.php"
            blog.username = "demo"
            blog.password = "pass"
            return TaggedManagedObjectID(blog)
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.insecureConnection) {
            try await repository.createPasswordIfNeeded(for: blog)
        }
    }

    @Test
    func httpsSiteWithInsecureXMLRPCCreatesPassword() async throws {
        defer { HTTPStubs.removeAllStubs() }

        // Only the persisted `xmlrpc` string is http, as an older app version could save it for an
        // https site (GHSA-qxpr-7v78-mh5g). The discovered REST root, login_url, and admin_url are
        // https, so no credential leaves over http and creation must not be refused.
        let host = "https-site-http-xmlrpc.example.com"
        let blog = try await coreDataStack.performAndSave { context in
            let blog = Blog(context: context)
            blog.url = "https://\(host)"
            blog.xmlrpc = "http://\(host)/xmlrpc.php"
            blog.setValue("https://\(host)/wp-login.php", forOption: "login_url")
            blog.setValue("https://\(host)/wp-admin/", forOption: "admin_url")
            blog.username = "demo"
            blog.password = "pass"
            return TaggedManagedObjectID(blog)
        }

        stubApiDiscovery(siteHost: host)
        stubSelfHostedSiteWpV2GetUser()
        stubSelfHostedSiteCreateApplicationPassword(host: host, password: "abcd efgh")
        // Added last so it is checked first.
        stub(condition: isHost(host) && isScheme("http")) { _ in
            Issue.record("No request should be sent over http")
            return HTTPStubsResponse(error: URLError(.notConnectedToInternet))
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.createPasswordIfNeeded(for: blog)

        let password = await password(of: blog)
        #expect(password == "abcd efgh")
    }

    @Test
    func validTokenValidatesOverHttpsDespiteInsecureXMLRPC() async throws {
        defer { HTTPStubs.removeAllStubs() }

        // A valid stored token validates over the https site URL and REST root. The http
        // xmlrpc-derived login/admin/wp-json urls are only needed to create a password, so an
        // existing token must not be blocked by them, and creation must not be attempted.
        let secureHost = "valid-token.example.com"
        let insecureHost = "insecure-xmlrpc.example.com"
        stubCurrentApplicationPassword(host: secureHost)
        stub(condition: isHost(insecureHost)) { _ in
            Issue.record("No request should reach the insecure xmlrpc-derived host")
            return HTTPStubsResponse(error: URLError(.notConnectedToInternet))
        }

        let blog = try await coreDataStack.performAndSave { [keychain] context in
            let blog = Blog(context: context)
            blog.url = "https://\(secureHost)"
            blog.xmlrpc = "http://\(insecureHost)/xmlrpc.php"
            blog.restApiRootURL = "https://\(secureHost)/wp-json"
            blog.username = "demo"
            blog.password = "pass"
            try blog.setApplicationToken("valid token", using: keychain)
            return TaggedManagedObjectID(blog)
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.createPasswordIfNeeded(for: blog)

        let password = await password(of: blog)
        #expect(password == "valid token")
    }

    @Test
    func discoveredInsecureRestApiRootDoesNotTransmitCredentials() async throws {
        defer { HTTPStubs.removeAllStubs() }

        let host = "discovered-insecure.example.com"
        let blog = try await coreDataStack.performAndSave { context in
            let blog = Blog(context: context)
            blog.url = "https://\(host)"
            blog.xmlrpc = "https://\(host)/xmlrpc.php"
            blog.username = "demo"
            blog.password = "pass"
            return TaggedManagedObjectID(blog)
        }

        // The blog has no stored REST root, so discovery resolves one. Discovery advertises an http
        // root, and no credential-bearing request may follow.
        stubApiDiscoveryWithInsecureRoot(siteHost: host)
        stub(
            condition: isPath("/wp-json/wp/v2/users/me")
                || isPath("/wp-json/wp/v2/users/me/application-passwords")
        ) { _ in
            Issue.record("No credentials should be sent to a discovered insecure REST root")
            return HTTPStubsResponse(error: URLError(.notConnectedToInternet))
        }

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        await #expect(throws: ApplicationPasswordRepositoryError.insecureConnection) {
            try await repository.createPasswordIfNeeded(for: blog)
        }

        // The rejected http root must not be persisted, or other consumers could later use it.
        let storedRoot = await coreDataStack.performQuery { context in
            (try? context.existingObject(with: blog))?.restApiRootURL
        }
        #expect(storedRoot == nil)
    }

    @Test
    func loopbackHttpSiteCreatesPassword() async throws {
        defer { HTTPStubs.removeAllStubs() }

        let blog = try await coreDataStack.performAndSave { context in
            let blog = Blog(context: context)
            blog.url = "http://localhost:8881"
            blog.xmlrpc = "http://localhost:8881/xmlrpc.php"
            blog.username = "demo"
            blog.password = "pass"
            return TaggedManagedObjectID(blog)
        }

        stubApiDiscovery(siteHost: "localhost")
        stubSelfHostedSiteWpV2GetUser()
        stubSelfHostedSiteCreateApplicationPassword(host: "localhost", password: "abcd efgh")

        let repository = ApplicationPasswordRepository.forTesting(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults
        )
        try await repository.createPasswordIfNeeded(for: blog)

        let password = await password(of: blog)
        #expect(password == "abcd efgh")
    }
}

// MARK: - Helpers

private extension ApplicationPasswordsRepositoryTests {
    func signInWPComAccount() async throws {
        let user = RemoteUser()
        user.userID = 1
        user.username = "testuser"
        user.email = "testuser@example.com"
        let service = AccountService(coreDataStack: coreDataStack)
        service.createOrUpdateAccount(withUsername: "testuser", authToken: "token")
    }

    func createSimpleSite() async throws -> TaggedManagedObjectID<Blog> {
        stubApiDiscoveryFailure(siteHost: "simple.wordpress.com")
        stub(condition: isHost("simple.wordpress.com") && isPath("/wp-json")) { _ in
            HTTPStubsResponse(data: "<html>Page not found</html>".data(using: .utf8)!, statusCode: 404, headers: nil)
        }

        return try await coreDataStack.performAndSave { context in
            let account = try #require(try WPAccount.lookupDefaultWordPressComAccount(in: context))
            let blog = try BlogBuilder(context, dotComID: 123)
                .with(url: "https://simple.wordpress.com")
                .withAccount(id: account.objectID)
                .build()
            return TaggedManagedObjectID(blog)
        }
    }

    func createAtomicSite(existingApplicationPassword: String? = nil) async throws -> TaggedManagedObjectID<Blog> {
        try await coreDataStack.performAndSave { context in
            let account = try #require(try WPAccount.lookupDefaultWordPressComAccount(in: context))
            let blog = try BlogBuilder(context, dotComID: 456)
                .with(url: "https://atomic.com")
                .withAccount(id: account.objectID)
                .with(atomic: true)
                .build()
            if let existingApplicationPassword {
                blog.username = "demo"
                blog.restApiRootURL = "https://atomic.com/wp-json"
                try blog.setApplicationToken(existingApplicationPassword, using: self.keychain)
            }
            return TaggedManagedObjectID(blog)
        }
    }

    func setRestApiRootURL(_ url: String, of blog: TaggedManagedObjectID<Blog>) async throws {
        try await coreDataStack.performAndSave { context in
            try context.existingObject(with: blog).restApiRootURL = url
        }
    }

    func restApiRootURL(of blog: TaggedManagedObjectID<Blog>) async -> String? {
        await coreDataStack.performQuery { context in
            (try? context.existingObject(with: blog))?.restApiRootURL
        }
    }

    /// WP.com does not serve `?rest_route=/sites/{site}/...` URLs; they all return `rest_no_route`.
    func stubWPComProxyRestNoRoute() {
        stub(condition: isHost("public-api.wordpress.com") && isPath("/wp-json")) { _ in
            let json =
                #"{"code":"rest_no_route","message":"No route was found matching the URL and request method.","data":{"status":404}}"#
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 404, headers: nil)
        }
    }

    func createSelfHostedSite(host: String) async throws -> TaggedManagedObjectID<Blog> {
        try await coreDataStack.performAndSave { context in
            let blog = Blog(context: context)
            blog.url = "https://\(host)"
            blog.xmlrpc = "https://\(host)/xmlrpc.php"
            blog.setValue("admin_url", forOption: "https://\(host)/wp-admin")
            blog.username = "demo"
            blog.password = "pass"
            return TaggedManagedObjectID(blog)
        }
    }

    func stubSelfHostedSiteCreateApplicationPassword(host: String, password: String, monitor: Monitor? = nil) {
        stub(condition: isHost(host) && isPath("/wp-login.php")) { _ in
            HTTPStubsResponse(data: "<html>Logged in</html>".data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(
            condition: isHost(host) && isPath("/wp-admin/admin-ajax.php")
                && containsQueryParams(["action": "rest-nonce"])
        ) { _ in
            HTTPStubsResponse(data: "abcd".data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(condition: isHost(host) && isPath("/wp-json/wp/v2/users/me/application-passwords")) { _ in
            monitor?.requestReceived()

            let json = """
                {
                    "uuid": "56cadaa8-e810-4752-abf9-cc39e120ea97",
                    "app_id": "",
                    "name": "Test",
                    "password": "\(password)",
                    "created": "2025-07-15T22:14:13",
                    "last_used": "2025-07-25T02:43:58",
                    "last_ip": "127.0.0.1",
                    "_links": {
                      "self": [
                        {
                          "href": "https://\(host)/wp-json/wp/v2/users/1/application-passwords/56cadaa8-e810-4752-abf9-cc39e120ea97",
                          "targetHints": {
                            "allow": ["GET", "POST", "PUT", "PATCH", "DELETE"]
                          }
                        }
                      ]
                    }
                }
                """
            let response = HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 200, headers: nil)
            if let delay = monitor?.delay {
                response.responseTime = delay
            }
            return response
        }
    }

    /// The Jetpack proxy sends every request as a POST to one URL, so this stub also answers the request
    /// that revokes the password. `monitor` counts only the requests that create a password.
    func stubJetpackProxyCreateApplicationPassword(
        siteId: Int,
        password: String,
        monitor: Monitor? = nil,
        revocationMonitor: Monitor? = nil
    ) {
        stub(condition: isHost("public-api.wordpress.com") && isPath("/rest/v1.1/jetpack-blogs/\(siteId)/rest-api")) {
            request in
            let body = request.ohhttpStubs_httpBody.flatMap { String(data: $0, encoding: .utf8) }
            if body?.removingPercentEncoding?.contains("_method=delete") == true {
                revocationMonitor?.requestReceived()
            } else {
                monitor?.requestReceived()
            }

            let json = """
                {
                  "data": {
                    "uuid": "56cadaa8-e810-4752-abf9-cc39e120ea97",
                    "app_id": "",
                    "name": "Test",
                    "password": "\(password)",
                    "created": "2025-07-15T22:14:13",
                    "last_used": "2025-07-25T02:43:58",
                    "last_ip": "127.0.0.1",
                    "_links": {
                      "self": [
                        {
                          "href": "https://atomic/wp-json/wp/v2/users/1/application-passwords/56cadaa8-e810-4752-abf9-cc39e120ea97",
                          "targetHints": {
                            "allow": ["GET", "POST", "PUT", "PATCH", "DELETE"]
                          }
                        }
                      ]
                    }
                  }
                }
                """
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 200, headers: nil)
        }
    }

    func stubCurrentApplicationPassword(host: String, monitor: Monitor? = nil) {
        stub(condition: isHost(host) && isPath("/wp-json/wp/v2/users/me/application-passwords/introspect")) { _ in
            monitor?.requestReceived()

            let json = """
                {
                    "uuid": "56cadaa8-e810-4752-abf9-cc39e120ea97",
                    "app_id": "",
                    "name": "Test",
                    "created": "2025-07-15T22:14:13",
                    "last_used": "2025-07-25T02:43:58",
                    "last_ip": "127.0.0.1",
                    "_links": {
                      "self": [
                        {
                          "href": "https://\(host)/wp-json/wp/v2/users/1/application-passwords/56cadaa8-e810-4752-abf9-cc39e120ea97",
                          "targetHints": {
                            "allow": ["GET", "POST", "PUT", "PATCH", "DELETE"]
                          }
                        }
                      ]
                    }
                }
                """
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 200, headers: nil)
        }
    }

    /// The response WordPress sends when the Authorization header does not reach it.
    func stubCurrentApplicationPasswordNotLoggedIn(host: String) {
        stub(condition: isHost(host) && isPath("/wp-json/wp/v2/users/me/application-passwords/introspect")) { _ in
            Self.notLoggedInResponse()
        }
    }

    static func notLoggedInResponse() -> HTTPStubsResponse {
        let json = #"{"code":"rest_not_logged_in","message":"You are not currently logged in.","data":{"status":401}}"#
        return HTTPStubsResponse(
            data: json.data(using: .utf8)!,
            statusCode: 401,
            headers: ["Content-Type": "application/json"]
        )
    }

    func stubWPComWpV2GetUser(siteId: Int) {
        stub(condition: isHost("public-api.wordpress.com") && isPath("/wp/v2/sites/\(siteId)/users/me")) { _ in
            let json = """
                {
                  "id": 1,
                  "username": "demo",
                  "name": "demo",
                  "first_name": "",
                  "last_name": "",
                  "email": "tony.li@automattic.com",
                  "url": "https://atomic.com",
                  "description": "",
                  "link": "https://atomic.com/author/demo/",
                  "locale": "en_US",
                  "nickname": "demo",
                  "slug": "demo",
                  "roles": [
                    "administrator"
                  ],
                  "registered_date": "2025-07-11T04:37:16+00:00",
                  "capabilities": {
                    "switch_themes": true,
                    "edit_themes": true,
                    "activate_plugins": true
                  },
                  "extra_capabilities": {
                    "administrator": true
                  },
                  "avatar_urls": {
                    "24": "https://secure.gravatar.com/avatar/hash?s=24&d=mm&r=g",
                    "48": "https://secure.gravatar.com/avatar/hash?s=48&d=mm&r=g",
                    "96": "https://secure.gravatar.com/avatar/hash?s=96&d=mm&r=g"
                  },
                  "meta": {
                    "persisted_preferences": [],
                    "jetpack_donation_warning_dismissed": false
                  },
                  "_links": {
                    "self": [
                      {
                        "href": "https://atomic.com/wp-json/wp/v2/users/1",
                        "targetHints": {
                          "allow": [
                            "GET",
                            "POST",
                            "PUT",
                            "PATCH",
                            "DELETE"
                          ]
                        }
                      }
                    ],
                    "collection": [
                      {
                        "href": "https://atomic.com/wp-json/wp/v2/users"
                      }
                    ]
                  }
                }
                """
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 201, headers: nil)
        }
    }

    func stubSelfHostedSiteWpV2GetUser() {
        stub(condition: isPath("/wp-json/wp/v2/users/me")) { _ in
            let json = """
                {
                  "id": 1,
                  "username": "demo",
                  "name": "demo",
                  "first_name": "",
                  "last_name": "",
                  "email": "tony.li@automattic.com",
                  "url": "https://atomic.com",
                  "description": "",
                  "link": "https://atomic.com/author/demo/",
                  "locale": "en_US",
                  "nickname": "demo",
                  "slug": "demo",
                  "roles": [
                    "administrator"
                  ],
                  "registered_date": "2025-07-11T04:37:16+00:00",
                  "capabilities": {
                    "switch_themes": true,
                    "edit_themes": true,
                    "activate_plugins": true
                  },
                  "extra_capabilities": {
                    "administrator": true
                  },
                  "avatar_urls": {
                    "24": "https://secure.gravatar.com/avatar/hash?s=24&d=mm&r=g",
                    "48": "https://secure.gravatar.com/avatar/hash?s=48&d=mm&r=g",
                    "96": "https://secure.gravatar.com/avatar/hash?s=96&d=mm&r=g"
                  },
                  "meta": {
                    "persisted_preferences": [],
                    "jetpack_donation_warning_dismissed": false
                  },
                  "_links": {
                    "self": [
                      {
                        "href": "https://atomic.com/wp-json/wp/v2/users/1",
                        "targetHints": {
                          "allow": [
                            "GET",
                            "POST",
                            "PUT",
                            "PATCH",
                            "DELETE"
                          ]
                        }
                      }
                    ],
                    "collection": [
                      {
                        "href": "https://atomic.com/wp-json/wp/v2/users"
                      }
                    ]
                  }
                }
                """
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 201, headers: nil)
        }
    }

    func stubApiDiscovery(siteHost: String, monitor: Monitor? = nil) {
        stub(condition: isHost(siteHost) && isPath("/")) { _ in
            monitor?.requestReceived()

            return HTTPStubsResponse(
                data: "<html>homepage</html>".data(using: .utf8)!,
                statusCode: 200,
                headers: ["Link": "<https://\(siteHost)/wp-json/>; rel=\"https://api.w.org/\""]
            )
        }
        stub(condition: isHost(siteHost) && isPath("/wp-json")) { _ in
            let json = """
                {
                  "name": "Site",
                  "description": "",
                  "url": "https://\(siteHost)",
                  "home": "https://\(siteHost)",
                  "gmt_offset": "0",
                  "timezone_string": "",
                  "page_for_posts": 0,
                  "page_on_front": 0,
                  "show_on_front": "posts",
                  "namespaces": [
                    "jetpack/v4",
                    "wpcom/v2",
                    "jetpack/v4/stats-app",
                    "jetpack/v4/import",
                    "wpcom/v3",
                    "jetpack-boost/v1",
                    "my-jetpack/v1",
                    "jetpack/v4/explat",
                    "jetpack/v4/blaze-app",
                    "jetpack/v4/blaze",
                    "wp/v2",
                    "wp-site-health/v1",
                    "wp-block-editor/v1"
                  ],
                  "authentication": {
                    "application-passwords": {
                      "endpoints": {
                        "authorization": "https://\(siteHost)/wp-admin/authorize-application.php"
                      }
                    }
                  },
                  "routes": {
                  },
                  "site_logo": 0,
                  "site_icon": 0,
                  "site_icon_url": "",
                  "_links": {
                    "help": [
                      {
                        "href": "https://developer.wordpress.org/rest-api/"
                      }
                    ]
                  }
                }
                """
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 200, headers: nil)
        }
    }

    func stubApiDiscoveryWithInsecureRoot(siteHost: String) {
        stub(condition: isHost(siteHost) && isPath("/")) { _ in
            HTTPStubsResponse(
                data: "<html>homepage</html>".data(using: .utf8)!,
                statusCode: 200,
                headers: ["Link": "<http://\(siteHost)/wp-json/>; rel=\"https://api.w.org/\""]
            )
        }
        stub(condition: isHost(siteHost) && isPath("/wp-json")) { _ in
            let json = """
                {
                  "name": "Site",
                  "description": "",
                  "url": "http://\(siteHost)",
                  "home": "http://\(siteHost)",
                  "gmt_offset": "0",
                  "timezone_string": "",
                  "namespaces": ["wp/v2"],
                  "authentication": {
                    "application-passwords": {
                      "endpoints": {
                        "authorization": "http://\(siteHost)/wp-admin/authorize-application.php"
                      }
                    }
                  },
                  "routes": {},
                  "_links": {}
                }
                """
            return HTTPStubsResponse(data: json.data(using: .utf8)!, statusCode: 200, headers: nil)
        }
    }

    func stubApiDiscoveryFailure(siteHost: String) {
        stub(condition: isHost(siteHost) && isPath("/")) { _ in
            HTTPStubsResponse(data: "<html>homepage</html>".data(using: .utf8)!, statusCode: 200, headers: nil)
        }
        stub(condition: isHost(siteHost) && isPath("/wp-json")) { _ in
            HTTPStubsResponse(data: "<html>page not found</html>".data(using: .utf8)!, statusCode: 404, headers: nil)
        }
    }
}

private class Monitor {
    let delay: TimeInterval?
    let numberOfRequestsSubject = CurrentValueSubject<_, Never>(0)

    var numberOfRequests: Int {
        numberOfRequestsSubject.value
    }

    private let lock = NSLock()

    init(delay: TimeInterval? = nil) {
        self.delay = delay
    }

    func requestReceived() {
        lock.lock()
        defer { lock.unlock() }

        numberOfRequestsSubject.value += 1
    }

    func hasReceivedRequest() async {
        _ = await numberOfRequestsSubject.values.first(where: { $0 > 0 })
    }
}

@globalActor
private final actor BackgroundActor: GlobalActor {
    static let shared = BackgroundActor()
}

private extension Result {
    func isSuccess() -> Bool {
        if case .success = self {
            return true
        }
        return false
    }
    func isCancellationError() -> Bool {
        if case let .failure(error) = self {
            return error.isCancellationError()
        }
        return false
    }
}
