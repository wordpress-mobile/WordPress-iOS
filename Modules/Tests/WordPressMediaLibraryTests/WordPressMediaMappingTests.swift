import Foundation
import Testing
import WordPressAPI
import WordPressAPIInternal
@testable import WordPressMediaLibrary

@Suite("WordPressMediaMapping")
struct WordPressMediaMappingTests {
    // MARK: - Collection item state mapping (7 wordpress-rs states)

    @Test func freshMapsToLoadedUpToDateWithMedia() {
        let mapped = WordPressMediaMapping.mapItem(
            makeCollectionItem(id: 1, state: .fresh(data: makeEntity(id: 1)))
        )

        #expect(mapped.id == 1)
        #expect(mapped.state == .loaded(isUpToDate: true))
        #expect(mapped.media?.id == 1)
    }

    @Test func staleMapsToLoadedStaleWithMedia() {
        let mapped = WordPressMediaMapping.mapItem(
            makeCollectionItem(id: 2, state: .stale(data: makeEntity(id: 2)))
        )

        #expect(mapped.id == 2)
        #expect(mapped.state == .loaded(isUpToDate: false))
        #expect(mapped.media?.id == 2)
    }

    @Test func fetchingWithDataMapsToLoadingWithMedia() {
        let mapped = WordPressMediaMapping.mapItem(
            makeCollectionItem(id: 3, state: .fetchingWithData(data: makeEntity(id: 3)))
        )

        #expect(mapped.id == 3)
        #expect(mapped.state == .loading)
        #expect(mapped.media?.id == 3)
    }

    @Test func failedWithDataMapsToErrorWithMedia() {
        let mapped = WordPressMediaMapping.mapItem(
            makeCollectionItem(id: 4, state: .failedWithData(error: "timeout", data: makeEntity(id: 4)))
        )

        #expect(mapped.id == 4)
        #expect(mapped.state == .error(message: "timeout"))
        #expect(mapped.media?.id == 4)
    }

    @Test func fetchingMapsToLoadingWithoutMedia() {
        let mapped = WordPressMediaMapping.mapItem(
            makeCollectionItem(id: 5, state: .fetching)
        )

        #expect(mapped.id == 5)
        #expect(mapped.state == .loading)
        #expect(mapped.media == nil)
    }

    @Test func missingMapsToLoadingWithoutMedia() {
        let mapped = WordPressMediaMapping.mapItem(
            makeCollectionItem(id: 6, state: .missing)
        )

        #expect(mapped.id == 6)
        #expect(mapped.state == .loading)
        #expect(mapped.media == nil)
    }

    @Test func failedMapsToErrorWithoutMedia() {
        let mapped = WordPressMediaMapping.mapItem(
            makeCollectionItem(id: 7, state: .failed(error: "forbidden"))
        )

        #expect(mapped.id == 7)
        #expect(mapped.state == .error(message: "forbidden"))
        #expect(mapped.media == nil)
    }

    // MARK: - Media field mapping

    @Test func mapMediaCopiesEveryFieldUsingRenderedTextUnchanged() {
        let uploadDate = Date(timeIntervalSince1970: 1_710_000_000)
        let payload = MediaDetailsPayload.image(
            ImageMediaDetails(
                fileSize: 98_765,
                width: 1200,
                height: 900,
                file: "2026/12/sunset.jpg",
                sizes: nil
            )
        )
        let source = MediaWithViewContext.fixture(
            id: 42,
            titleRendered: "Rendered &amp; <b>Escaped</b> Title",
            slug: "sunset-photo",
            sourceUrl: "https://example.com/wp-content/uploads/sunset.jpg",
            mimeType: "image/jpeg",
            altText: "Golden sunset over ocean",
            captionRendered: "<p>Rendered caption text</p>",
            descriptionRendered: "<p>Rendered description text</p>",
            dateGmt: uploadDate,
            detailsPayload: payload
        )

        let mapped = WordPressMediaMapping.mapMedia(source)

        #expect(
            mapped
                == MediaItem(
                    id: 42,
                    renderedTitle: "Rendered &amp; <b>Escaped</b> Title",
                    slug: "sunset-photo",
                    sourceUrl: "https://example.com/wp-content/uploads/sunset.jpg",
                    mimeType: "image/jpeg",
                    altText: "Golden sunset over ocean",
                    renderedCaption: "<p>Rendered caption text</p>",
                    renderedDescription: "<p>Rendered description text</p>",
                    dateGmt: uploadDate,
                    detailsPayload: payload
                )
        )
    }

    @Test func mapRawTextCopiesRawFieldsAndAltTextFromEditContext() {
        let source = MediaWithEditContext.fixture(
            id: 42,
            titleRaw: "Raw & \"Quoted\" Title",
            titleRendered: "Rendered &amp; &#8220;Quoted&#8221; Title",
            altText: "Chart: x < 5 &amp; more",
            captionRaw: "Raw <b>caption</b>",
            captionRendered: "<p>Rendered caption</p>",
            descriptionRaw: "Raw description",
            descriptionRendered: "<p>Rendered description</p>"
        )

        let mapped = WordPressMediaMapping.mapRawText(source)

        #expect(
            mapped
                == MediaRawText(
                    rawTitle: "Raw & \"Quoted\" Title",
                    rawCaption: "Raw <b>caption</b>",
                    rawDescription: "Raw description",
                    altText: "Chart: x < 5 &amp; more"
                )
        )
    }

    @Test func mapRawTextPreservesNilRawTitle() {
        let source = MediaWithEditContext.fixture(
            id: 43,
            titleRaw: nil,
            titleRendered: "Rendered Only",
            altText: "Alt",
            captionRaw: "",
            descriptionRaw: ""
        )

        let mapped = WordPressMediaMapping.mapRawText(source)

        #expect(mapped.rawTitle == nil)
        #expect(mapped.altText == "Alt")
    }

    @Test func mapMediaCarriesVideoPressDetailsForVideoPressMimeType() {
        let details = VideoPressMediaDetails(
            width: 2024,
            height: 3840,
            videopress: VideoPressDetails(
                duration: 32_759,
                poster: "https://videos.files.wordpress.com/abc/poster.jpg"
            )
        )
        let source = MediaWithViewContext.fixture(
            id: 403,
            mimeType: "video/videopress",
            videoPressDetails: details
        )

        let mapped = WordPressMediaMapping.mapMedia(source)

        #expect(mapped.videoPressDetails == details)
    }

    @Test func mapMediaLeavesVideoPressDetailsNilWhenParseReturnsNil() {
        let source = MediaWithViewContext.fixture(
            id: 404,
            mimeType: "video/videopress",
            videoPressDetails: nil
        )

        let mapped = WordPressMediaMapping.mapMedia(source)

        #expect(mapped.videoPressDetails == nil)
    }

    @Test func mapMediaIgnoresVideoPressDetailsForNonVideoPressMimeType() {
        let details = VideoPressMediaDetails(
            width: 1280,
            height: 720,
            videopress: VideoPressDetails(
                duration: 4000,
                poster: "https://videos.files.wordpress.com/abc/poster.jpg"
            )
        )
        let source = MediaWithViewContext.fixture(
            id: 405,
            mimeType: "video/mp4",
            videoPressDetails: details
        )

        let mapped = WordPressMediaMapping.mapMedia(source)

        #expect(mapped.videoPressDetails == nil)
    }

    // MARK: - Jetpack VideoPress additional fields mapping

    @Test func mapMediaCarriesJetpackVideoPressForVideoMp4WithTrueFlag() {
        let value = JetpackVideoPress(guid: "AbCd1234", needsPlaybackToken: true)
        let source = MediaWithViewContext.fixture(
            id: 501,
            mimeType: "video/mp4",
            jetpackVideoPress: value
        )

        let mapped = WordPressMediaMapping.mapMedia(source)

        #expect(mapped.jetpackVideoPress == value)
    }

    @Test func mapMediaCarriesJetpackVideoPressForVideoPressWithFalseFlag() {
        let value = JetpackVideoPress(guid: "EfGh5678", needsPlaybackToken: false)
        let source = MediaWithViewContext.fixture(
            id: 502,
            mimeType: "video/videopress",
            jetpackVideoPress: value
        )

        let mapped = WordPressMediaMapping.mapMedia(source)

        #expect(mapped.jetpackVideoPress == value)
    }

    @Test func mapMediaLeavesJetpackVideoPressNilWhenStubReturnsNil() {
        let source = MediaWithViewContext.fixture(
            id: 503,
            mimeType: "video/mp4",
            jetpackVideoPress: nil,
            hasAdditionalFields: true
        )

        let mapped = WordPressMediaMapping.mapMedia(source)

        #expect(mapped.jetpackVideoPress == nil)
    }

    @Test func mapMediaLeavesJetpackVideoPressNilWhenAdditionalFieldsAbsent() {
        let source = MediaWithViewContext.fixture(
            id: 504,
            mimeType: "video/mp4",
            jetpackVideoPress: nil,
            hasAdditionalFields: false
        )

        let mapped = WordPressMediaMapping.mapMedia(source)

        #expect(mapped.jetpackVideoPress == nil)
    }

    @Test func mapMediaIgnoresJetpackVideoPressForNonVideoMimeType() {
        let value = JetpackVideoPress(guid: "AbCd1234", needsPlaybackToken: true)
        let source = MediaWithViewContext.fixture(
            id: 505,
            mimeType: "image/jpeg",
            jetpackVideoPress: value
        )

        let mapped = WordPressMediaMapping.mapMedia(source)

        #expect(mapped.jetpackVideoPress == nil)
    }

    // MARK: - Update parameters mapping (4 editable fields)

    @Test func makeUpdateParamsSetsOnlyTitle() {
        let params = WordPressMediaMapping.makeUpdateParams(field: .title, value: "New Title")

        #expect(params == MediaUpdateParams(title: "New Title"))
    }

    @Test func makeUpdateParamsSetsOnlyCaption() {
        let params = WordPressMediaMapping.makeUpdateParams(field: .caption, value: "New Caption")

        #expect(params == MediaUpdateParams(caption: "New Caption"))
    }

    @Test func makeUpdateParamsSetsOnlyDescription() {
        let params = WordPressMediaMapping.makeUpdateParams(field: .description, value: "New Description")

        #expect(params == MediaUpdateParams(description: "New Description"))
    }

    @Test func makeUpdateParamsSetsOnlyAltText() {
        let params = WordPressMediaMapping.makeUpdateParams(field: .altText, value: "New Alt")

        #expect(params == MediaUpdateParams(altText: "New Alt"))
    }

    // MARK: - Page result mapping (3 more-pages values)

    @Test func mapPageResultPreservesYes() {
        let syncResult = SyncResult(
            totalItems: 100,
            fetchedCount: 100,
            failedCount: 0,
            hasMorePages: true,
            currentPage: 1,
            totalPages: 4
        )

        let mapped = WordPressMediaMapping.mapPageResult(syncResult)

        #expect(mapped == MediaPageResult(totalItems: 100, hasMorePages: .yes))
    }

    @Test func mapPageResultPreservesNo() {
        let syncResult = SyncResult(
            totalItems: 42,
            fetchedCount: 42,
            failedCount: 0,
            hasMorePages: false,
            currentPage: 1,
            totalPages: 1
        )

        let mapped = WordPressMediaMapping.mapPageResult(syncResult)

        #expect(mapped == MediaPageResult(totalItems: 42, hasMorePages: .no))
    }

    @Test func mapPageResultPreservesUnknown() {
        let syncResult = SyncResult(
            totalItems: 50,
            fetchedCount: 50,
            failedCount: 0,
            hasMorePages: nil,
            currentPage: 1,
            totalPages: nil
        )

        let mapped = WordPressMediaMapping.mapPageResult(syncResult)

        #expect(mapped == MediaPageResult(totalItems: 50, hasMorePages: .unknown))
    }

    // MARK: - Helpers

    private func makeCollectionItem(id: Int64, state: MediaItemState) -> MediaMetadataCollectionItem {
        MediaMetadataCollectionItem(id: id, parent: nil, menuOrder: nil, state: state)
    }

    private func makeEntity(id: Int64) -> FullEntityMediaWithViewContext {
        FullEntityMediaWithViewContext(
            entityId: EntityId(
                dbSite: DbSite(rowId: 1, siteType: .selfHosted, mappedSiteId: 1),
                table: .mediaViewContext,
                rowid: id
            ),
            data: MediaWithViewContext.fixture(id: id)
        )
    }
}
