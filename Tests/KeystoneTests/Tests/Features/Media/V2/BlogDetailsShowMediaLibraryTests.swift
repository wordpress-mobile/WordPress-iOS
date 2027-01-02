import CoreData
import Foundation
import Testing
import UIKit
import WordPressData
import WordPressMediaLibrary
import WordPressShared
@testable import WordPress

@MainActor
struct BlogDetailsShowMediaLibraryTests {
    private struct FactoryCall {
        let properties: [String: Any]
        let initialAction: MediaLibraryInitialAction?
    }

    @Test func linkWithShowPicker_requestsOpenPhotosPickerAndPresentsReturnedController() {
        let context = ContextManager.forTesting().mainContext
        let blog = makeWPComBlog(in: context)
        let expectedController = UIViewController()
        var calls: [FactoryCall] = []
        let controller = BlogDetailsViewController(blog: blog) { _, properties, initialAction in
            calls.append(FactoryCall(properties: properties, initialAction: initialAction))
            return expectedController
        }
        let presenter = RecordingPresentationDelegate()
        controller.presentationDelegate = presenter

        controller.showMediaLibrary(from: .link, showPicker: true)

        #expect(calls.count == 1)
        #expect(calls.first?.initialAction == .openPhotosPicker)
        #expect(calls.first?.properties[WPAppAnalyticsKeyTapSource] as? String == "link")
        #expect(presenter.presentedViewControllers.count == 1)
        #expect(presenter.presentedViewControllers.first === expectedController)
    }

    @Test func linkWithoutShowPicker_requestsNoInitialActionAndPresentsReturnedController() {
        let context = ContextManager.forTesting().mainContext
        let blog = makeWPComBlog(in: context)
        let expectedController = UIViewController()
        var calls: [FactoryCall] = []
        let controller = BlogDetailsViewController(blog: blog) { _, properties, initialAction in
            calls.append(FactoryCall(properties: properties, initialAction: initialAction))
            return expectedController
        }
        let presenter = RecordingPresentationDelegate()
        controller.presentationDelegate = presenter

        controller.showMediaLibrary(from: .link, showPicker: false)

        #expect(calls.count == 1)
        #expect(calls.first?.initialAction == nil)
        #expect(calls.first?.properties[WPAppAnalyticsKeyTapSource] as? String == "link")
        #expect(presenter.presentedViewControllers.count == 1)
        #expect(presenter.presentedViewControllers.first === expectedController)
    }

    @Test func linkWithShowPickerWhenV2ReturnsNil_presentsLegacyLibrary() {
        let context = ContextManager.forTesting().mainContext
        let blog = makeWPComBlog(in: context)
        var calls: [FactoryCall] = []
        let controller = BlogDetailsViewController(blog: blog) { _, properties, initialAction in
            calls.append(FactoryCall(properties: properties, initialAction: initialAction))
            return nil
        }
        let presenter = RecordingPresentationDelegate()
        controller.presentationDelegate = presenter

        controller.showMediaLibrary(from: .link, showPicker: true)

        #expect(calls.count == 1)
        #expect(calls.first?.initialAction == .openPhotosPicker)
        #expect(presenter.presentedViewControllers.count == 1)
        #expect(presenter.presentedViewControllers.first is SiteMediaViewController)
    }

    @Test func linkWithShowPickerUsingDefaultFactory_presentsNonLegacyController() throws {
        try #require(FeatureFlag.mediaLibraryV2.enabled)
        let context = ContextManager.forTesting().mainContext
        let blog = makeWPComBlog(in: context)
        let controller = BlogDetailsViewController(blog: blog)
        let presenter = RecordingPresentationDelegate()
        controller.presentationDelegate = presenter

        controller.showMediaLibrary(from: .link, showPicker: true)

        #expect(presenter.presentedViewControllers.count == 1)
        #expect(!(presenter.presentedViewControllers.first is SiteMediaViewController))
    }

    private func makeWPComBlog(in context: NSManagedObjectContext) -> Blog {
        BlogBuilder(context)
            .isHostedAtWPcom()
            .withAnAccount(username: "show-media-\(UUID().uuidString)", authToken: "valid-token")
            .with(dotComID: 2011)
            .build()
    }
}

private final class RecordingPresentationDelegate: BlogDetailsPresentationDelegate {
    private(set) var presentedViewControllers: [UIViewController] = []

    func presentBlogDetailsViewController(_ viewController: UIViewController) {
        presentedViewControllers.append(viewController)
    }
}
