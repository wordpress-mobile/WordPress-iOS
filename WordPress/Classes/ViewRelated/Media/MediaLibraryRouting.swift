import SwiftUI
import UIKit
import WordPressCore
import WordPressData
import WordPressMediaLibrary
import WordPressShared

/// Single source of truth for routing into the V2 Media Library. The SwiftUI
/// blog menu uses `makeView`; the UIKit entry points
/// (`BlogDetailsViewController.showMediaLibrary` and `DashboardQuickActionsCardCell`
/// `.media` case) use `makeViewController`. Both return nil only when the
/// `mediaLibraryV2` feature flag is off, so the caller's V1 fall-through is
/// reached only when the flag is off.
@MainActor
enum MediaLibraryRouting {
    enum Route: Equatable {
        case legacy
        case library
        case applicationPassword
        case failure
    }

    struct Dependencies {
        let client: WordPressClient
        let tracker: MediaTrackerAdapter
        let uploader: MediaUploader
        let webPageFactory: MediaDetailWebPageFactoryAdapter
        let shareService: MediaDetailShareServiceAdapter
        let noticePresenter: MediaNoticePresenterAdapter
        let mediaHost: MediaLibraryMediaHostAdapter
        let videoPressURLSource: VideoPressURLSourceAdapter
        let capabilities: MediaLibraryCapabilities
        let externalPickerOptions: [ExternalMediaPickerOption]
    }

    typealias DestinationView = WordPressCoreRestApiRequiredView<Dependencies, MediaLibraryScreen>

    static func route(
        for blog: Blog,
        isMediaLibraryV2Enabled: Bool = FeatureFlag.mediaLibraryV2.enabled,
        keychain: any KeychainAccessible = AppKeychain()
    ) -> Route {
        guard isMediaLibraryV2Enabled else {
            return .legacy
        }
        switch WordPressCoreRestApiAccess.resolve(for: blog, keychain: keychain) {
        case .available:
            return .library
        case .applicationPasswordRequired:
            return .applicationPassword
        case .failed:
            return .failure
        }
    }

    static func makeViewController(
        for blog: Blog,
        baseAnalyticsProperties: [String: Any],
        initialAction: MediaLibraryInitialAction? = nil,
        isMediaLibraryV2Enabled: Bool = FeatureFlag.mediaLibraryV2.enabled,
        keychain: any KeychainAccessible = AppKeychain()
    ) -> UIViewController? {
        guard isMediaLibraryV2Enabled else {
            return nil
        }
        let presenterReference = WeakViewControllerReference()
        let view = makeGateView(
            for: blog,
            baseAnalyticsProperties: baseAnalyticsProperties,
            initialAction: initialAction,
            presenterReference: presenterReference,
            keychain: keychain
        )
        let host = UIHostingController(rootView: view)
        host.navigationItem.largeTitleDisplayMode = .never
        presenterReference.viewController = host
        return host
    }

    static func makeView(
        for blog: Blog,
        baseAnalyticsProperties: [String: Any],
        presentingViewController: UIViewController,
        isMediaLibraryV2Enabled: Bool = FeatureFlag.mediaLibraryV2.enabled,
        keychain: any KeychainAccessible = AppKeychain()
    ) -> DestinationView? {
        guard isMediaLibraryV2Enabled else {
            return nil
        }
        let presenter = Self.presentingViewController(for: presentingViewController)
        return makeGateView(
            for: blog,
            baseAnalyticsProperties: baseAnalyticsProperties,
            presenterReference: WeakViewControllerReference(presenter),
            keychain: keychain
        )
    }

    /// Chooses an on-screen presenter for the SwiftUI-pushed gate: the
    /// navigation controller that hosts the pushed destination, falling back
    /// to the provided view controller when it has none.
    static func presentingViewController(for viewController: UIViewController) -> UIViewController {
        viewController.navigationController ?? viewController
    }

    private static func makeGateView(
        for blog: Blog,
        baseAnalyticsProperties: [String: Any],
        initialAction: MediaLibraryInitialAction? = nil,
        presenterReference: WeakViewControllerReference,
        keychain: any KeychainAccessible
    ) -> DestinationView {
        WordPressCoreRestApiRequiredView(
            blog: blog,
            localizedFeatureName: Strings.featureName,
            source: "media_library",
            presenterReference: presenterReference,
            navigationTitle: WordPressMediaLibrary.Strings.title,
            failureMessage: Strings.gateFailureMessage,
            keychain: keychain,
            makeDependencies: { site in
                try makeDependencies(
                    for: blog,
                    site: site,
                    baseAnalyticsProperties: baseAnalyticsProperties
                )
            },
            content: { dependencies in
                MediaLibraryScreen(
                    client: dependencies.client,
                    tracker: dependencies.tracker,
                    uploader: dependencies.uploader,
                    webPageFactory: dependencies.webPageFactory,
                    shareService: dependencies.shareService,
                    noticePresenter: dependencies.noticePresenter,
                    mediaHost: dependencies.mediaHost,
                    videoPressURLSource: dependencies.videoPressURLSource,
                    capabilities: dependencies.capabilities,
                    externalPickerOptions: dependencies.externalPickerOptions,
                    initialAction: initialAction
                )
            }
        )
    }

    /// Internal helper so tests can assert the blog-to-capabilities mapping without UI introspection.
    static func capabilities(for blog: Blog) -> MediaLibraryCapabilities {
        MediaLibraryCapabilities(
            supportsAltEditing: blog.supports(.mediaAltEditing),
            supportsMetadataEditing: blog.supports(.mediaMetadataEditing),
            supportsDeletion: blog.supports(.mediaDeletion),
            supportsUpload: blog.userCanUploadMedia
        )
    }

    private static func makeDependencies(
        for blog: Blog,
        site: WordPressSite,
        baseAnalyticsProperties: [String: Any]
    ) throws -> Dependencies {
        let client = WordPressClientFactory.shared.instance(for: site)

        // Explicit two-step instead of `.merging(...)`. Reason:
        // `baseAnalyticsProperties` is `[String: Any]`; a `["is_v2": "1"]`
        // literal can infer as `[String: String]` and fail to type-check
        // against the merging overload. Explicit form avoids the gamble.
        var properties = baseAnalyticsProperties
        properties["is_v2"] = "1"
        let tracker = MediaTrackerAdapter(blog: blog, baseProperties: properties)

        let uploader = try MediaUploaderRegistry.shared.uploader(for: blog)

        return Dependencies(
            client: client,
            tracker: tracker,
            uploader: uploader,
            webPageFactory: MediaDetailWebPageFactoryAdapter(blog: blog),
            shareService: MediaDetailShareServiceAdapter(blog: blog),
            noticePresenter: MediaNoticePresenterAdapter(),
            mediaHost: MediaLibraryMediaHostAdapter(blog: blog),
            videoPressURLSource: VideoPressURLSourceAdapter(blog: blog),
            capabilities: capabilities(for: blog),
            externalPickerOptions: externalPickerOptions(for: blog)
        )
    }

    /// Internal helper so tests can assert the option array without UI introspection.
    /// Mirrors V1's effective gates from MediaPickerMenu+External.swift.
    static func externalPickerOptions(for blog: Blog) -> [ExternalMediaPickerOption] {
        var options: [ExternalMediaPickerOption] = []

        if MediaPickerSource.freePhotos(blog: blog).isEnabled,
            blog.wordPressComRestApi != nil
        {
            // Capture the blog id, not the api instance: WordPressComRestApi
            // freezes its bearer token at init, so an instance captured at
            // screen creation goes stale if the account re-authenticates
            // while the screen is alive. Resolving at presentation time
            // mirrors V1's tap-time lookup (MediaPickerMenu+External.swift).
            let blogID = TaggedManagedObjectID<Blog>(blog)
            options.append(
                .init(
                    id: "stockPhotos",
                    label: Strings.stockPhotos,
                    systemImage: "photo.on.rectangle",
                    sheetContent: { delegate in
                        guard
                            let blog = try? ContextManager.shared.mainContext.existingObject(with: blogID),
                            let api = blog.wordPressComRestApi
                        else {
                            // A nil api posts the fix-auth-token notification
                            // from the getter itself, which triggers the
                            // re-sign-in flow, so this is not a dead end.
                            return AnyView(EmptyView())
                        }
                        return AnyView(StockPhotosPickerSheet(api: api, delegate: delegate))
                    }
                )
            )
        }
        if MediaPickerSource.playground.isEnabled {
            if #available(iOS 18.1, *) {
                options.append(
                    .init(
                        id: "imagePlayground",
                        label: Strings.imagePlayground,
                        systemImage: "apple.image.playground",
                        sheetContent: { delegate in
                            AnyView(ImagePlaygroundPickerSheet(delegate: delegate))
                        }
                    )
                )
            }
        }
        return options
    }
}

private enum Strings {
    static let featureName = NSLocalizedString(
        "applicationPasswordRequired.feature.mediaLibrary",
        value: "Media Library",
        comment: "Feature name for managing media in the app, shown in the application password prompt"
    )
    static let gateFailureMessage = NSLocalizedString(
        "mediaLibrary.v2.gate.failureMessage",
        value: "The app can't load this site's media. Please try again.",
        comment: "Error message shown when the app cannot open Media Library for the current site"
    )
    static let stockPhotos = NSLocalizedString(
        "mediaLibrary.v2.addMenu.stockPhotos",
        value: "Free Photo Library",
        comment: "Add-menu item that opens the Stock Photos picker"
    )
    static let imagePlayground = NSLocalizedString(
        "mediaLibrary.v2.addMenu.imagePlayground",
        value: "Image Playground",
        comment: "Add-menu item that opens Apple's Image Playground"
    )
}
