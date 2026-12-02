import UIKit
import WordPressData
import WordPressMediaLibrary

@MainActor
final class MediaDetailWebPageFactoryAdapter: MediaDetailWebPageFactory {
    private let blog: Blog

    init(blog: Blog) {
        self.blog = blog
    }

    func makeWebPage(for url: URL, mediaTitle: String?) -> UIViewController {
        let controller = WebViewControllerFactory.controller(url: url, blog: blog, source: "media_item")
        controller.loadViewIfNeeded()
        controller.navigationItem.titleView = nil
        controller.title = mediaTitle ?? ""
        return controller
    }
}
