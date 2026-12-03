import UIKit

/// App-injected factory for the screen that shows the URL row's page on the
/// V2 detail screen. The detail screen presents the returned controller in a
/// sheet, inside its own navigation controller, and adds a Close button.
@MainActor
public protocol MediaDetailWebPageFactory: AnyObject {
    func makeWebPage(for url: URL, mediaTitle: String?) -> UIViewController
}
