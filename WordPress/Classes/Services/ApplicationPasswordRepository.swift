import Foundation
import WordPressData
import WordPressShared
import WordPressKit
import WordPressAPI
import WordPressCore

/// Application passwords are stored on the WordPress site. We _can_ create as many application passwords as we want, which
/// should have no major impact on the users or the site itself. We should avoid that, though, because users can
/// see all of their application passwords in their profile, and it may give a messy impression if the app creates multiple
/// application passwords. One, and only one, is all the app needs after all.
///
/// `ApplicationPasswordRepository`'s main responsibility is to ensure only one application password is created.
///
/// We use a singleton for this type, so that we can track all password creation requests in one instance. This
/// prevents multiple application passwords from being created when the function is called repeatedly at the same time.
///
/// Imagine a scenario where a user adds an atomic site as a self-hosted site via the "Entering your existing site address" option.
/// The app automatically creates an application password on the site. Then the user decides to remove the site and sign in
/// with their WP.com account. We want to avoid creating another application password, because the one created before is still
/// usable.
///
/// All created application passwords are stored in a single entry in the Keychain. They are stored as a JSON array, with the
/// structure of `[Entry]`.
/// Each entry has the password value, and the "owner" to whom the password belongs. In practice, all application passwords
/// should be associated with two "owners": one by their Jetpack site ID, and one by the site address. That means the same
/// password can be used no matter whether the site is added to the app via WP.com account, or as a self-hosted site.
///
/// The same application password is also added as a separate Keychain item, to keep `Blog.getApplicationToken`
/// continuing to work as it is. The `createPasswordIfNeeded` function ensures the `Blog.getApplicationToken` returns the valid one.

actor ApplicationPasswordRepository {
    typealias AuthorizationHeaderBlockedHandler = @Sendable (TaggedManagedObjectID<Blog>) -> Void

    nonisolated static let authorizationHeaderBlockedChanged = Foundation.Notification.Name(
        rawValue: "ApplicationPasswordRepository.authorizationHeaderBlockedChanged"
    )

    static let shared: ApplicationPasswordRepository = .init(
        coreDataStack: ContextManager.shared,
        keychain: AppKeychain(),
        userDefaults: UserDefaults.standard,
        notificationCenter: .default,
        onAuthorizationHeaderBlocked: { blogID in
            Task { @MainActor in
                guard let blog = try? ContextManager.shared.mainContext.existingObject(with: blogID) else {
                    return
                }
                WPAnalytics.track(.applicationPasswordAuthorizationHeaderBlocked, blog: blog)
            }
        }
    )

    private let coreDataStack: CoreDataStack
    private let storage: ApplicationPasswordStorage
    private let notificationCenter: NotificationCenter
    private let onAuthorizationHeaderBlocked: AuthorizationHeaderBlockedHandler
    private var inflightTasks: [TaggedManagedObjectID<Blog>: Task<ApplicationPassword, Error>] = [:]

    /// Persists sites whose server did not pass the Authorization header to WordPress for a newly
    /// created password, so the app does not create another unusable password after relaunching.
    private let authorizationHeaderBlockedStore: AuthorizationHeaderBlockedStore

    nonisolated static func isAuthorizationHeaderBlocked(
        for blog: Blog,
        userDefaults: UserPersistentRepository = UserDefaults.standard
    ) -> Bool {
        guard let siteURL = try? blog.getUrl() else {
            return false
        }
        return AuthorizationHeaderBlockedStore(userDefaults: userDefaults).contains(siteURL)
    }

    static func forTesting(
        coreDataStack: CoreDataStack,
        keychain: KeychainAccessible,
        userDefaults: UserPersistentRepository,
        notificationCenter: NotificationCenter = .default,
        onAuthorizationHeaderBlocked: @escaping AuthorizationHeaderBlockedHandler = { _ in }
    ) -> ApplicationPasswordRepository {
        ApplicationPasswordRepository(
            coreDataStack: coreDataStack,
            keychain: keychain,
            userDefaults: userDefaults,
            notificationCenter: notificationCenter,
            onAuthorizationHeaderBlocked: onAuthorizationHeaderBlocked
        )
    }

    private init(
        coreDataStack: CoreDataStack,
        keychain: KeychainAccessible,
        userDefaults: UserPersistentRepository,
        notificationCenter: NotificationCenter,
        onAuthorizationHeaderBlocked: @escaping AuthorizationHeaderBlockedHandler
    ) {
        self.coreDataStack = coreDataStack
        self.storage = .init(keychain: keychain)
        self.notificationCenter = notificationCenter
        self.onAuthorizationHeaderBlocked = onAuthorizationHeaderBlocked
        self.authorizationHeaderBlockedStore = .init(userDefaults: userDefaults)
    }

    /// The application password was stored via `Blog.setApplicationToken`, not in the `ApplicationPasswordStorage`.
    /// We want to copy the `Blog.getApplicationToken` to `ApplicationPasswordStorage` if needed.
    func saveApplicationPassword(of blogId: TaggedManagedObjectID<Blog>) async throws {
        // Interactive sign-in has already obtained consent for an insecure connection.
        try await saveApplicationPassword(of: blogId, apiRootURL: nil)
    }

    private func saveApplicationPassword(of blogId: TaggedManagedObjectID<Blog>, apiRootURL: ParsedUrl?) async throws {
        let keychain = await storage.keychain
        let (owners, site) = try await coreDataStack.performQuery { context in
            let blog = try context.existingObject(with: blogId)
            return (
                blog.asApplicationPasswordOwners(),
                try? WordPressSite(blog: blog, keychain: keychain)
            )
        }

        guard let site, let credentials = site.applicationPasswordCredentials else {
            return
        }

        let alreadyStored =
            await storage
            .passwords(belongTo: owners)
            .contains { $0.password == credentials.token }
        guard !alreadyStored else { return }

        // No need to propagate the API request error.
        let api = WordPressAPI(
            urlSession: URLSession(configuration: .ephemeral),
            notifyingDelegate: PulseNetworkLogger.shared,
            siteInfo: .selfHosted(siteUrl: try .from(url: site.siteURL), apiRoot: apiRootURL ?? credentials.apiRootURL),
            authentication: .init(username: credentials.username, password: credentials.token)
        )
        guard let uuid = try? await api.applicationPasswords.retrieveCurrentWithViewContext().data.uuid.uuid else {
            return
        }

        clearAuthorizationHeaderBlocked(site.siteURL)
        try await storage.save(.init(password: .init(uuid: uuid, password: credentials.token), owners: owners))
    }

    /// When returning true, a valid application password is guaranteed to be returned by the `Blog.getApplicationToken` function.
    ///
    /// This function must never transmit credentials over an unencrypted connection on its own, so
    /// each path checks the destinations it contacts and throws `insecureConnection` for a
    /// non-loopback http one. Validation checks the site URL before discovery, then resolves and
    /// checks the REST root before copying or validating credentials. Self-hosted creation also sends
    /// credentials to the REST root, `login_url`, and `admin_url`, each independently http-capable.
    /// The `WordPressOrgRestApi` reports those destinations and they are checked before creating.
    /// Jetpack-connected sites use the https WordPress.com proxy for creation, but validation still
    /// rejects an insecure site URL or resolved REST root. Getting an application password for an insecure
    /// site instead goes through the interactive sign-in flow, which shows an insecure-connection
    /// warning. The REST root discovered at runtime is validated in `updateRestAPIURLIfNeeded`.
    ///
    /// This function is safe to call multiple times, but every call performs real work, including
    /// HTTP requests (password validation, and REST API root rediscovery when the stored root is
    /// stale). Limit calls to once per "site launch" (app launch, switching site, etc.) to avoid
    /// that unnecessary work.
    func createPasswordIfNeeded(for blogId: TaggedManagedObjectID<Blog>) async throws {
        let validation = try await validatePasswords(in: blogId)
        if validation.validPassword != nil {
            clearAuthorizationHeaderBlocked(validation.siteURL)
            return
        }

        if authorizationHeaderBlockedStore.contains(validation.siteURL) {
            let probe = try await probeAuthorizationHeader(
                siteURL: validation.siteURL,
                apiRootURL: validation.apiRootURL
            )
            switch probe {
            case .reachedWordPress:
                clearAuthorizationHeaderBlocked(validation.siteURL)
            case .stillBlocked, .inconclusive:
                throw ApplicationPasswordRepositoryError.authorizationHeaderBlocked
            }
        }

        // `createPasswordIfNeeded` can be called by multiple callers at the same time. We want to avoid
        // creating multiple application passwords on one site.
        _ = try await waitForInflightTaskIfNeeded(blogId: blogId, rejectedPasswords: validation.rejectedPasswords)
    }

    private func waitForInflightTaskIfNeeded(
        blogId: TaggedManagedObjectID<Blog>,
        rejectedPasswords: [ApplicationPassword]
    ) async throws -> ApplicationPassword {
        if let task = inflightTasks[blogId] {
            switch await waitForInflightTask(task, blogId: blogId) {
            case let .success(value):
                return value
            case let .failure(error):
                throw error
            case .restart:
                // We'll make another attempt to create an application password.
                return try await waitForInflightTaskIfNeeded(blogId: blogId, rejectedPasswords: rejectedPasswords)
            }
        }

        let task = Task {
            try await createPassword(for: blogId, rejectedPasswords: rejectedPasswords)
        }
        inflightTasks[blogId] = task
        defer {
            inflightTasks[blogId] = nil
        }

        // We need to explicitly cancel the created `Task` above.
        // https://forums.swift.org/t/understanding-task-cancellation/75329/2
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func waitForInflightTask(
        _ inflight: Task<ApplicationPassword, Error>,
        blogId: TaggedManagedObjectID<Blog>
    ) async -> WaitResult {
        let result = await inflight.result

        // If the current task, which is waiting for the inflight task result, is cancelled, the function should
        // throw a `CancellationError`.
        if Task.isCancelled {
            return .failure(CancellationError())
        }

        return switch result {
        case let .success(value):
            .success(value)
        case let .failure(error):
            // If the inflight task is cancelled, the current Task should start a new call to create an application
            // password.
            if error.isCancellationError() {
                .restart
            } else {
                // For other errors, we can still retry, but I don't see the need to do that.
                .failure(error)
            }
        }
    }
}

private extension ApplicationPasswordRepository {
    /// Throws `insecureConnection` when any URL would send credentials over a non-loopback http
    /// connection. Callers pass only the destinations the request they are about to make contacts.
    static func checkInsecureURL(_ urls: [URL]) throws {
        if urls.contains(where: \.isInsecureConnection) {
            throw ApplicationPasswordRepositoryError.insecureConnection
        }
    }

    func validatePasswords(in blogId: TaggedManagedObjectID<Blog>) async throws -> PasswordValidation {
        let (owners, siteUrl) = try await coreDataStack.performQuery { context in
            let blog = try context.existingObject(with: blogId)
            return try (
                blog.asApplicationPasswordOwners(),
                blog.getUrl(),
            )
        }
        try Self.checkInsecureURL([siteUrl])

        // Discovery can repair a stale HTTP root without credentials. Check its result, including
        // the stored-root fallback on failure, before any credential-bearing request.
        let apiRootURL = try await updateRestAPIURLIfNeeded(blogId)
        try Self.checkInsecureURL([apiRootURL.asURL()])
        try await saveApplicationPassword(of: blogId, apiRootURL: apiRootURL)

        let passwords = await storage.passwords(belongTo: owners)
        let siteUsername = try await updateSiteUsernameIfNeeded(blogId)

        let session = URLSession(configuration: .ephemeral)
        var validPasswords = [ApplicationPassword]()
        var invalidPasswords = [ApplicationPassword]()
        let parsedSiteURL = try ParsedUrl.from(url: siteUrl)
        for password in passwords {
            let api = WordPressAPI(
                urlSession: session,
                notifyingDelegate: PulseNetworkLogger.shared,
                siteInfo: .selfHosted(siteUrl: parsedSiteURL, apiRoot: apiRootURL),
                authentication: .init(username: siteUsername, password: password.password)
            )
            do {
                _ = try await api.applicationPasswords.retrieveCurrentWithViewContext()
                validPasswords.append(password)
            } catch let error as WpApiError {
                if case let .WpError(errorCode, _, _, _, _, _) = error {
                    if errorCode == .Unauthorized {
                        invalidPasswords.append(password)
                    }
                }
            }
        }

        // A 401 proves a password was revoked only when the Authorization header reaches WordPress. A server
        // that blocks the header answers a valid password the same way. A valid password proves the header
        // gets through. Without one, the caller decides after it has verified a newly created password.
        if !validPasswords.isEmpty {
            try await storage.delete(invalidPasswords)
        }

        Loggers.app.info("\(passwords.count) passwords stored for user (\(siteUsername)) on \(siteUrl).")
        Loggers.app.info(
            "\(validPasswords.count) have been verified, and \(invalidPasswords.count) have been rejected."
        )

        // Make sure the saved password in `Blog` is one of the valid ones.
        if !validPasswords.isEmpty {
            let saved = try await coreDataStack.performQuery { context in
                let blog = try context.existingObject(with: blogId)
                return try? blog.getApplicationToken()
            }

            var shouldUpdate = saved == nil

            if let saved, !validPasswords.map(\.password).contains(saved) {
                shouldUpdate = true
            }

            if shouldUpdate, let newPassword = validPasswords.first {
                try await assign(newPassword, apiRootURL: apiRootURL, to: blogId)
            }
        }

        return PasswordValidation(
            siteURL: siteUrl,
            apiRootURL: apiRootURL,
            validPassword: validPasswords.first,
            rejectedPasswords: validPasswords.isEmpty ? invalidPasswords : []
        )
    }

    /// - Parameter rejectedPasswords: Stored passwords the site answered with a 401. They are deleted once
    ///   the new password proves that the Authorization header reaches WordPress.
    private func createPassword(
        for blogId: TaggedManagedObjectID<Blog>,
        rejectedPasswords: [ApplicationPassword]
    ) async throws -> ApplicationPassword {
        // Update `Blog.username` so that we can associate the created password with the site itself, in addition to the Jetpack site ID.
        let siteUsername = try await updateSiteUsernameIfNeeded(blogId)
        let apiRootURL = try await updateRestAPIURLIfNeeded(blogId)

        let (owners, siteURL, dotComSiteId, dotComApi, dotOrgApi) = try await coreDataStack.performQuery { context in
            let blog = try context.existingObject(with: blogId)
            return (
                blog.asApplicationPasswordOwners(),
                try blog.getUrl(),
                blog.dotComID,
                blog.account?.wordPressComRestApi,
                WordPressOrgRestApi(blog: blog)
            )
        }

        let parameters: [String: AnyHashable] = [
            "app_id": SelfHostedSiteAuthenticator.wordPressAppId.uuidString(),
            "name": SelfHostedSiteAuthenticator.wordPressAppName
        ]

        let password: ApplicationPassword
        if let dotComApi, let dotComSiteId {
            password = try await createPasswordOnJetpackSites(
                api: dotComApi,
                siteid: dotComSiteId.intValue,
                parameters: parameters
            )
        } else if let dotOrgApi {
            // Creating a password here uses cookie and nonce authentication, so credentials go to the
            // REST root, login_url, and admin_url, each of which can use http independently. Ask the
            // client which URLs it will contact instead of re-deriving them from `Blog`: a separate
            // derivation once included an `xmlrpc`-based wp-json URL the client never uses, which
            // wrongly refused https sites whose stored `xmlrpc` was http.
            try Self.checkInsecureURL(dotOrgApi.credentialDestinations)
            password = try await createPasswordOnSelfHostedSites(api: dotOrgApi, parameters: parameters)
        } else {
            // This error should never happen since a blog is accessible via either dot-com or a dot-org API.
            throw ApplicationPasswordRepositoryError.unknown
        }

        let verification = await verifyIssuedPassword(
            password,
            username: siteUsername,
            siteURL: siteURL,
            apiRootURL: apiRootURL
        )
        switch verification {
        case .accepted:
            try await storage.delete(rejectedPasswords)
        case .authorizationHeaderBlocked:
            // Assigning this password would switch a Jetpack-connected site from the WP.com proxy, which
            // works, to direct requests, which the server rejects.
            await revokePassword(password, dotComApi: dotComApi, dotComSiteId: dotComSiteId, dotOrgApi: dotOrgApi)
            markAuthorizationHeaderBlocked(siteURL, blogId: blogId)
            if dotComApi != nil, dotComSiteId != nil {
                // Callers need the blocked error, not a Core Data failure. A token left behind is still
                // cleared by the re-authentication prompt on the next 401.
                try? await unassignPassword(from: blogId)
            }
            throw ApplicationPasswordRepositoryError.authorizationHeaderBlocked
        case .inconclusive:
            // Same as self-hosted sign-in: a failure that does not identify a blocked header does not
            // stop the password from being used.
            break
        }

        try await storage.save(.init(password: password, owners: owners))
        try await assign(password, apiRootURL: apiRootURL, to: blogId)

        Loggers.app.info("Application password is created for user \(siteUsername) to access REST API at \(apiRootURL)")

        Task { @MainActor in
            NotificationCenter.default.post(name: SelfHostedSiteAuthenticator.applicationPasswordUpdated, object: nil)
        }

        return password
    }

    // When a site is fully connected to Jetpack (a.k.a, "user connection"), we can use the Jetpack Proxy endpoint to
    // call its REST API.
    func createPasswordOnJetpackSites(
        api: WordPressComRestApi,
        siteid: Int,
        parameters: [String: AnyHashable]
    ) async throws -> ApplicationPassword {
        let remote = JetpackProxyServiceRemote(wordPressComRestApi: api)
        let result = try await withCheckedThrowingContinuation { continuation in
            remote.proxyRequest(
                for: siteid,
                path: "/wp/v2/users/me/application-passwords",
                method: .post,
                parameters: parameters
            ) { result in
                continuation.resume(with: result)
            }
        }

        let json = try JSONSerialization.data(withJSONObject: result, options: [])
        struct Response: Decodable {
            var data: ApplicationPassword
        }

        return try JSONDecoder().decode(Response.self, from: json).data
    }

    // For sites that are not on WP.com, we try to create an application password via wp-json REST API using `WordPressOrgRestApi`.
    func createPasswordOnSelfHostedSites(
        api: WordPressOrgRestApi,
        parameters: [String: AnyHashable]
    ) async throws -> ApplicationPassword {
        // WordPressOrgRestApi uses cookie and nonce authentication to access the wp-json REST API. Cookies are
        // obtained by simulating wp-login with the site's username and password, and the nonce is fetched from wp-admin.
        // Some sites may block these authentication requests. We verify REST API accessibility before attempting
        // to create the application password and throw an appropriate error if access fails.
        do {
            let _ = try await api.get(path: "/wp/v2/users/me", parameters: ["context": "edit"]).get()
        } catch {
            switch error {
            case let .endpointError(error) where error.code == "rest_not_logged_in":
                fallthrough
            case .unparsableResponse, .unacceptableStatusCode:
                throw ApplicationPasswordRepositoryError.restApiInaccessible
            default:
                break
            }
        }

        let result = try await api.post(path: "/wp/v2/users/me/application-passwords", parameters: parameters).get()
        let json = try JSONSerialization.data(withJSONObject: result, options: [])
        return try JSONDecoder().decode(ApplicationPassword.self, from: json)
    }

    /// Checks whether the site's server now passes the `Authorization` header to WordPress without
    /// creating an application password.
    ///
    /// Call this only for a site that has already been flagged after failing to verify a newly
    /// created password. WordPress sets its `using_application_passwords` option on first creation
    /// and never clears it; before that option is set, WordPress returns `rest_not_logged_in` even
    /// when the header gets through, so the check is only reliable after at least one creation.
    func probeAuthorizationHeader(
        siteURL: URL,
        apiRootURL: ParsedUrl
    ) async throws -> AuthorizationHeaderProbe {
        guard siteURL.hasSameOrigin(as: apiRootURL.asURL()) else {
            return .inconclusive
        }

        // A synthetic nonexistent username avoids triggering failed-login lockouts on a real account.
        let api = WordPressAPI(
            urlSession: URLSession(configuration: .ephemeral),
            notifyingDelegate: PulseNetworkLogger.shared,
            siteInfo: .selfHosted(siteUrl: try .from(url: siteURL), apiRoot: apiRootURL),
            authentication: .init(
                username: "wordpress-app-header-check-\(UUID().uuidString.lowercased())",
                password: UUID().uuidString.lowercased()
            )
        )
        do {
            _ = try await api.users.retrieveMeWithViewContext()
            return .inconclusive
        } catch let error as WpApiError {
            try Task.checkCancellation()
            if error.isCancellationError() {
                throw CancellationError()
            }
            guard case let .WpError(errorCode, _, statusCode, _, _, _) = error, statusCode == 401 else {
                return .inconclusive
            }
            switch errorCode {
            case .Unauthorized:
                return .stillBlocked
            case .CustomError("invalid_username"),
                .CustomError("invalid_email"),
                .CustomError("incorrect_password"):
                return .reachedWordPress
            default:
                return .inconclusive
            }
        } catch {
            try Task.checkCancellation()
            if error.isCancellationError() {
                throw CancellationError()
            }
            return .inconclusive
        }
    }

    func markAuthorizationHeaderBlocked(_ siteURL: URL, blogId: TaggedManagedObjectID<Blog>) {
        guard authorizationHeaderBlockedStore.insert(siteURL) else { return }
        onAuthorizationHeaderBlocked(blogId)
        postAuthorizationHeaderBlockedChanged()
    }

    func clearAuthorizationHeaderBlocked(_ siteURL: URL) {
        guard authorizationHeaderBlockedStore.remove(siteURL) else { return }
        postAuthorizationHeaderBlockedChanged()
    }

    func postAuthorizationHeaderBlockedChanged() {
        let center = notificationCenter
        Task { @MainActor in
            center.post(name: Self.authorizationHeaderBlockedChanged, object: nil)
        }
    }

    func verifyIssuedPassword(
        _ password: ApplicationPassword,
        username: String,
        siteURL: URL,
        apiRootURL: ParsedUrl
    ) async -> IssuedPasswordVerification {
        let client = WordPressLoginClient(urlSession: URLSession(configuration: .ephemeral))
        let credentials = WpApiApplicationPasswordDetails(
            siteUrl: siteURL.absoluteString,
            userLogin: username,
            password: password.password
        )
        do {
            try await client.verifyIssuedApplicationPassword(credentials, apiRootUrl: apiRootURL)
            return .accepted
        } catch let error as VerifyIssuedApplicationPasswordError {
            switch error {
            case .AuthorizationHeaderBlocked:
                Loggers.app.error("The site's server does not pass the Authorization header to WordPress: \(error)")
                return .authorizationHeaderBlocked
            case .Other:
                Loggers.app.error("Failed to verify the new application password: \(error)")
                return .inconclusive
            }
        } catch {
            Loggers.app.error("Failed to verify the new application password: \(error)")
            return .inconclusive
        }
    }

    /// Removes a password the app cannot use from the user's profile on the site. A failure is only logged,
    /// because the caller already reports the reason the password is unusable.
    func revokePassword(
        _ password: ApplicationPassword,
        dotComApi: WordPressComRestApi?,
        dotComSiteId: NSNumber?,
        dotOrgApi: WordPressOrgRestApi?
    ) async {
        let path = "/wp/v2/users/me/application-passwords/\(password.uuid)"
        do {
            if let dotComApi, let dotComSiteId {
                let remote = JetpackProxyServiceRemote(wordPressComRestApi: dotComApi)
                _ = try await withCheckedThrowingContinuation { continuation in
                    remote.proxyRequest(for: dotComSiteId.intValue, path: path, method: .delete) { result in
                        continuation.resume(with: result)
                    }
                }
            } else if let dotOrgApi {
                _ = try await dotOrgApi.delete(path: path).get()
            }
        } catch {
            Loggers.app.error("Failed to revoke the unusable application password: \(error)")
        }
    }

    func assign(
        _ password: ApplicationPassword,
        apiRootURL: ParsedUrl,
        to blogId: TaggedManagedObjectID<Blog>
    ) async throws {
        _ = try await updateSiteUsernameIfNeeded(blogId)

        let keychain = await storage.keychain
        try await coreDataStack.performAndSave { context in
            let blog = try context.existingObject(with: blogId)
            blog.restApiRootURL = apiRootURL.url()
            try blog.setApplicationToken(password.password, using: keychain)
        }
    }

    /// Removes the password the site uses, so a Jetpack-connected site goes back to the WP.com proxy.
    /// A blocked Authorization header means no application password can work, including one assigned
    /// by an earlier app version. The copies in `storage` are kept, so a fixed host can reuse them.
    func unassignPassword(from blogId: TaggedManagedObjectID<Blog>) async throws {
        let keychain = await storage.keychain
        try await coreDataStack.performAndSave { context in
            let blog = try context.existingObject(with: blogId)
            try blog.deleteApplicationToken(using: keychain)
        }
    }

    func updateRestAPIURLIfNeeded(_ blogId: TaggedManagedObjectID<Blog>) async throws -> ParsedUrl {
        let (siteUrl, restApiRootUrl) = try await coreDataStack.performQuery { context in
            let blog = try context.existingObject(with: blogId)
            return try (blog.getUrl(), blog.restApiRootURL)
        }

        // A stored API root on a different host than the site is stale and must be rediscovered.
        // Notably, WP.com Simple sites advertise a `public-api.wordpress.com/wp-json/?rest_route=...`
        // API root, which stops working once the site moves to Atomic (CMM-2282). A site's domain
        // change also leaves the stored root pointing at the old host.
        if let restApiRootUrl,
            let parsed = try? ParsedUrl.parse(input: restApiRootUrl),
            parsed.asURL().host?.lowercased() == siteUrl.host?.lowercased()
        {
            return parsed
        }

        let session = URLSession(configuration: .ephemeral)
        let loginClient = WordPressLoginClient(urlSession: session)
        let apiRootURL: ParsedUrl
        do {
            apiRootURL = try await loginClient.details(ofSite: siteUrl.absoluteString).apiRootUrl
        } catch {
            // A cancelled discovery surfaces as a discovery failure, not as a `CancellationError`,
            // so check for cancellation explicitly. Falling back on cancellation would let a
            // cancelled operation continue running.
            try Task.checkCancellation()

            // Rediscovery of a stale root is best-effort. Keep using the stored root when
            // discovery fails (e.g. the site is temporarily unreachable), rather than breaking
            // flows that used to work with it.
            if !error.isCancellationError(),
                let restApiRootUrl,
                let stored = try? ParsedUrl.parse(input: restApiRootUrl)
            {
                return stored
            }
            throw error
        }

        // Discovery can resolve an http REST root even for an https site (e.g. an advertised http
        // API root). Reject it before persisting, so an insecure value is never stored where other
        // consumers (WordPressSite, EditorConfiguration, ...) could later send credentials to it.
        if let url = URL(string: apiRootURL.url()), url.isInsecureConnection {
            throw ApplicationPasswordRepositoryError.insecureConnection
        }

        if apiRootURL.url() != restApiRootUrl {
            try await coreDataStack.performAndSave { context in
                let blog = try context.existingObject(with: blogId)
                blog.restApiRootURL = apiRootURL.url()
            }
        }

        return apiRootURL
    }

    func updateSiteUsernameIfNeeded(_ blogId: TaggedManagedObjectID<Blog>) async throws -> String {
        let (username, dotComId, dotComAuthToken, siteURL) = try await coreDataStack.performQuery { context in
            let blog = try context.existingObject(with: blogId)
            return (
                blog.username,
                blog.dotComID,
                blog.account?.authToken,
                try blog.getUrl(),
            )
        }

        let siteUsername: String
        if let username {
            siteUsername = username
        } else if let dotComId, let dotComAuthToken {
            let site = WordPressSite(
                blogId: blogId,
                siteURL: siteURL,
                flavor: .dotCom(
                    WordPressSite.DotComCredentials(
                        siteId: dotComId.intValue,
                        oAuthToken: dotComAuthToken,
                        applicationPassword: nil
                    )
                )
            )
            let client = WordPressClientFactory.shared.instance(for: site)
            siteUsername = try await client.api.users.retrieveMeWithEditContext().data.username
            try await coreDataStack.performAndSave { context in
                let blog = try context.existingObject(with: blogId)
                blog.username = siteUsername
            }
        } else {
            throw ApplicationPasswordRepositoryError.usernameNotFound
        }

        return siteUsername
    }
}

private extension Blog {
    func asApplicationPasswordOwners() -> [ApplicationPasswordOwner] {
        var owners = [ApplicationPasswordOwner]()
        if let account, let siteId = dotComID?.intValue {
            owners.append(.dotCom(username: account.username, siteId: siteId))
        }
        if let username, let url {
            owners.append(.selfHosted(username: username, site: url))
        }
        return owners
    }
}

// Since all application passwords are saved in one entry, it's very easy to overwrite them when multiple writes happen at the same time.
// We use an `actor` type here and expose individual write functions to avoid that problem.
private actor ApplicationPasswordStorage {
    // IMPORTANT: DO NOT CHANGE these values.
    private let username = "ApplicationPasswords"
    private let service = "com.automattic.sites.ApplicationPasswords"

    let keychain: KeychainAccessible

    init(keychain: KeychainAccessible) {
        self.keychain = keychain
    }

    func save(_ entry: Entry) throws {
        var entries = getAll()
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
        try saveAll(entries)
    }

    func delete(_ passwords: [ApplicationPassword]) throws {
        guard !passwords.isEmpty else { return }

        let uuids = passwords.reduce(into: Set()) { $0.insert($1.uuid) }
        var entries = getAll()
        entries.removeAll { uuids.contains($0.password.uuid) }
        try saveAll(entries)
    }

    func getAll() -> [Entry] {
        guard let value = try? keychain.getPassword(for: username, serviceName: service) else {
            return []
        }

        return (try? JSONDecoder().decode([Entry].self, from: Data(value.utf8))) ?? []
    }

    private func saveAll(_ entries: [Entry]) throws {
        let data = try JSONEncoder().encode(entries)
        try keychain.setPassword(for: username, to: String(data: data, encoding: .utf8), serviceName: service)
    }
}

extension ApplicationPasswordStorage {
    func passwords(belongTo owners: [ApplicationPasswordOwner]) -> [ApplicationPassword] {
        getAll()
            // This nested loop should not have too much negative impact on performance, since `owners` is a short list (2 elements).
            .filter { $0.owners.contains { owners.contains($0) } }
            .map { $0.password }
    }
}

enum ApplicationPasswordRepositoryError: LocalizedError {
    case usernameNotFound
    case restApiInaccessible
    case insecureConnection
    case authorizationHeaderBlocked
    case unknown

    var errorDescription: String? {
        switch self {
        case .usernameNotFound:
            return NSLocalizedString(
                "applicationPasswordRepository.error.usernameNotFound",
                value: "Unable to find username for the site",
                comment: "Error message when the username cannot be found for application password creation"
            )
        case .insecureConnection:
            return NSLocalizedString(
                "applicationPasswordRepository.error.insecureConnection",
                value: "The site uses an unencrypted connection (HTTP).",
                comment:
                    "Error message when application password creation is skipped because the site uses an insecure HTTP connection"
            )
        case .restApiInaccessible:
            return NSLocalizedString(
                "applicationPasswordRepository.error.restApiInaccessible",
                value: "Unable to access the site's REST API",
                comment: "Error message when the site's REST API is not accessible for application password creation"
            )
        case .authorizationHeaderBlocked:
            return NSLocalizedString(
                "applicationPasswordRepository.error.authorizationHeaderBlocked",
                value:
                    "Your server is blocking sign-in with application passwords. Contact your hosting provider for help.",
                comment:
                    "Error message when a site's server blocks application password authentication by not passing the HTTP Authorization header to WordPress."
            )
        case .unknown:
            return NSLocalizedString(
                "applicationPasswordRepository.error.unknown",
                value: "Unable to create application password",
                comment: "Error message when application password creation fails for unknown reasons"
            )
        }
    }
}

// MARK: - Keychain data storage

/// IMPORTANT: Changing properties in the following types means we may need to migrate the stored data to the new type.
private struct Entry: Codable, Identifiable {
    var password: ApplicationPassword
    var owners: [ApplicationPasswordOwner]

    var id: String {
        password.uuid
    }
}

private struct ApplicationPassword: Codable {
    var uuid: String
    var password: String
}

private enum ApplicationPasswordOwner: Codable, Hashable {
    case dotCom(username: String, siteId: Int)
    case selfHosted(username: String, site: String)
}

private struct PasswordValidation {
    var siteURL: URL
    var apiRootURL: ParsedUrl
    var validPassword: ApplicationPassword?
    /// Stored passwords the site answered with a 401, which are still in the store. Empty when
    /// `validPassword` is not nil, because the rejected ones are deleted in that case.
    var rejectedPasswords: [ApplicationPassword]
}

private struct AuthorizationHeaderBlockedStore {
    private static let defaultsKey = "ApplicationPasswordRepository.authorizationHeaderBlockedSiteURLs"

    private let userDefaults: UserPersistentRepository

    init(userDefaults: UserPersistentRepository) {
        self.userDefaults = userDefaults
    }

    func contains(_ siteURL: URL) -> Bool {
        blockedSiteKeys().contains(Self.normalizedSiteKey(for: siteURL))
    }

    @discardableResult
    func insert(_ siteURL: URL) -> Bool {
        var keys = blockedSiteKeys()
        let (inserted, _) = keys.insert(Self.normalizedSiteKey(for: siteURL))
        guard inserted else { return false }
        userDefaults.set(keys.sorted(), forKey: Self.defaultsKey)
        return true
    }

    @discardableResult
    func remove(_ siteURL: URL) -> Bool {
        var keys = blockedSiteKeys()
        guard keys.remove(Self.normalizedSiteKey(for: siteURL)) != nil else { return false }
        if keys.isEmpty {
            userDefaults.removeObject(forKey: Self.defaultsKey)
        } else {
            userDefaults.set(keys.sorted(), forKey: Self.defaultsKey)
        }
        return true
    }

    private func blockedSiteKeys() -> Set<String> {
        Set(userDefaults.array(forKey: Self.defaultsKey) as? [String] ?? [])
    }

    static func normalizedSiteKey(for url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return url.absoluteString.lowercased()
        }

        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        if (components.scheme == "https" && components.port == 443)
            || (components.scheme == "http" && components.port == 80)
        {
            components.port = nil
        }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        while components.path.hasSuffix("/") {
            components.path.removeLast()
        }

        return components.string ?? url.absoluteString.lowercased()
    }
}

private enum AuthorizationHeaderProbe {
    case reachedWordPress
    case stillBlocked
    case inconclusive
}

private enum IssuedPasswordVerification {
    case accepted
    case authorizationHeaderBlocked
    /// The check failed in a way that does not show whether the password works.
    case inconclusive
}

private extension URL {
    func hasSameOrigin(as other: URL) -> Bool {
        guard let lhsScheme = scheme?.lowercased(),
            let rhsScheme = other.scheme?.lowercased(),
            lhsScheme == rhsScheme,
            let lhsHost = host?.lowercased(),
            let rhsHost = other.host?.lowercased(),
            lhsHost == rhsHost
        else {
            return false
        }

        let defaultPort: Int? =
            switch lhsScheme {
            case "https": 443
            case "http": 80
            default: nil
            }
        return (port ?? defaultPort) == (other.port ?? defaultPort)
    }
}

private enum WaitResult {
    case success(ApplicationPassword)
    case failure(Error)
    case restart
}
