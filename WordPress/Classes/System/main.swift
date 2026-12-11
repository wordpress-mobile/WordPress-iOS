import BuildSettingsKit
import Foundation
import SwiftUI
import UIKit

// CI probe: app-only changes should skip package tests while keeping catalog coverage.
let isRunningTests = NSClassFromString("XCTestCase") != nil
let appDelegateClass =
    isRunningTests ? NSStringFromClass(TestingAppDelegate.self) : NSStringFromClass(WordPressAppDelegate.self)

WordPressAppDelegate.bootstrapLogging()

#if UI_TEST_HTTP_FIXTURES
// The app delegate creates `URLSession`s as soon as it's initialized, and a session that exists
// before the fixtures are installed sends its requests to the network.
UITestConfigurator.serveHTTPFixturesIfNeeded()
#endif

// The secrets MUST be configured before the app launches.
//
// This is because `BuildSettings` are not propagated through the app via chain injection but accessed via a `static` `current` property for convenience.
// Also for convenience, we assume the secrets not to be nil at runtime, to avoid unwrapping values that we know must be there.
// Therefore, we need to make the secrets available to `BuildSettings` before the app starts.
BuildSettings.configure(secrets: ApiCredentials.toSecrets())

UIApplicationMain(
    CommandLine.argc,
    CommandLine.unsafeArgv,
    nil,
    appDelegateClass
)

final class TestingAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // The test host never builds the app's root view, so the Jetpack features state would otherwise
        // depend on whichever account a test leaves behind. Default to every feature being available.
        JetpackFeaturesRemovalCoordinator.currentAppUIType = .normal
        return true
    }

    /// Opt the unit test host into the UIScene life cycle. iOS 27 removed the legacy
    /// window life cycle, so a plain `UIWindow()` created here crashes the host at launch.
    /// Mirrors `WordPressAppDelegate`'s programmatic scene opt-in.
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        if connectingSceneSession.role == .windowApplication {
            configuration.delegateClass = TestingSceneDelegate.self
        }
        return configuration
    }
}

final class TestingSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else {
            return
        }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIHostingController(rootView: TestingRootView())
        window.makeKeyAndVisible()
        self.window = window
    }
}

private struct TestingRootView: View {
    var body: some View {
        Text("Running unit tests")
    }
}
