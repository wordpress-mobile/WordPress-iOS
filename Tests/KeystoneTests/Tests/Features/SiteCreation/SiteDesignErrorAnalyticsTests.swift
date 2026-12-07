import Foundation
import Testing
import WordPressKit

@testable import WordPress

// Main actor isolation keeps these synchronous tests from interleaving with other suites that share
// `TestAnalyticsTracker`, such as `SiteCreationFlowAnalyticsTests`.
@Suite(.serialized)
@MainActor
struct SiteDesignErrorAnalyticsTests {
    @Test func previewErrorInSiteCreationHasSiteCreationSource() throws {
        let event = try trackPreviewError(context: .siteCreation(createsSite: true))

        #expect(event.value(for: "source") == "site_creation")
    }

    @Test func previewErrorInDashboardPickerHasDashboardSource() throws {
        let event = try trackPreviewError(context: .dashboard)

        #expect(event.value(for: "source") == "dashboard")
    }

    /// The domain selection screen reports errors without a source, as before.
    @Test func errorWithoutSourceHasNoSourceProperty() throws {
        TestAnalyticsTracker.setup()
        defer { TestAnalyticsTracker.tearDown() }

        SiteCreationAnalyticsHelper.trackError(URLError(.timedOut))

        let event = try #require(TestAnalyticsTracker.tracked.last)
        #expect(event.stat == .enhancedSiteCreationErrorShown)
        #expect(event.properties["source"] == nil)
        #expect(event.properties["error_info"] != nil)
    }

    private func trackPreviewError(context: SiteDesignPickerContext) throws -> TestAnalyticsTracker.Tracked {
        TestAnalyticsTracker.setup()
        defer { TestAnalyticsTracker.tearDown() }

        let preview = SiteDesignPreviewViewController(
            siteDesign: Self.design,
            selectedPreviewDevice: nil,
            context: context,
            sectionType: .standard,
            onDismissWithDeviceSelected: nil,
            completion: { _ in }
        )
        preview.previewError(URLError(.notConnectedToInternet))

        let event = try #require(TestAnalyticsTracker.tracked.last)
        #expect(event.stat == .enhancedSiteCreationErrorShown)
        return event
    }

    private static let design = RemoteSiteDesign(
        slug: "ury",
        title: "Ury",
        demoURL: "https://example.com/preview",
        screenshot: nil,
        mobileScreenshot: nil,
        tabletScreenshot: nil,
        themeSlug: "ury",
        group: nil,
        segmentID: nil,
        categories: []
    )
}
