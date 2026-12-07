import Foundation
import AutomatticTracks
import WordPressKit
import WordPressShared

extension Variation {
    var tracksProperty: String {
        switch self {
        case .treatment:
            return "treatment"
        case .customTreatment:
            return "custom_treatment"
        case .control:
            return "control"
        }
    }
}

class SiteCreationAnalyticsHelper {
    typealias PreviewDevice = PreviewDeviceSelectionViewController.PreviewDevice

    private static let siteDesignKey = "template"
    private static let previewModeKey = "preview_mode"
    private static let verticalSlugKey = "vertical_slug"
    private static let recommendedKey = "recommended"
    private static let siteCreationFlowKey = "site_creation_flow"
    private static let sourceKey = "source"

    // MARK: - Lifecycle
    static func trackSiteCreationAccessed(source: String, flow: SiteCreationFlow) {
        WPAnalytics.track(
            .enhancedSiteCreationAccessed,
            withProperties: ["source": source, siteCreationFlowKey: flow.name]
        )
    }

    // MARK: - Site Intent
    static func trackSiteIntentViewed() {
        WPAnalytics.track(.enhancedSiteCreationIntentQuestionViewed)
    }

    static func trackSiteIntentSelected(_ vertical: SiteIntentVertical) {
        let properties = [verticalSlugKey: vertical.slug]
        let event: WPAnalyticsEvent = vertical.isCustom ?
            .enhancedSiteCreationIntentQuestionCustomVerticalSelected :
            .enhancedSiteCreationIntentQuestionVerticalSelected

        WPAnalytics.track(event, properties: properties)
    }

    static func trackSiteIntentSearchFocused() {
        WPAnalytics.track(.enhancedSiteCreationIntentQuestionSearchFocused)
    }

    static func trackSiteIntentSkipped() {
        WPAnalytics.track(.enhancedSiteCreationIntentQuestionSkipped)
    }

    static func trackSiteIntentCanceled() {
        WPAnalytics.track(.enhancedSiteCreationIntentQuestionCanceled)
    }

    // MARK: - Site Design
    static func trackSiteDesignViewed(previewMode: PreviewDevice, source: String) {
        WPAnalytics.track(
            .enhancedSiteCreationSiteDesignViewed,
            withProperties: commonProperties(previewMode, source: source)
        )
    }

    static func trackSiteDesignSkipped() {
        WPAnalytics.track(.enhancedSiteCreationSiteDesignSkipped)
    }

    static func trackSiteDesignSelected(
        _ siteDesign: RemoteSiteDesign,
        sectionType: SiteDesignSectionType,
        source: String
    ) {
        var properties = commonProperties(siteDesign, source: source)
        properties[recommendedKey] = sectionType == .recommended
        WPAnalytics.track(.enhancedSiteCreationSiteDesignSelected, withProperties: properties)
    }

    // MARK: - Site Design Preview
    static func trackSiteDesignPreviewViewed(
        siteDesign: RemoteSiteDesign,
        previewMode: PreviewDevice,
        source: String
    ) {
        WPAnalytics.track(
            .enhancedSiteCreationSiteDesignPreviewViewed,
            withProperties: commonProperties(siteDesign, previewMode, source: source)
        )
    }

    static func trackSiteDesignPreviewLoading(
        siteDesign: RemoteSiteDesign,
        previewMode: PreviewDevice,
        source: String
    ) {
        WPAnalytics.track(
            .enhancedSiteCreationSiteDesignPreviewLoading,
            withProperties: commonProperties(siteDesign, previewMode, source: source)
        )
    }

    static func trackSiteDesignPreviewLoaded(
        siteDesign: RemoteSiteDesign,
        previewMode: PreviewDevice,
        source: String
    ) {
        WPAnalytics.track(
            .enhancedSiteCreationSiteDesignPreviewLoaded,
            withProperties: commonProperties(previewMode, siteDesign, source: source)
        )
    }

    static func trackSiteDesignPreviewModeButtonTapped(_ previewMode: PreviewDevice, source: String) {
        WPAnalytics.track(
            .enhancedSiteCreationSiteDesignPreviewModeButtonTapped,
            withProperties: commonProperties(previewMode, source: source)
        )
    }

    static func trackSiteDesignPreviewModeChanged(_ previewMode: PreviewDevice, source: String) {
        WPAnalytics.track(
            .enhancedSiteCreationSiteDesignPreviewModeChanged,
            withProperties: commonProperties(previewMode, source: source)
        )
    }

    // MARK: - Final Assembly
    static func trackSiteCreationSuccessLoading(_ siteDesign: RemoteSiteDesign?) {
        WPAnalytics.track(.enhancedSiteCreationSuccessLoading, withProperties: commonProperties(siteDesign))
    }

    static func trackSiteCreationSuccess(_ siteDesign: RemoteSiteDesign?, flow: SiteCreationFlow) {
        var properties = commonProperties(siteDesign)
        properties[siteCreationFlowKey] = flow.name
        WPAnalytics.track(.createdSite, withProperties: properties)
    }

    static func trackSiteCreationSuccessPreviewViewed(_ siteDesign: RemoteSiteDesign?) {
        WPAnalytics.track(.enhancedSiteCreationSuccessPreviewViewed, withProperties: commonProperties(siteDesign))
    }

    static func trackSiteCreationSuccessLoaded(_ siteDesign: RemoteSiteDesign?) {
        WPAnalytics.track(.enhancedSiteCreationSuccessPreviewLoaded, withProperties: commonProperties(siteDesign))
    }

    static func trackSiteCreationSuccessPreviewOkButtonTapped() {
        WPAnalytics.track(.enhancedSiteCreationSuccessPreviewOkButtonTapped)
    }

    // MARK: - Error
    /// - Parameter source: The `source` property of the design events, for errors shown by the design picker.
    static func trackError(_ error: Error, source: String? = nil) {
        var errorProperties: [String: AnyObject] = [
            "error_info": error.localizedDescription as AnyObject
        ]
        if let source {
            errorProperties[sourceKey] = source as AnyObject
        }

        WPAnalytics.track(.enhancedSiteCreationErrorShown, withProperties: errorProperties)
    }

    // MARK: - Common

    private static func commonProperties(_ properties: Any?..., source: String? = nil) -> [AnyHashable: Any] {
        var result: [AnyHashable: Any] = [:]
        if let source {
            result[sourceKey] = source
        }

        for property: Any? in properties {
            if let siteDesign = property as? RemoteSiteDesign {
                result.merge([siteDesignKey: siteDesign.slug]) { _, new in new }
            }
            if let previewMode = property as? PreviewDevice {
                result.merge([previewModeKey: previewMode.rawValue]) { _, new in new }
            }
        }

        return result
    }
}
