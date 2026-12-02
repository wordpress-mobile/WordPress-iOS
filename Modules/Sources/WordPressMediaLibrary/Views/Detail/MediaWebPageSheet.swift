import SwiftUI
import UIKit

/// Shows the app's web page controller in a sheet. The controller gets its own
/// navigation controller so its bar buttons and toolbar work.
///
/// The Close button is added here because the web controller only adds its own
/// when UIKit presented its navigation controller directly, which a SwiftUI
/// sheet doesn't do.
struct MediaWebPageSheet: UIViewControllerRepresentable {
    let makeWebPage: () -> UIViewController

    func makeUIViewController(context: Context) -> UINavigationController {
        let page = makeWebPage()
        let dismiss = context.environment.dismiss
        page.navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .close,
            primaryAction: UIAction { _ in dismiss() }
        )
        return UINavigationController(rootViewController: page)
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}
