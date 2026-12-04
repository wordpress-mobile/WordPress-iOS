import AuthenticationServices
import Foundation
import UIKit
import SVProgressHUD
import WordPressData
import WordPressShared
import WordPressKit
import BuildSettingsKit
@preconcurrency import Combine
import WordPressSharedUI

/// Log in or sign up a WordPress.com account via web.
///
/// API doc: https://developer.wordpress.com/docs/oauth2/
struct WordPressDotComAuthenticator {
    enum SignInContext {
        // Sign in to the app with a WordPress.com account.
        // Using this context results in automatically reloading the app to display an site in the account.
        case `default`
        // Sign in to an existing account.
        // This is typically used when the app needs to get a new OAuth token because the current one becomes invalid.
        // The account is identified by its WordPress.com user ID. The email only prefills the login form, because
        // the stored email can be outdated: the user may have changed it after the app last synced account details.
        case reauthentication(userID: NSNumber?, emailHint: String?)
        // Connect a site to Jetpack or sign in to an already connected site.
        case jetpackSite(accountEmail: String?)
        // Sign in from the support screen, which needs a WordPress.com account.
        // Unlike `default`, the app isn't reloaded, so the user stays on the support screen.
        case support

        func accountEmail(in context: NSManagedObjectContext) -> String? {
            switch self {
            case .default, .support:
                return nil
            case let .reauthentication(_, email), let .jetpackSite(email):
                return email
            }
        }
    }

    enum AuthenticationError: Error {
        case invalidCallbackURL
        case loginDenied(message: String)
        case loginAgainRejected
        case obtainAccessToken
        case urlError(URLError)
        case parsing(DecodingError)
        case cancelled
        case unknown(Error)
    }

    enum SignInError: Error {
        case authentication(AuthenticationError)
        case fetchUser(Error)
        /// The user signed in to a different account than the one the context expects. `expectedEmail` is the
        /// expected account's email, if known.
        case mismatchedAccount(expectedEmail: String?)
        case alreadySignedIn(signedInAccountEmail: String)
        case loadingSites(Error)
        case ageRestricted
    }

    private static let callbackNotification = Foundation.Notification.Name(
        rawValue: "WordPressDotComAuthenticatorCallbackURL"
    )

    /// A WordPress.com bearer token passed as the `-wpcom-token` launch argument, used to sign a
    /// Simulator in without the web flow. Falls back to the legacy `-ui-test-wpcom-token` argument.
    static var launchArgumentToken: String? {
        let defaults = UserDefaults.standard
        return defaults.string(forKey: "wpcom-token") ?? defaults.string(forKey: "ui-test-wpcom-token")
    }

    static func redirectURI(for scheme: String) -> String {
        "\(scheme)://oauth2-callback"
    }

    static func handleAppOpeningURL(_ url: URL, appURLScheme: String = BuildSettings.current.appURLScheme) -> Bool {
        guard url.scheme == appURLScheme, url.absoluteString.hasPrefix(redirectURI(for: appURLScheme)) else {
            return false
        }

        NotificationCenter.default.post(name: callbackNotification, object: url)
        return true
    }

    let redirectURIScheme: String
    private let coreDataStack: CoreDataStack
    private let showProgressHUD: Bool
    private let authenticator: ((URL) throws(AuthenticationError) -> URL)?
    private let waitForFeatureFlags: @MainActor () async -> Void
    private let ageRequirementController: AgeRequirementAccessControlling?

    private let clientId: String
    private let clientSecret: String

    @MainActor
    private var ageRequirement: AgeRequirementAccessControlling {
        ageRequirementController ?? AgeRequirementCoordinator.shared
    }

    init(
        coreDataStack: CoreDataStack = ContextManager.shared,
        showProgressHUD: Bool = true,
        authenticator: ((URL) throws(AuthenticationError) -> URL)? = nil,
        ageRequirementController: AgeRequirementAccessControlling? = nil,
        redirectURIScheme: String = BuildSettings.current.appURLScheme,
        clientId: String = BuildSettings.current.secrets.oauth.client,
        clientSecret: String = BuildSettings.current.secrets.oauth.secret,
        waitForFeatureFlags: @escaping @MainActor () async -> Void = WordPressDotComAuthenticator
            .waitForSignInFeatureFlags
    ) {
        self.coreDataStack = coreDataStack
        self.showProgressHUD = showProgressHUD
        self.authenticator = authenticator
        self.waitForFeatureFlags = waitForFeatureFlags
        self.ageRequirementController = ageRequirementController
        self.redirectURIScheme = redirectURIScheme
        self.clientId = clientId
        self.clientSecret = clientSecret
    }

    /// Sign in WP.com account.
    ///
    /// - Parameters:
    ///   - email: When provided, the signed-in account must be the account with the given email address.
    @MainActor
    func signIn(
        from viewController: UIViewController,
        context: SignInContext
    ) async -> TaggedManagedObjectID<WPAccount>? {
        guard !ageRequirement.refuseSignInIfRestricted(from: viewController) else {
            return nil
        }
        WPAnalytics.track(.wpcomWebSignIn, properties: ["stage": "start"])
        do {
            let account = try await attemptSignIn(from: viewController, context: context)
            WPAnalytics.track(.wpcomWebSignIn, properties: ["stage": "success"])
            return account
        } catch {
            present(error, from: viewController)
            WPAnalytics.track(.wpcomWebSignIn, properties: ["stage": "error", "error": "\(error)"])
            return nil
        }
    }

    /// Sign in WP.com account.
    ///
    /// - SeeAlso: `signIn`
    ///
    /// - Parameters:
    ///   - email: When provided, the signed-in account must be the account with the given email address.
    @MainActor
    func attemptSignIn(
        from viewController: UIViewController,
        context: SignInContext
    ) async throws(SignInError) -> TaggedManagedObjectID<WPAccount> {
        let defaultAccount = try? WPAccount.lookupDefaultWordPressComAccount(in: coreDataStack.mainContext)
        let hasAlreadySignedIn = defaultAccount != nil

        let token: String
        do {
            if let tokenLaunchArgument = Self.launchArgumentToken {
                token = tokenLaunchArgument
            } else {
                token = try await authenticate(
                    from: viewController,
                    prefersEphemeralWebBrowserSession: hasAlreadySignedIn,
                    accountEmail: context.accountEmail(in: coreDataStack.mainContext)
                )
            }
        } catch {
            throw .authentication(error)
        }

        if showProgressHUD {
            SVProgressHUD.show()
        }
        defer {
            if showProgressHUD {
                SVProgressHUD.dismiss()
            }
        }

        // Fetch WP.com account details
        let user: RemoteUser
        do {
            let service = AccountServiceRemoteREST(
                wordPressComRestApi: WordPressComRestApi.defaultApi(
                    oAuthToken: token,
                    userAgent: WPUserAgent.wordPress()
                )
            )
            user = try await withCheckedThrowingContinuation { continuation in
                service.getAccountDetails(
                    success: { continuation.resume(returning: $0!) },
                    failure: { continuation.resume(throwing: $0!) }
                )
            }
        } catch {
            throw .fetchUser(error)
        }

        // Make sure the signed-in account is the expected one.
        switch context {
        case .default, .support:
            break
        case let .reauthentication(userID, emailHint):
            if let userID, user.userID != userID {
                throw .mismatchedAccount(expectedEmail: emailHint)
            }
        case let .jetpackSite(email):
            if let email, user.email != email {
                throw .mismatchedAccount(expectedEmail: email)
            }
        }

        if let defaultAccount,
            !Self.isSameUser(user, as: defaultAccount),
            let defaultAccountEmail = defaultAccount.email
        {
            throw .alreadySignedIn(signedInAccountEmail: defaultAccountEmail)
        }

        // Re-check right before persisting: the restriction can arrive while the sign-in flow is in progress.
        guard !ageRequirement.refuseSignInIfRestricted(from: viewController) else {
            throw .ageRestricted
        }

        // Save the signed-in account details (and sites) into Core Data.
        let accountID: TaggedManagedObjectID<WPAccount>
        do {
            let isJetpackLogin: Bool
            if case .jetpackSite = context {
                isJetpackLogin = true
            } else {
                isJetpackLogin = false
            }

            let service = WordPressComSyncService(coreDataStack: coreDataStack)
            accountID = try await service.syncWPCom(remoteUser: user, authToken: token, isJetpackLogin: isJetpackLogin)
        } catch {
            Loggers.app.error("Failed to syncing WP.com account: \(error)")
            throw .loadingSites(error)
        }

        // Saving the account starts a fetch of its feature flags, which can target an account.
        // Wait for it, so the app UI built after sign-in doesn't use the signed-out values.
        await waitForFeatureFlags()

        // Post a notification if the current signed-in account is set as the default account.
        // Several parts of the app (My Sites, widgets, shortcuts, sidebar) observe this
        // notification to react to a completed sign-in.
        if case .default = context {
            let notification = Foundation.Notification.Name(
                rawValue: WordPressAuthenticationManager.WPSigninDidFinishNotification
            )
            let newAccount = try? coreDataStack.mainContext.existingObject(with: accountID)
            NotificationCenter.default.post(name: notification, object: newAccount)
        }

        return accountID
    }

    /// How long a sign-in waits for the new account's feature flags.
    static let featureFlagsTimeout: TimeInterval = 2

    /// Waits for the feature-flag fetch that saving the account started (`WordPressAppDelegate`),
    /// rather than starting another.
    @MainActor
    static func waitForSignInFeatureFlags() async {
        await WordPressAppDelegate.shared?.waitForSignInFeatureFlags(timeout: featureFlagsTimeout)
    }

    /// Compares user IDs, because the email of an account can change on WordPress.com. Falls back to the email for
    /// an account stored without a user ID.
    private static func isSameUser(_ user: RemoteUser, as account: WPAccount) -> Bool {
        if let userID = account.userID {
            return user.userID == userID
        }
        return user.email == account.email
    }

    func present(_ error: SignInError, from viewController: UIViewController) {
        guard let alertMessage = error.alertMessage else { return }

        let alert = UIAlertController(
            title: NSLocalizedString("generic.error.title", value: "Error", comment: "A generic title for an error"),
            message: alertMessage,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: SharedStrings.Button.close, style: .cancel, handler: nil))
        viewController.present(alert, animated: true)
    }

    /// Get an OAuth access token from WP.com authentication.
    ///
    /// This method does not have any side effect to the app. No data will be stored as a result of successful or failed WP.com sign in.
    ///
    /// - SeeAlso `signIn`
    func authenticate(
        from viewController: UIViewController,
        prefersEphemeralWebBrowserSession: Bool,
        accountEmail: String? = nil,
        recoverDenyAccess: Bool = true
    ) async throws(AuthenticationError) -> String {
        let redirectURI = Self.redirectURI(for: redirectURIScheme)

        var queries: [String: Any] = [
            "client_id": clientId,
            "redirect_uri": redirectURI,
            "response_type": "code",
            "scope": "global"
        ]
        if let accountEmail {
            queries["user_email"] = accountEmail
        }

        // Using `HTTPRequestBuilder` instead of `URLQueryItem` to encode query string because `URLQueryItem` does not
        // encode "+" (which may present in user's email). WP.com treat "+" in URL query as a whitespace, which cause
        // the login page to prepopulate the email address incorrectly, i.e. "foo+bar@baz.com" shows as "foo bar@baz.com"
        let authorizeEndpoint = URL(string: "https://public-api.wordpress.com/oauth2/authorize")!
        let authorizeURL = try? HTTPRequestBuilder(url: authorizeEndpoint).query(queries).build().url
        guard let authorizeURL else { throw .urlError(URLError(.badURL)) }

        let callbackURL = try await authorize(
            from: viewController,
            url: authorizeURL,
            prefersEphemeralWebBrowserSession: prefersEphemeralWebBrowserSession,
            redirectURI: redirectURI
        )

        do {
            return try await handleAuthorizeCallbackURL(
                callbackURL,
                clientId: clientId,
                clientSecret: clientSecret,
                redirectURI: redirectURI
            )
        } catch {
            if case .loginDenied = error, recoverDenyAccess {
                return try await self.recoverLoginDeniedError(
                    viewController: viewController,
                    accountEmail: accountEmail
                )
            } else {
                throw error
            }
        }
    }

    @MainActor
    private func authorize(
        from viewController: UIViewController,
        url authorizeURL: URL,
        prefersEphemeralWebBrowserSession: Bool,
        redirectURI: String
    ) async throws(AuthenticationError) -> URL {
        if let authenticator {
            return try authenticator(authorizeURL)
        }

        class CancellableHolder: Cancellable, @unchecked Sendable {
            var cancellable: AnyCancellable?

            func cancel() {
                cancellable?.cancel()
                cancellable = nil
            }
        }
        let cancellable = CancellableHolder()

        // When the login account is unverified, the user receives an email with a login link. Opening the login link takes
        // the user to Safari, where they can authorize/deny the OAuth request. After authorization/denial, the website
        // opens the app via the OAuth callback URL. In this scenario, the callback URL is received by the open URL
        // delegate method instead of the ASWebAuthenticationSession instance.
        let callbackURLViaOpenAppURL = NotificationCenter.default
            .publisher(for: Self.callbackNotification)
            .compactMap {
                if let url = $0.object as? URL {
                    return url
                }
                return nil
            }
            .filter { (url: URL) in
                url.absoluteString.hasPrefix(redirectURI)
            }
            .setFailureType(to: AuthenticationError.self)
            .first()

        let callbackURLViaWebAuthenticationSession = PassthroughSubject<URL, AuthenticationError>()
        let provider = WebAuthenticationPresentationAnchorProvider(anchor: viewController.view.window ?? UIWindow())
        let session = ASWebAuthenticationSession(url: authorizeURL, callbackURLScheme: redirectURIScheme) {
            url,
            error in
            if let url {
                callbackURLViaWebAuthenticationSession.send(url)
                callbackURLViaWebAuthenticationSession.send(completion: .finished)
            } else {
                Loggers.app.warning("Error from authentication session: \(String(describing: error))")
                callbackURLViaWebAuthenticationSession.send(completion: .failure(.cancelled))
            }
        }
        session.prefersEphemeralWebBrowserSession = prefersEphemeralWebBrowserSession
        session.presentationContextProvider = provider
        session.start()

        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    cancellable.cancellable =
                        Publishers.Merge(callbackURLViaOpenAppURL, callbackURLViaWebAuthenticationSession)
                        .first()
                        .sink(
                            receiveCompletion: { [session] in
                                session.cancel()

                                if case let .failure(error) = $0 {
                                    continuation.resume(throwing: error)
                                }
                            },
                            receiveValue: { url in
                                continuation.resume(returning: url)
                            }
                        )
                }
            } onCancel: { [session] in
                session.cancel()
                cancellable.cancel()
            }
        } catch {
            // We can't get the `AuthenticationError` type from the syntax level, because
            // the `withTaskCancellationHandler` and `withCheckedThrowingContinuation` functions are not updated to
            // support typed throw. But the error can only be `AuthenticationError` at runtime.
            wpAssert(error is AuthenticationError)
            throw (error as? AuthenticationError) ?? .cancelled
        }
    }

    private func handleAuthorizeCallbackURL(
        _ url: URL,
        clientId: String,
        clientSecret: String,
        redirectURI: String
    ) async throws(AuthenticationError) -> String {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems else {
            throw .invalidCallbackURL
        }

        let queryMap: [String: String] = query.reduce(into: [:]) { $0[$1.name] = $1.value }

        guard let code = queryMap["code"] else {
            if queryMap["error"] == "access_denied" {
                let message = Strings.accessDenied
                throw .loginDenied(message: message)
            }
            throw .invalidCallbackURL
        }

        let parameters: [String: String] = [
            "grant_type": "authorization_code",
            "client_id": clientId,
            "client_secret": clientSecret,
            "redirect_uri": redirectURI,
            "code": code
        ]

        let tokenRequest: URLRequest
        do {
            tokenRequest = try HTTPRequestBuilder(url: URL(string: "https://public-api.wordpress.com/oauth2/token")!)
                .method(.post)
                .body(form: parameters)
                .build()
        } catch {
            wpAssertionFailure("Unexpected form encoding error", userInfo: ["error": "\(error)"])
            throw .unknown(error)
        }

        do {
            let urlSession = URLSession.shared
            let (data, _) = try await urlSession.data(for: tokenRequest)

            struct Response: Decodable {
                var accessToken: String
            }

            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let token = try decoder.decode(Response.self, from: data).accessToken

            return token
        } catch let error as URLError {
            throw .urlError(error)
        } catch let error as DecodingError {
            throw .parsing(error)
        } catch {
            Loggers.app.error("Failed to parse token request response: \(error)")
            throw .unknown(error)
        }
    }

    // Present an alert to ask the user to re-authenticate after they tap the "Deny" button.
    private func recoverLoginDeniedError(
        viewController: UIViewController,
        accountEmail: String?
    ) async throws(AuthenticationError) -> String {
        let reLogin = await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                let alert = UIAlertController(
                    title: Strings.loginDeniedTitle,
                    message: Strings.loginDeniedAlertMessage(),
                    preferredStyle: .alert
                )
                alert.addAction(
                    UIAlertAction(title: SharedStrings.Button.close, style: .cancel) { _ in
                        continuation.resume(returning: false)
                    }
                )
                alert.addAction(
                    UIAlertAction(title: Strings.useDifferentAccount, style: .default) { _ in
                        continuation.resume(returning: true)
                    }
                )
                viewController.present(alert, animated: true)
            }
        }

        guard reLogin else {
            throw .loginAgainRejected
        }

        // Use an ephemeral session here to ignore the existing account in Safari and allow user to sign in with whatever account they'd like to use.
        return try await self.authenticate(
            from: viewController,
            prefersEphemeralWebBrowserSession: true,
            accountEmail: accountEmail,
            recoverDenyAccess: false
        )
    }
}

private extension WordPressDotComAuthenticator.SignInError {
    var alertMessage: String? {
        switch self {
        case let .authentication(error):
            return error.alertMessage
        case .fetchUser:
            return Strings.fetchUserError
        case let .mismatchedAccount(expectedEmail):
            return expectedEmail.map(Strings.mismatchedEmail) ?? Strings.mismatchedAccount
        case let .alreadySignedIn(signedInAccountEmail):
            return Strings.alreadySignedIn(signedInAccountEmail)
        case .loadingSites:
            return Strings.loadingSitesError
        case .ageRestricted:
            return nil
        }
    }
}

private extension WordPressDotComAuthenticator.AuthenticationError {
    var alertMessage: String? {
        switch self {
        case .cancelled:
            // `.cancelled` error is thrown when user taps the cancel button in the presented Safari view controller.
            // No need to show an alert for this error.
            return nil
        case .loginAgainRejected:
            // This error is originated from an alert. We don't need to show another alert for the error.
            return nil
        case let .loginDenied(message):
            return message
        case let .urlError(error):
            return error.localizedDescription
        case .invalidCallbackURL, .obtainAccessToken, .parsing, .unknown:
            // These errors are unexpected.
            wpAssertionFailure("WP.com web login failed", userInfo: ["error": "\(self)"])
            return SharedStrings.Error.generic
        }
    }
}

private enum Strings {
    static let accessDenied = NSLocalizedString(
        "wpComLogin.error.accessDenied",
        value: "Access denied. You need to approve to log in to WordPress.com",
        comment: "Error message when user denies access to WordPress.com"
    )
    static let loginDeniedTitle = NSLocalizedString(
        "wpComLogin.loginDenied.title",
        value: "Login Cancelled",
        comment: "Title of alert shown when user cancels WordPress.com login"
    )
    static let loginDeniedMessage = NSLocalizedString(
        "wpComLogin.loginDenied.message",
        value: "You can sign in with a different account if you need a different one. Tap \"%@\" to start.",
        comment: "Message shown when user denies WordPress.com login, offering option to try with different account"
    )
    static let useDifferentAccount = NSLocalizedString(
        "wpComLogin.loginDenied.useDifferentAccount",
        value: "Use Different Account",
        comment: "Button title for signing in with a different WordPress.com account"
    )
    static let fetchUserError = NSLocalizedString(
        "wpComLogin.error.fetchUser",
        value: "Failed to load user details",
        comment: "Error message when failing to load user details during WordPress.com login"
    )
    static let mismatchedEmail = NSLocalizedString(
        "wpComLogin.error.mismatchedEmail",
        value: "Please sign in with email address %@",
        comment:
            "Error message when user signs in with an unexpected email address. The first argument is the expected email address"
    )
    static let mismatchedAccount = NSLocalizedString(
        "wpComLogin.error.mismatchedAccount",
        value: "Please sign in with the WordPress.com account you used before.",
        comment: "Error message when user signs in with a different WordPress.com account than the one the app expects"
    )
    static let alreadySignedIn = NSLocalizedString(
        "wpComLogin.error.alreadySignedIn",
        value: "You have already signed in with email address %@. Please sign out try again.",
        comment:
            "Error message when user signs in with an different account than the account that's alredy signed in. The first argument is the current signed-in account email address"
    )
    static let loadingSitesError = NSLocalizedString(
        "wpComLogin.error.loadingSites",
        value: "Your account's sites cannot be loaded. Please try again later.",
        comment: "Error message when failing to load account's site after signing in"
    )

    static func loginDeniedAlertMessage() -> String {
        String(format: loginDeniedMessage, useDifferentAccount)
    }

    static func mismatchedEmail(_ email: String) -> String {
        String(format: mismatchedEmail, email)
    }

    static func alreadySignedIn(_ email: String) -> String {
        String(format: alreadySignedIn, email)
    }
}
