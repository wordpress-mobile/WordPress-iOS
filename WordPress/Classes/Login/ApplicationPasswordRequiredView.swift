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
    @State private var site: WordPressSite?
    @State private var showLoading: Bool = true
    @State private var isLoaded: Bool = false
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
                    WPAnalytics.track(
                        .applicationPasswordMigrationPrompted,
                        properties: ["source": source],
                        blog: blog
                    )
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
            await migrate()
        }
    }

    @MainActor
    private func migrate() async {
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
            Notice(error: error).post()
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
private final class ApplicationPasswordMigrationState: ObservableObject {
    var isSigningIn = false
}
