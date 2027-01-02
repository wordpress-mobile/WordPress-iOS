import Foundation
import SwiftUI
import WordPressData
import WordPressCore
import WordPressShared
import WordPressUI

struct ApplicationPasswordRequiredView<Content: View>: View {
    private let blog: Blog
    private let localizedFeatureName: String
    private let source: String
    @Environment(\.openURL) private var openURL
    @State private var site: WordPressSite?
    @State private var showLoading: Bool = true
    @State private var isLoaded: Bool = false
    @State private var unavailableAlert: ApplicationPasswordsUnavailableAlert?
    @StateObject private var migrationState = ApplicationPasswordMigrationState()
    private let builder: (WordPressClient) -> Content

    weak var presentingViewController: UIViewController?

    init(
        blog: Blog,
        localizedFeatureName: String,
        source: String,
        presentingViewController: UIViewController,
        @ViewBuilder content: @escaping (WordPressClient) -> Content
    ) {
        self.blog = blog
        self.localizedFeatureName = localizedFeatureName
        self.source = source
        self.presentingViewController = presentingViewController
        self.builder = content
    }

    var body: some View {
        VStack {
            if blog.isHostedAtWPcom && !blog.isAtomic {
                EmptyStateView(Strings.unsupported, systemImage: "exclamationmark.triangle.fill")
            } else if showLoading {
                ProgressView()
            } else if let site {
                builder(WordPressClientFactory.shared.instance(for: site))
            } else {
                RestApiUpgradePrompt(localizedFeatureName: localizedFeatureName) {
                    startMigration()
                }
                .onAppear {
                    migrationState.isOnScreen = true
                    WPAnalytics.track(
                        .applicationPasswordMigrationPrompted,
                        properties: ["source": source],
                        blog: blog
                    )
                }
                .onDisappear {
                    migrationState.isOnScreen = false
                }
                .background {
                    HostingViewControllerReader { viewController in
                        migrationState.hostingViewController = viewController
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .alert(
                    unavailableAlert?.title ?? "",
                    isPresented: Binding(
                        get: { unavailableAlert != nil },
                        set: { isPresented in
                            if !isPresented {
                                unavailableAlert = nil
                            }
                        }
                    ),
                    presenting: unavailableAlert
                ) { alert in
                    Button(ApplicationPasswordsUnavailableAlert.learnMoreButtonTitle) {
                        openURL(alert.learnMoreURL)
                    }
                    Button(SharedStrings.Button.ok, role: .cancel) {}
                } message: { alert in
                    Text(alert.message)
                }
            }
        }
        .task {
            // This code block should only execute once, like `viewDidLoad`.

            guard !isLoaded else { return }
            isLoaded = true

            showLoading = true
            defer { showLoading = false }

            updateSite()
            await attemptToCreatePasswordIfNeeded()
        }
    }

    private func attemptToCreatePasswordIfNeeded() async {
        guard self.site == nil else { return }

        do {
            let repository = ApplicationPasswordRepository.shared
            try await repository.createPasswordIfNeeded(for: TaggedManagedObjectID(blog))

            WPAnalytics.track(
                .applicationPasswordCreated,
                properties: ["source": "auto_migration", "success": "true"],
                blog: blog
            )

            updateSite()
        } catch {
            WPAnalytics.track(
                .applicationPasswordCreated,
                properties: [
                    "source": "auto_migration",
                    "success": "false",
                    "error": "\(type(of: error))"
                ] as [String: Any],
                blog: blog
            )
            Loggers.app.error("Failed to create an application password: \(error)")
        }
    }

    @MainActor
    private func startMigration() {
        // Capture the state object before awaiting so the flag is always cleared
        // even if SwiftUI removes the view while sign-in is still in flight.
        let state = migrationState
        guard !state.isSigningIn else { return }
        state.isSigningIn = true

        Task {
            defer { state.isSigningIn = false }
            await migrate(migrationState: state)
        }
    }

    @MainActor
    private func migrate(migrationState: ApplicationPasswordMigrationState) async {
        guard let presenter = presentingViewController else { return }

        guard let url = try? blog.getUrlString() else {
            Notice(title: Strings.siteUrlNotFoundError).post()
            return
        }

        do {
            // Get an application password for the given site.
            let authenticator = SelfHostedSiteAuthenticator()
            let _ = try await authenticator.signIn(
                site: url,
                from: presenter,
                context: .reauthentication(TaggedManagedObjectID(blog), username: blog.username)
            )

            WPAnalytics.track(
                .applicationPasswordCreated,
                properties: ["source": "migration", "success": "true"],
                blog: blog
            )

            // Modify the `site` variable to display the intended feature.
            updateSite()
        } catch {
            WPAnalytics.track(
                .applicationPasswordCreated,
                properties: [
                    "source": "migration",
                    "success": "false",
                    "error": "\(type(of: error))"
                ] as [String: Any],
                blog: blog
            )
            if let alert = ApplicationPasswordsUnavailableAlert.content(for: error) {
                if migrationState.canPresentAlert {
                    unavailableAlert = alert
                } else {
                    Notice(title: alert.title, message: alert.message).post()
                }
            } else {
                Notice(error: error).post()
            }
        }
    }

    private func updateSite() {
        // We check that the site has application password credentials to ensure
        // direct wp/v2 API access is available. That's what this view is for.
        if let site = try? WordPressSite(blog: blog), site.applicationPasswordCredentials != nil {
            self.site = site
        }
    }

    enum Strings {
        static var siteUrlNotFoundError: String {
            NSLocalizedString(
                "applicationPasswordMigration.error.siteUrlNotFound",
                value: "Cannot find the current site's url",
                comment: "Error message when the current site's url cannot be found"
            )
        }

        static func userNameMismatch(expected: String) -> String {
            let format = NSLocalizedString(
                "applicationPasswordMigration.error.usernameMismatch",
                value: "You need to sign in with user \"%@\"",
                comment:
                    "Error message when the username does not match the signed-in user. The first argument is the currently signed in user's user login name"
            )
            return String(format: format, expected)
        }

        static var unsupported: String {
            NSLocalizedString(
                "applicationPasswordMigration.error.unsupported",
                value:
                    "WordPress.com sites are managed through your WordPress.com account, so application passwords aren't available.",
                comment: "Message shown when a WordPress.com site can't use Application Passwords"
            )
        }
    }
}

@MainActor
final class ApplicationPasswordMigrationState: ObservableObject {
    var isSigningIn = false
    var isOnScreen = false
    weak var hostingViewController: UIViewController?

    /// Returns `true` only when the prompt is on screen and no ancestor in its
    /// container hierarchy is presenting another view controller (such as an
    /// iPad sidebar form sheet), so SwiftUI's alert presentation will not be
    /// refused by UIKit.
    var canPresentAlert: Bool {
        guard isOnScreen else { return false }
        guard let hostingViewController else { return true }
        return Self.canPresentAlert(from: hostingViewController)
    }

    private static func canPresentAlert(from viewController: UIViewController) -> Bool {
        var current: UIViewController? = viewController
        while let controller = current {
            if controller.presentedViewController != nil {
                return false
            }
            current = controller.parent
        }
        return true
    }
}

/// Resolves the prompt's nearest containing `UIViewController` without adding
/// visible UI or affecting hit testing or accessibility.
private struct HostingViewControllerReader: UIViewControllerRepresentable {
    let onResolve: @MainActor (UIViewController?) -> Void

    func makeUIViewController(context: Context) -> ReaderViewController {
        let controller = ReaderViewController()
        controller.onParentChange = onResolve
        return controller
    }

    func updateUIViewController(_ uiViewController: ReaderViewController, context: Context) {
        uiViewController.onParentChange = onResolve
        onResolve(uiViewController.parent)
    }

    final class ReaderViewController: UIViewController {
        var onParentChange: (@MainActor (UIViewController?) -> Void)?

        override func loadView() {
            let view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            onParentChange?(parent)
        }
    }
}
