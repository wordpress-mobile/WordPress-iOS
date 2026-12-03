import Testing
import UIKit
import WordPressKit
@testable import WordPress
@testable import WordPressData

@MainActor
final class SignInGateCoordinatorTests {
    private let contextManager = ContextManager.forTesting()
    private let host = RecordingSignInGateHost()
    private let notificationCenter = NotificationCenter()
    private var signInContexts: [WordPressDotComAuthenticator.SignInContext] = []
    /// What the fake sign-in does to the account before it returns.
    private var signInEffect: () -> Void = {}
    /// Keeps the account instance, and with it its test keychain, alive. The context does not retain saved objects,
    /// and a fetch after the instance is released returns a new instance that reads the simulator keychain.
    private var defaultAccount: WPAccount?
    /// Stands in for `UserSettings.defaultDotComUUID`, which other suites change while these tests run.
    private var defaultAccountUUID: String?

    private var mainContext: NSManagedObjectContext {
        contextManager.mainContext
    }

    // MARK: - Showing

    @Test func tokenlessDefaultAccountShowsGateWhenAppUIIsShown() throws {
        try makeDefaultAccount(authToken: nil)
        let coordinator = makeCoordinator()

        coordinator.evaluate(source: .launch)

        #expect(host.shownViewControllers.count == 1)
    }

    @Test func defaultAccountWithTokenDoesNotShowGate() throws {
        try makeDefaultAccount(authToken: "token")
        let coordinator = makeCoordinator()

        coordinator.evaluate(source: .launch)

        #expect(host.shownViewControllers.isEmpty)
    }

    @Test func noDefaultAccountNeverShowsGate() {
        let coordinator = makeCoordinator()

        coordinator.evaluate(source: .launch)
        notificationCenter.post(name: .wpAccountRequiresShowingSigninForWPComFixingAuthToken, object: nil)

        #expect(host.shownViewControllers.isEmpty)
    }

    @Test func signInRequestShowsGate() throws {
        try makeDefaultAccount(authToken: nil)
        let coordinator = makeCoordinator()

        notificationCenter.post(name: .wpAccountRequiresShowingSigninForWPComFixingAuthToken, object: nil)

        #expect(host.shownViewControllers.count == 1)
        _ = coordinator
    }

    @Test func triggerWhileGateIsShownDoesNotShowItAgain() throws {
        try makeDefaultAccount(authToken: nil)
        let coordinator = makeCoordinator()

        coordinator.evaluate(source: .launch)
        notificationCenter.post(name: .wpAccountRequiresShowingSigninForWPComFixingAuthToken, object: nil)
        coordinator.evaluate(source: .foreground)

        #expect(host.shownViewControllers.count == 1)
    }

    @Test func triggerShowsGateAgainWhenItIsNoLongerVisible() throws {
        try makeDefaultAccount(authToken: nil)
        let coordinator = makeCoordinator()
        coordinator.evaluate(source: .launch)

        // For example, the gate's window lost its scene.
        host.isSignInGateVisible = false
        coordinator.evaluate(source: .foreground)

        #expect(host.shownViewControllers.count == 2)
    }

    // MARK: - Signing in

    @Test func signInUsesTheAccountUserIDAndEmail() async throws {
        try makeDefaultAccount(authToken: nil, userID: 42, email: "user@example.com")
        let coordinator = makeCoordinator()
        coordinator.evaluate(source: .launch)

        try await tapSignIn()

        guard case let .reauthentication(userID, emailHint) = try #require(signInContexts.first) else {
            Issue.record("Unexpected sign-in context: \(signInContexts)")
            return
        }
        #expect(userID == 42)
        #expect(emailHint == "user@example.com")
    }

    @Test func signInThatLeavesTheAccountTokenlessKeepsGate() async throws {
        // The user cancelled, or a late rejection of the previous token cleared the new one while the sign-in
        // finished.
        try makeDefaultAccount(authToken: nil)
        let coordinator = makeCoordinator()
        coordinator.evaluate(source: .launch)

        try await tapSignIn()

        #expect(signInContexts.count == 1)
        #expect(host.dismissCount == 0)
    }

    @Test func signInThatStoresATokenDismissesGate() async throws {
        // Whether or not the sign-in then fails, for example to load the account's sites.
        let account = try makeDefaultAccount(authToken: nil)
        let coordinator = makeCoordinator()
        coordinator.evaluate(source: .launch)
        signInEffect = { account.authToken = "new-token" }

        try await tapSignIn()

        #expect(host.dismissCount == 1)
    }

    @Test func newTokenForDefaultAccountDismissesGate() throws {
        let account = try makeDefaultAccount(authToken: nil)
        let coordinator = makeCoordinator()
        coordinator.evaluate(source: .launch)

        account.authToken = "new-token"
        notificationCenter.post(name: .wpAccountDefaultWordPressComAccountChanged, object: account)

        #expect(host.dismissCount == 1)
    }

    // MARK: - Logging out

    @Test func loggingOutDismissesGate() throws {
        try makeDefaultAccount(authToken: nil)
        let coordinator = makeCoordinator(logOut: { [weak self, notificationCenter] in
            self?.defaultAccountUUID = nil
            notificationCenter.post(name: .wpAccountDefaultWordPressComAccountChanged, object: nil)
        })
        coordinator.evaluate(source: .launch)

        try gateViewModel().logOutTapped()

        #expect(host.dismissCount == 1)
    }

    @Test func loggingOutAsksForConfirmationFirst() throws {
        try makeDefaultAccount(authToken: nil)
        var logOutCount = 0
        var confirmations: [@MainActor () -> Void] = []
        let coordinator = makeCoordinator(
            logOut: { logOutCount += 1 },
            confirmLogOut: { _, logOut in confirmations.append(logOut) }
        )
        coordinator.evaluate(source: .launch)

        try gateViewModel().logOutTapped()

        // Until the user confirms, as when they cancel, the gate stays and nothing is logged out.
        #expect(confirmations.count == 1)
        #expect(logOutCount == 0)
        #expect(host.dismissCount == 0)

        let confirm = try #require(confirmations.first)
        confirm()

        #expect(logOutCount == 1)
    }

    @Test func loggingOutWhileSigningInDoesNothing() async throws {
        try makeDefaultAccount(authToken: nil)
        var logOutCount = 0
        let coordinator = makeCoordinator(logOut: { logOutCount += 1 })
        coordinator.evaluate(source: .launch)
        let viewModel = try gateViewModel()

        let signIn = viewModel.signInTapped()
        viewModel.logOutTapped()
        await signIn?.value

        #expect(logOutCount == 0)
        #expect(host.dismissCount == 0)
    }

    @Test func accountChangeWithAccountObjectKeepsGate() throws {
        let account = try makeDefaultAccount(authToken: nil)
        let coordinator = makeCoordinator()
        coordinator.evaluate(source: .launch)

        notificationCenter.post(name: .wpAccountDefaultWordPressComAccountChanged, object: account)

        #expect(host.dismissCount == 0)
    }

    // MARK: - Request errors

    @Test func invalidTokenErrorIsHandled() throws {
        // The invalid-token handler clears the token after the error is reported.
        try makeDefaultAccount(authToken: "token")

        #expect(handlesRequestError(.invalidToken))
    }

    @Test func authorizationRequiredErrorWithTokenIsNotHandled() throws {
        // For example, the account may not perform the action. The caller shows its error.
        try makeDefaultAccount(authToken: "token")

        #expect(!handlesRequestError(.authorizationRequired))
    }

    @Test func authorizationRequiredErrorWithoutTokenIsHandled() throws {
        try makeDefaultAccount(authToken: nil)

        #expect(handlesRequestError(.authorizationRequired))
    }

    @Test func authorizationRequiredErrorWithoutDefaultAccountIsNotHandled() {
        #expect(!handlesRequestError(.authorizationRequired))
    }

    @Test func otherErrorsAreNotHandled() throws {
        try makeDefaultAccount(authToken: nil)

        #expect(!handlesRequestError(.unknown))
    }

    // MARK: - Helpers

    private func makeCoordinator(
        logOut: @escaping @MainActor () -> Void = {},
        confirmLogOut: @escaping SignInGateViewModel.ConfirmLogOut = { _, logOut in logOut() }
    ) -> SignInGateCoordinator {
        let coordinator = SignInGateCoordinator(
            host: host,
            coreDataStack: contextManager,
            defaultAccountUUID: { [weak self] in self?.defaultAccountUUID },
            signIn: { [weak self] _, context in
                self?.signInContexts.append(context)
                self?.signInEffect()
            },
            logOut: logOut,
            confirmLogOut: confirmLogOut
        )
        coordinator.startObserving(notificationCenter: notificationCenter)
        return coordinator
    }

    @discardableResult
    private func makeDefaultAccount(
        authToken: String?,
        userID: Int = 1,
        email: String = "user@example.com"
    ) throws -> WPAccount {
        let account = WPAccount.fixture(context: mainContext, userID: userID)
        account.authToken = authToken
        account.email = email
        try mainContext.save()
        defaultAccountUUID = account.uuid
        defaultAccount = account
        return account
    }

    private func handlesRequestError(_ code: WordPressComRestApiErrorCode) -> Bool {
        SignInGateCoordinator.handlesRequestError(
            code: code,
            coreDataStack: contextManager,
            defaultAccountUUID: defaultAccountUUID
        )
    }

    private func gateViewModel() throws -> SignInGateViewModel {
        try #require(host.shownViewControllers.last as? SignInGateViewController, "The gate is not shown").viewModel
    }

    private func tapSignIn() async throws {
        try await gateViewModel().signInTapped()?.value
    }
}

private final class RecordingSignInGateHost: SignInGateHost {
    var isSignInGateVisible = false
    private(set) var shownViewControllers: [UIViewController] = []
    private(set) var dismissCount = 0

    func showSignInGate(_ viewController: UIViewController) {
        shownViewControllers.append(viewController)
        isSignInGateVisible = true
    }

    func dismissSignInGate() {
        dismissCount += 1
        isSignInGateVisible = false
    }
}
