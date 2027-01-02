import Foundation
import SwiftUI
import UIKit
import WordPressCore
import WordPressData
import WordPressShared
import WordPressUI

/// Result of checking whether a `Blog` can reach the WordPress core REST API.
///
/// Rules (in order):
/// 1. `WordPressSite(blog:keychain:)` builds -> `.available(site)` (covers
///    Simple, Atomic, Jetpack-connected, and self-hosted sites with an
///    application password).
/// 2. No WordPress.com account and the blog's URL parses ->
///    `.applicationPasswordRequired` (XML-RPC-only self-hosted site, including
///    incomplete application password metadata that the silent attempt can repair).
/// 3. Anything else -> `.failed(error)` (token-less WP.com account, account
///    without dotComID or application password, or unparseable site URL).
enum WordPressCoreRestApiAccess {
    case available(WordPressSite)
    case applicationPasswordRequired
    case failed(Error)

    @MainActor
    static func resolve(
        for blog: Blog,
        keychain: any KeychainAccessible = AppKeychain()
    ) -> WordPressCoreRestApiAccess {
        do {
            let site = try WordPressSite(blog: blog, keychain: keychain)
            return .available(site)
        } catch {
            if blog.account == nil, (try? blog.getUrl()) != nil {
                return .applicationPasswordRequired
            }
            return .failed(error)
        }
    }
}

/// Holds a presenting `UIViewController` weakly so a view value, its
/// `@StateObject` autoclosure, and its state object never retain the presenter.
/// Also allows a UIKit factory to bind a `UIHostingController` as its own
/// presenter right after initialization without creating a retain cycle.
@MainActor
final class WeakViewControllerReference {
    weak var viewController: UIViewController?

    init(_ viewController: UIViewController? = nil) {
        self.viewController = viewController
    }
}

/// Main-actor state machine for `WordPressCoreRestApiRequiredView`.
///
/// Decides once on initialization so a site that already has core REST API
/// access renders its content on the first frame, builds dependencies once per
/// pass, and never transitions backwards once passed.
@MainActor
final class WordPressCoreRestApiGateState<Dependencies>: ObservableObject {
    enum State {
        case passed(Dependencies)
        case applicationPassword(UUID)
        case failure
    }

    enum GateError: Error {
        case missingPresentingViewController
    }

    @Published private(set) var state: State = .failure

    private let blog: Blog
    private let source: String
    private let presenterReference: WeakViewControllerReference
    private let keychain: any KeychainAccessible
    private let makeDependencies: (WordPressSite) throws -> Dependencies

    convenience init(
        blog: Blog,
        source: String,
        presentingViewController: UIViewController?,
        keychain: any KeychainAccessible = AppKeychain(),
        makeDependencies: @escaping (WordPressSite) throws -> Dependencies
    ) {
        self.init(
            blog: blog,
            source: source,
            presenterReference: WeakViewControllerReference(presentingViewController),
            keychain: keychain,
            makeDependencies: makeDependencies
        )
    }

    init(
        blog: Blog,
        source: String,
        presenterReference: WeakViewControllerReference,
        keychain: any KeychainAccessible = AppKeychain(),
        makeDependencies: @escaping (WordPressSite) throws -> Dependencies
    ) {
        self.blog = blog
        self.source = source
        self.presenterReference = presenterReference
        self.keychain = keychain
        self.makeDependencies = makeDependencies
        decide()
    }

    /// Called after the embedded `ApplicationPasswordRequiredView` reports that
    /// application password credentials are now available.
    ///
    /// Re-evaluates only from `WordPressSite(blog:keychain:)` and never returns
    /// to `.applicationPassword`, preventing a loop between the gate and the
    /// embedded prompt view.
    func handleApplicationPasswordAuthorized() {
        guard case .applicationPassword = state else {
            return
        }
        do {
            let site = try WordPressSite(blog: blog, keychain: keychain)
            buildDependencies(for: site)
        } catch {
            enterFailure(error: error)
        }
    }

    /// Called after a view update observes that the presenting view controller
    /// was released while showing the application password prompt.
    func handlePresenterLost() {
        guard case .applicationPassword = state else {
            return
        }
        enterFailure(error: GateError.missingPresentingViewController)
    }

    /// Re-evaluates the full gate decision from the failure state.
    func retry() {
        guard case .failure = state else {
            return
        }
        decide()
    }

    private func decide() {
        switch WordPressCoreRestApiAccess.resolve(for: blog, keychain: keychain) {
        case .available(let site):
            buildDependencies(for: site)
        case .applicationPasswordRequired:
            guard presenterReference.viewController != nil else {
                enterFailure(error: GateError.missingPresentingViewController)
                return
            }
            state = .applicationPassword(UUID())
            Loggers.app.info("Showing application password prompt for feature '\(self.source)'")
        case .failed(let error):
            enterFailure(error: error)
        }
    }

    private func buildDependencies(for site: WordPressSite) {
        do {
            let dependencies = try makeDependencies(site)
            state = .passed(dependencies)
        } catch {
            enterFailure(error: error)
        }
    }

    private func enterFailure(error: Error) {
        state = .failure
        let summary = WordPressErrorLogging.sanitizedSummary(error)
        Loggers.app.error("Core REST API gate failed for feature '\(self.source)': \(summary)")
    }
}

/// Gate view in front of a feature that requires the WordPress core REST API
/// (through either WordPress.com OAuth or a direct application password).
///
/// Shows the feature immediately when core REST access is available, embeds
/// `ApplicationPasswordRequiredView` for XML-RPC-only self-hosted sites, and
/// shows the shared failure view with Retry otherwise.
@MainActor
struct WordPressCoreRestApiRequiredView<Dependencies, Content: View>: View {
    private let blog: Blog
    private let localizedFeatureName: String
    private let source: String
    private let navigationTitle: String
    private let failureMessage: String
    private let presenterReference: WeakViewControllerReference
    private let content: (Dependencies) -> Content
    @StateObject private var state: WordPressCoreRestApiGateState<Dependencies>

    init(
        blog: Blog,
        localizedFeatureName: String,
        source: String,
        presentingViewController: UIViewController?,
        navigationTitle: String,
        failureMessage: String,
        keychain: any KeychainAccessible = AppKeychain(),
        makeDependencies: @escaping (WordPressSite) throws -> Dependencies,
        @ViewBuilder content: @escaping (Dependencies) -> Content
    ) {
        self.init(
            blog: blog,
            localizedFeatureName: localizedFeatureName,
            source: source,
            presenterReference: WeakViewControllerReference(presentingViewController),
            navigationTitle: navigationTitle,
            failureMessage: failureMessage,
            keychain: keychain,
            makeDependencies: makeDependencies,
            content: content
        )
    }

    init(
        blog: Blog,
        localizedFeatureName: String,
        source: String,
        presenterReference: WeakViewControllerReference,
        navigationTitle: String,
        failureMessage: String,
        keychain: any KeychainAccessible = AppKeychain(),
        makeDependencies: @escaping (WordPressSite) throws -> Dependencies,
        @ViewBuilder content: @escaping (Dependencies) -> Content
    ) {
        self.blog = blog
        self.localizedFeatureName = localizedFeatureName
        self.source = source
        self.navigationTitle = navigationTitle
        self.failureMessage = failureMessage
        self.presenterReference = presenterReference
        self.content = content
        self._state = StateObject(
            wrappedValue: WordPressCoreRestApiGateState(
                blog: blog,
                source: source,
                presenterReference: presenterReference,
                keychain: keychain,
                makeDependencies: makeDependencies
            )
        )
    }

    var body: some View {
        switch state.state {
        case .passed(let dependencies):
            content(dependencies)
        case .applicationPassword(let promptID):
            if let presenter = presenterReference.viewController {
                ApplicationPasswordRequiredView(
                    blog: blog,
                    localizedFeatureName: localizedFeatureName,
                    source: source,
                    presentingViewController: presenter
                ) { _ in
                    AuthorizationReportView {
                        state.handleApplicationPasswordAuthorized()
                    }
                }
                .id(promptID)
                .navigationTitle(navigationTitle)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                failureView
                    .onAppear {
                        state.handlePresenterLost()
                    }
            }
        case .failure:
            failureView
        }
    }

    private var failureView: some View {
        EmptyStateView.failure(
            error: FailureMessageError(errorDescription: failureMessage),
            onRetry: {
                state.retry()
            }
        )
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Bridges the embedded `ApplicationPasswordRequiredView` back to the gate's
/// state object without mutating state during a view update or showing feature
/// content inside the prompt view.
private struct AuthorizationReportView: View {
    let onAppear: () -> Void

    var body: some View {
        ProgressView()
            .onAppear(perform: onAppear)
    }
}

private struct FailureMessageError: LocalizedError {
    let errorDescription: String?
}
