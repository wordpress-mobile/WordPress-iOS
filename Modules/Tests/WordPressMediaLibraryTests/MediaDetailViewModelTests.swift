import Foundation
import Testing
import WordPressAPIInternal
@testable import WordPressMediaLibrary

@MainActor
@Suite("MediaDetailViewModel")
struct MediaDetailViewModelTests {
    // MARK: - What shows (tests 1 to 18)

    @Test func imageShowsRenderedPlainTextWhileFetchIsHeld() async throws {
        let initial = MediaItem.imageFixture(
            id: 1,
            renderedTitle: "Stock &#038; Photo",
            renderedCaption:
                "<p>Photo by op23 on <a href=\"https://example.com/p/1\" rel=\"nofollow\">Pexels.com</a></p>\n",
            renderedDescription: "<p>Mountain <b>view</b></p>\n"
        )
        let raw = MediaRawText.fixture(
            rawTitle: "Stock & Photo",
            rawCaption: "Photo by op23 on <a href=\"https://example.com/p/1\">Pexels.com</a>",
            rawDescription: "Mountain <b>view</b>"
        )
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.visibleEditableFields == [.title, .caption, .description, .altText])
        #expect(fixture.viewModel.displayValue(for: .title) == "Stock & Photo")
        #expect(fixture.viewModel.displayValue(for: .caption) == "Photo by op23 on Pexels.com")
        #expect(fixture.viewModel.displayValue(for: .description) == "Mountain view")
    }

    @Test func imageWithAttachmentImageTagOnlyDescriptionShowsEmptyDescription() async throws {
        let initial = MediaItem.imageFixture(
            id: 2,
            renderedTitle: "Beach",
            renderedDescription:
                "<p class=\"attachment\"><a href=\"https://example.com/beach.jpg\"><img src=\"https://example.com/beach-300x200.jpg\" alt=\"\" /></a></p>\n"
        )
        let raw = MediaRawText.fixture(rawTitle: "Beach", rawCaption: "", rawDescription: "")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.visibleEditableFields.contains(.description))
        #expect(fixture.viewModel.displayValue(for: .description).isEmpty)
    }

    @Test func pdfHidesCaptionAndDescriptionWhileFetchIsHeldAndShowsEmptyRowsOnRelease() async throws {
        let initial = MediaItem.pdfFixture(
            id: 3,
            renderedTitle: "review-document",
            renderedCaption: "<p>review-document</p>\n",
            renderedDescription:
                "<p class=\"attachment\"><a href=\"https://example.com/review-document.pdf\">review-document</a></p>\n"
        )
        let raw = MediaRawText.fixture(rawTitle: "review-document", rawCaption: "", rawDescription: "")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        // Test 3: hidden while fetch is held
        #expect(fixture.viewModel.visibleEditableFields == [.title])
        #expect(fixture.viewModel.displayValue(for: .title) == "review-document")

        // Test 4: empty values after fetch lands; file title is in neither
        fixture.backend.releaseFetchRawText(id: 3)
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        #expect(fixture.viewModel.visibleEditableFields == [.title, .caption, .description])
        #expect(fixture.viewModel.displayValue(for: .caption).isEmpty)
        #expect(fixture.viewModel.displayValue(for: .description).isEmpty)
    }

    @Test func pdfShowsPlainTextOfRawCaptionAfterFetchLands() async throws {
        let initial = MediaItem.pdfFixture(
            id: 5,
            renderedTitle: "contract",
            renderedCaption: "<p>contract</p>\n"
        )
        let raw = MediaRawText.fixture(rawTitle: "contract", rawCaption: "Scanned <b>contract</b>", rawDescription: "")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        #expect(fixture.viewModel.visibleEditableFields == [.title, .caption, .description])
        #expect(fixture.viewModel.displayValue(for: .caption) == "Scanned contract")
    }

    @Test func plainVideoAndAudioHideCaptionAndDescriptionUntilFetchLands() async throws {
        let video = MediaItem.videoFixture(
            id: 60,
            renderedTitle: "clip",
            renderedCaption: "<p><a href=\"https://example.com/clip.mp4\">https://example.com/clip.mp4</a></p>\n",
            renderedDescription: "<div class=\"wp-video\"><video src=\"https://example.com/clip.mp4\"></video></div>\n"
        )
        let audio = MediaItem.audioFixture(
            id: 61,
            renderedTitle: "track",
            renderedCaption: "<p>track</p>\n",
            renderedDescription: "<audio src=\"https://example.com/track.mp3\"></audio>\n"
        )

        for item in [video, audio] {
            let raw = MediaRawText.fixture(rawTitle: item.renderedTitle, rawCaption: "", rawDescription: "")
            let fixture = MediaDetailTestFixture(media: item, rawText: raw)
            fixture.backend.holdFetchRawText = true
            defer { fixture.backend.releaseAllFetchRawText() }

            fixture.viewModel.onAppear()
            try await fixture.backend.waitForHeldFetchRawText()

            #expect(fixture.viewModel.visibleEditableFields == [.title])

            fixture.backend.releaseFetchRawText(id: item.id)
            try await waitUntil { fixture.viewModel.display.rawText != nil }

            #expect(fixture.viewModel.visibleEditableFields == [.title, .caption, .description])
            #expect(fixture.viewModel.displayValue(for: .caption).isEmpty)
            #expect(fixture.viewModel.displayValue(for: .description).isEmpty)
        }
    }

    @Test func pdfFailedFetchKeepsRowsHiddenWithNoAlertAndNoNotice() async throws {
        let initial = MediaItem.pdfFixture(
            id: 7,
            renderedTitle: "secret-doc",
            renderedCaption: "<p>secret-doc</p>\n"
        )
        let fixture = MediaDetailTestFixture(media: initial)
        fixture.backend.fetchRawTextError = FakeMediaBackendError.injected(
            "Sorry, you are not allowed to edit this post."
        )

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.rawTextFetchState == .failed }

        #expect(fixture.backend.fetchRawTextCount(for: 7) == 1)
        #expect(fixture.viewModel.visibleEditableFields == [.title])
        #expect(fixture.viewModel.editErrorMessage == nil)
        #expect(fixture.noticePresenter.notices.isEmpty)
    }

    @Test func imageFailedFetchKeepsRenderedPlainTextWithNoAlertAndNoNotice() async throws {
        let initial = MediaItem.imageFixture(
            id: 8,
            renderedTitle: "Sunset &#038; Sea",
            renderedCaption: "<p>Photo by op23</p>\n",
            renderedDescription: "<p>Evening light</p>\n"
        )
        let fixture = MediaDetailTestFixture(media: initial)
        fixture.backend.fetchRawTextError = FakeMediaBackendError.injected("Offline")

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.rawTextFetchState == .failed }

        #expect(fixture.backend.fetchRawTextCount(for: 8) == 1)
        #expect(fixture.viewModel.displayValue(for: .title) == "Sunset & Sea")
        #expect(fixture.viewModel.displayValue(for: .caption) == "Photo by op23")
        #expect(fixture.viewModel.displayValue(for: .description) == "Evening light")
        #expect(fixture.viewModel.editErrorMessage == nil)
        #expect(fixture.noticePresenter.notices.isEmpty)
    }

    @Test func imageHidesRenderedCaptionMatchingShortDescription() async throws {
        let initial = MediaItem.imageFixture(
            id: 9,
            renderedTitle: "Photo",
            renderedCaption: "<p>Short description with bold &amp; more.</p>\n",
            renderedDescription:
                "<p class=\"attachment\"><a href=\"https://example.com/p.jpg\"><img src=\"https://example.com/p.jpg\" /></a></p>\n<p>Short description with <b>bold</b> &amp; more.</p>\n"
        )
        let raw = MediaRawText.fixture(
            rawTitle: "Photo",
            rawCaption: "",
            rawDescription: "Short description with <b>bold</b> &amp; more."
        )
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.displayValue(for: .caption).isEmpty)
        #expect(fixture.viewModel.displayValue(for: .description) == "Short description with bold & more.")

        fixture.backend.releaseFetchRawText(id: 9)
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        #expect(fixture.viewModel.displayValue(for: .caption).isEmpty)
    }

    @Test func imageHidesRenderedCaptionSynthesizedAs55WordExcerpt() async throws {
        let words = (1...70).map { "word\($0)" }
        let fullDescription = words.joined(separator: " ")
        let excerptCaption = words.prefix(55).joined(separator: " ") + " [&hellip;]"

        let initial = MediaItem.imageFixture(
            id: 10,
            renderedCaption: "<p>\(excerptCaption)</p>\n",
            renderedDescription: "<p>\(fullDescription)</p>\n"
        )
        let raw = MediaRawText.fixture(rawTitle: "Image 10", rawCaption: "", rawDescription: fullDescription)
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.displayValue(for: .caption).isEmpty)
    }

    @Test func imageShowsDistinctShortCaptionThatIsPrefixOfDescriptionWithoutEllipsis() async throws {
        let initial = MediaItem.imageFixture(
            id: 11,
            renderedCaption: "<p>Sunset</p>\n",
            renderedDescription: "<p>Sunset over the bay</p>\n"
        )
        let raw = MediaRawText.fixture(
            rawTitle: "Image 11",
            rawCaption: "Sunset",
            rawDescription: "Sunset over the bay"
        )
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.displayValue(for: .caption) == "Sunset")
    }

    @Test func imageWithUserTypedCaptionMatchingDescriptionShowsItAfterFetchLands() async throws {
        let initial = MediaItem.imageFixture(
            id: 12,
            renderedCaption: "<p>Matching text</p>\n",
            renderedDescription: "<p>Matching text</p>\n"
        )
        let raw = MediaRawText.fixture(
            rawTitle: "Image 12",
            rawCaption: "Matching text",
            rawDescription: "Matching text"
        )
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.displayValue(for: .caption).isEmpty)

        fixture.backend.releaseFetchRawText(id: 12)
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        #expect(fixture.viewModel.displayValue(for: .caption) == "Matching text")
    }

    @Test func imageHidesJapaneseCharacterExcerptCaptionBeforeFetchLands() async throws {
        let japanese70 = String(repeating: "あいうえおかきくけこ", count: 7)
        let first55 = String(japanese70.prefix(55))
        let initial = MediaItem.imageFixture(
            id: 13,
            renderedCaption: "<p>\(first55) [&hellip;]</p>\n",
            renderedDescription: "<p>\(japanese70)</p>\n"
        )
        let raw = MediaRawText.fixture(rawTitle: "Image 13", rawCaption: "", rawDescription: japanese70)
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.displayValue(for: .caption).isEmpty)
    }

    @Test func imageShowsStandaloneEllipsisCaption() async throws {
        let initial = MediaItem.imageFixture(
            id: 14,
            renderedCaption: "<p>[&hellip;]</p>\n",
            renderedDescription: "<p>Some description</p>\n"
        )
        let raw = MediaRawText.fixture(rawTitle: "Image 14", rawCaption: "[…]", rawDescription: "Some description")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.displayValue(for: .caption) == "[…]")
    }

    @Test func titleSwitchesFromRenderedPlainTextToRawPlainTextWhenFetchLands() async throws {
        let initial = MediaItem.imageFixture(
            id: 15,
            renderedTitle: "Tom &#038; &#8220;Jerry&#8221; <b>x</b>"
        )
        let raw = MediaRawText.fixture(rawTitle: "Tom & \"Jerry\" <b>x</b>")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.displayValue(for: .title) == "Tom & “Jerry” x")

        fixture.backend.releaseFetchRawText(id: 15)
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        #expect(fixture.viewModel.displayValue(for: .title) == "Tom & \"Jerry\" x")
    }

    @Test func altTextUpdatesToFetchedServerValue() async throws {
        let initial = MediaItem.imageFixture(id: 16, altText: "Cached alt")
        let raw = MediaRawText.fixture(rawTitle: "Image 16", altText: "Fresh server alt")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.displayValue(for: .altText) == "Cached alt")

        fixture.backend.releaseFetchRawText(id: 16)
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        #expect(fixture.viewModel.displayValue(for: .altText) == "Fresh server alt")
    }

    @Test func altTextShowsVerbatimWithoutStrippingTagsOrDecodingEntities() async throws {
        let verbatimAlt = "Chart: x < 5 and y > 10 &amp; more"
        let initial = MediaItem.imageFixture(id: 17, altText: verbatimAlt)
        let raw = MediaRawText.fixture(rawTitle: "Image 17", altText: verbatimAlt)
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(fixture.viewModel.displayValue(for: .altText) == verbatimAlt)

        fixture.backend.releaseFetchRawText(id: 17)
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        #expect(fixture.viewModel.displayValue(for: .altText) == verbatimAlt)
    }

    @Test func nonEditorStillFetchesRawTextAndRevealsReadOnlyPdfRows() async throws {
        let readOnly = MediaLibraryCapabilities(
            supportsAltEditing: false,
            supportsMetadataEditing: false,
            supportsDeletion: false
        )
        let initial = MediaItem.pdfFixture(
            id: 18,
            renderedTitle: "contract",
            renderedCaption: "<p>contract</p>\n"
        )
        let raw = MediaRawText.fixture(rawTitle: "contract", rawCaption: "Scanned <b>contract</b>", rawDescription: "")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw, capabilities: readOnly)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        #expect(!fixture.viewModel.isEditable(.title))
        #expect(fixture.viewModel.visibleEditableFields == [.title])

        fixture.backend.releaseFetchRawText(id: 18)
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        #expect(fixture.viewModel.visibleEditableFields == [.title, .caption, .description])
        #expect(fixture.viewModel.displayValue(for: .caption) == "Scanned contract")
        #expect(!fixture.viewModel.isEditable(.caption))
    }

    // MARK: - The fetch (tests 19 to 21)

    @Test func appearingTwiceFetchesRawTextOnce() async throws {
        let initial = MediaItem.imageFixture(id: 19)
        let fixture = MediaDetailTestFixture(media: initial, rawText: .fixture())

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.display.rawText != nil }
        fixture.viewModel.onAppear()
        await Task.yield()

        #expect(fixture.backend.fetchRawTextCount(for: 19) == 1)
    }

    @Test func appearingAgainAfterFailedFetchDoesNotRetry() async throws {
        let initial = MediaItem.imageFixture(id: 20)
        let fixture = MediaDetailTestFixture(media: initial)
        fixture.backend.fetchRawTextError = FakeMediaBackendError.injected("Forbidden")

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.rawTextFetchState == .failed }

        fixture.viewModel.onAppear()
        await Task.yield()

        #expect(fixture.backend.fetchRawTextCount(for: 20) == 1)
    }

    @Test func tapBeforeFirstAppearanceStartsFetchAndAppearStartsNoSecondOne() async throws {
        let initial = MediaItem.imageFixture(id: 21)
        let raw = MediaRawText.fixture(rawTitle: "Raw 21")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.requestEdit(for: .title)
        try await fixture.backend.waitForHeldFetchRawText()

        fixture.viewModel.onAppear()
        #expect(fixture.backend.fetchRawTextCount(for: 21) == 1)
        #expect(fixture.viewModel.waitingEditField == .title)

        fixture.backend.releaseFetchRawText(id: 21)
        try await waitUntil { fixture.viewModel.activeEditingField == .title }

        #expect(fixture.backend.fetchRawTextCount(for: 21) == 1)
        #expect(fixture.viewModel.editorValue(for: .title) == "Raw 21")
    }

    // MARK: - Edit taps (tests 22 to 30)

    @Test func tapAfterFetchLandsOpensEditorImmediatelyWithRawHtmlAndNoSecondFetch() async throws {
        let initial = MediaItem.imageFixture(id: 22, renderedCaption: "<p>Rendered</p>")
        let raw = MediaRawText.fixture(rawCaption: "Caption with <b>bold</b>")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        fixture.viewModel.requestEdit(for: .caption)

        #expect(fixture.viewModel.waitingEditField == nil)
        #expect(fixture.viewModel.activeEditingField == .caption)
        #expect(fixture.viewModel.editorValue(for: .caption) == "Caption with <b>bold</b>")
        #expect(fixture.backend.fetchRawTextCount(for: 22) == 1)
    }

    @Test func tapWhileFetchHeldWaitsThenOpensEditorWithRawTitleOnRelease() async throws {
        let initial = MediaItem.imageFixture(id: 23, renderedTitle: "Rendered Title")
        let raw = MediaRawText.fixture(rawTitle: "Tom & \"Jerry\" <b>x</b>")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        fixture.viewModel.requestEdit(for: .title)
        #expect(fixture.viewModel.waitingEditField == .title)
        #expect(fixture.viewModel.activeEditingField == nil)

        fixture.backend.releaseFetchRawText(id: 23)
        try await waitUntil { fixture.viewModel.activeEditingField == .title }

        #expect(fixture.viewModel.waitingEditField == nil)
        #expect(fixture.viewModel.editorValue(for: .title) == "Tom & \"Jerry\" <b>x</b>")
    }

    @Test func tapWhileFetchHeldShowsUnableToEditAlertWhenFetchFails() async throws {
        let initial = MediaItem.imageFixture(id: 24)
        let fixture = MediaDetailTestFixture(media: initial)
        fixture.backend.holdFetchRawText = true
        fixture.backend.fetchRawTextError = FakeMediaBackendError.injected(
            "The Internet connection appears to be offline."
        )
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        fixture.viewModel.requestEdit(for: .title)
        #expect(fixture.viewModel.waitingEditField == .title)

        fixture.backend.releaseFetchRawText(id: 24)
        try await waitUntil { fixture.viewModel.editErrorMessage != nil }

        #expect(Strings.detailUnableToEditTitle == "Unable to edit")
        #expect(fixture.viewModel.editErrorMessage == "The Internet connection appears to be offline.")
        #expect(fixture.viewModel.activeEditingField == nil)
        #expect(fixture.viewModel.waitingEditField == nil)
    }

    @Test func tapAfterFailedFetchRetriesAndRevealsPdfRowsWhenItLands() async throws {
        let initial = MediaItem.pdfFixture(id: 25, renderedTitle: "doc", renderedCaption: "<p>doc</p>")
        let raw = MediaRawText.fixture(rawTitle: "Raw Doc", rawCaption: "Real caption", rawDescription: "")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.fetchRawTextErrorsByCall[1] = FakeMediaBackendError.injected("Offline")

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.rawTextFetchState == .failed }

        #expect(fixture.backend.fetchRawTextCount(for: 25) == 1)
        #expect(fixture.viewModel.visibleEditableFields == [.title])
        #expect(fixture.viewModel.editErrorMessage == nil)

        fixture.viewModel.requestEdit(for: .title)
        try await waitUntil { fixture.viewModel.activeEditingField == .title }

        #expect(fixture.backend.fetchRawTextCount(for: 25) == 2)
        #expect(fixture.viewModel.visibleEditableFields == [.title, .caption, .description])
        #expect(fixture.viewModel.displayValue(for: .caption) == "Real caption")
        #expect(fixture.viewModel.editorValue(for: .title) == "Raw Doc")
    }

    @Test func repeatedFailedTapsShowAlertAndAllowAnotherRetry() async throws {
        let initial = MediaItem.imageFixture(id: 26)
        let raw = MediaRawText.fixture(rawTitle: "Recovered Title")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.fetchRawTextErrorsByCall[1] = FakeMediaBackendError.injected("Error 1")
        fixture.backend.fetchRawTextErrorsByCall[2] = FakeMediaBackendError.injected("Error 2")

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.rawTextFetchState == .failed }

        #expect(fixture.backend.fetchRawTextCount(for: 26) == 1)
        fixture.viewModel.requestEdit(for: .title)
        try await waitUntil { fixture.viewModel.editErrorMessage == "Error 2" }
        #expect(fixture.backend.fetchRawTextCount(for: 26) == 2)
        #expect(fixture.viewModel.waitingEditField == nil)

        fixture.viewModel.editErrorMessage = nil
        fixture.viewModel.requestEdit(for: .title)
        try await waitUntil { fixture.viewModel.activeEditingField == .title }

        #expect(fixture.backend.fetchRawTextCount(for: 26) == 3)
        #expect(fixture.viewModel.editorValue(for: .title) == "Recovered Title")
    }

    @Test func secondRowTapWhileAnotherRowWaitsDoesNothing() async throws {
        let initial = MediaItem.imageFixture(id: 27)
        let raw = MediaRawText.fixture(rawTitle: "Title 27", rawCaption: "Caption 27")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        fixture.viewModel.requestEdit(for: .title)
        fixture.viewModel.requestEdit(for: .caption)

        #expect(fixture.viewModel.waitingEditField == .title)

        fixture.backend.releaseFetchRawText(id: 27)
        try await waitUntil { fixture.viewModel.activeEditingField == .title }

        #expect(fixture.viewModel.activeEditingField == .title)
    }

    @Test func screenDisappearingCancelsWaitingEditButKeepsFetchedRawText() async throws {
        let initial = MediaItem.imageFixture(id: 28, renderedTitle: "Rendered 28")
        let raw = MediaRawText.fixture(rawTitle: "Raw 28")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        fixture.viewModel.requestEdit(for: .title)
        #expect(fixture.viewModel.waitingEditField == .title)

        fixture.viewModel.viewDidDisappear()
        #expect(fixture.viewModel.waitingEditField == nil)

        fixture.backend.releaseFetchRawText(id: 28)
        try await waitUntil { fixture.viewModel.display.rawText != nil }
        await Task.yield()

        #expect(fixture.viewModel.activeEditingField == nil)
        #expect(fixture.viewModel.display.rawText == raw)
    }

    @Test func trashTapCancelsWaitingEditBeforeDeleteStarts() async throws {
        let initial = MediaItem.imageFixture(id: 29)
        let raw = MediaRawText.fixture(rawTitle: "Raw 29")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        fixture.viewModel.requestEdit(for: .title)
        #expect(fixture.viewModel.waitingEditField == .title)

        fixture.viewModel.prepareDeleteConfirmation()
        #expect(fixture.viewModel.waitingEditField == nil)
        #expect(fixture.backend.deleteCallCount == 0)

        fixture.backend.releaseFetchRawText(id: 29)
        try await waitUntil { fixture.viewModel.display.rawText != nil }
        await Task.yield()

        #expect(fixture.viewModel.activeEditingField == nil)
    }

    @Test func shareAndOpenSourceURLCancelWaitingEdit() async throws {
        let initial = MediaItem.imageFixture(id: 291)
        let raw = MediaRawText.fixture(rawTitle: "Raw 291")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        fixture.viewModel.requestEdit(for: .title)
        #expect(fixture.viewModel.waitingEditField == .title)
        fixture.viewModel.openSourceURL()
        #expect(fixture.viewModel.waitingEditField == nil)
        fixture.viewModel.presentedWebPage = nil

        fixture.viewModel.requestEdit(for: .title)
        #expect(fixture.viewModel.waitingEditField == .title)
        fixture.viewModel.share()
        #expect(fixture.viewModel.waitingEditField == nil)
    }

    @Test func altTextRowWaitsForFetchBeforeOpeningEditor() async throws {
        let initial = MediaItem.imageFixture(id: 30, altText: "Old alt")
        let raw = MediaRawText.fixture(rawTitle: "Image 30", altText: "New server alt")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.holdFetchRawText = true
        defer { fixture.backend.releaseAllFetchRawText() }

        fixture.viewModel.onAppear()
        try await fixture.backend.waitForHeldFetchRawText()

        fixture.viewModel.requestEdit(for: .altText)
        #expect(fixture.viewModel.waitingEditField == .altText)
        #expect(fixture.viewModel.activeEditingField == nil)

        fixture.backend.releaseFetchRawText(id: 30)
        try await waitUntil { fixture.viewModel.activeEditingField == .altText }

        #expect(fixture.viewModel.editorValue(for: .altText) == "New server alt")
    }

    // MARK: - Saves (tests 31 to 34)

    @Test func committingUnchangedRawCaptionWithTagStartsNoUpdate() async throws {
        let initial = MediaItem.imageFixture(id: 31, renderedCaption: "<p>Caption with bold</p>")
        let raw = MediaRawText.fixture(rawCaption: "Caption with <b>bold</b>")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        fixture.viewModel.commitField(.caption, value: "Caption with <b>bold</b>")
        await Task.yield()

        #expect(fixture.backend.updateCallCount == 0)
        #expect(fixture.viewModel.inFlightSaveFields.isEmpty)
    }

    @Test func revertingToOriginalRawCaptionWhileSaveIsHeldQueuesRevertSave() async throws {
        let originalRaw = "Original <b>caption</b>"
        let editedRaw = "Edited <i>caption</i>"
        let initial = MediaItem.imageFixture(id: 32, renderedCaption: "<p>Original caption</p>")
        let raw = MediaRawText.fixture(rawCaption: originalRaw)
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        fixture.backend.holdUpdates = true
        defer { fixture.backend.releaseAllUpdates() }

        fixture.viewModel.commitField(.caption, value: editedRaw)
        try await fixture.backend.waitForHeldUpdates(count: 1)
        #expect(fixture.viewModel.displayValue(for: .caption) == "Edited caption")

        fixture.viewModel.commitField(.caption, value: originalRaw)
        #expect(fixture.viewModel.displayValue(for: .caption) == "Original caption")

        fixture.backend.releaseAllUpdates()
        try await waitUntil { !fixture.viewModel.inFlightSaveFields.contains(.caption) }

        #expect(fixture.backend.updateCallCount == 2)
        #expect(fixture.viewModel.displayValue(for: .caption) == "Original caption")
        #expect(fixture.viewModel.editorValue(for: .caption) == originalRaw)
    }

    @Test func successfulSaveOfTaggedCaptionShowsPlainTextInRowRawInEditorAndLeavesOtherRowsUnchanged() async throws {
        let initial = MediaItem.imageFixture(
            id: 33,
            renderedTitle: "Kept Title",
            renderedCaption: "<p>Old</p>",
            renderedDescription: "<p>Kept Description</p>"
        )
        let raw = MediaRawText.fixture(
            rawTitle: "Kept Title",
            rawCaption: "Old",
            rawDescription: "Kept <em>Description</em>",
            altText: "Kept Alt"
        )
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        fixture.viewModel.commitField(.caption, value: "Saved <b>caption</b>")
        try await waitUntil { !fixture.viewModel.inFlightSaveFields.contains(.caption) }

        #expect(fixture.viewModel.displayValue(for: .caption) == "Saved caption")
        #expect(fixture.viewModel.editorValue(for: .caption) == "Saved <b>caption</b>")
        #expect(fixture.viewModel.displayValue(for: .title) == "Kept Title")
        #expect(fixture.viewModel.displayValue(for: .description) == "Kept Description")
        #expect(fixture.viewModel.displayValue(for: .altText) == "Kept Alt")
    }

    // MARK: - Branch 2 tests (test 34)

    @Test func successfulSaveShowsServerValueClearsPendingAndTracksEdit() async throws {
        let initial = MediaItem.imageFixture(id: 7, renderedTitle: "Original")
        let raw = MediaRawText.fixture(rawTitle: "Original")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.updateHandler = { id, field, _ in
            #expect(id == 7)
            #expect(field == .title)
            return MediaRawText.fixture(rawTitle: "Normalized Server Title")
        }

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        fixture.viewModel.commitField(.title, value: "User Typed Title")
        try await waitUntil { !fixture.viewModel.inFlightSaveFields.contains(.title) }

        #expect(fixture.viewModel.displayValue(for: .title) == "Normalized Server Title")
        #expect(fixture.viewModel.display.rawValue(for: .title) == "Normalized Server Title")
        #expect(fixture.viewModel.pendingValues[.title] == nil)
        #expect(fixture.noticePresenter.notices.isEmpty)
        #expect(
            fixture.tracker.events.contains {
                if case .mediaLibraryEditedItemMetadata = $0 { return true }
                return false
            }
        )
    }

    @Test func failedSaveKeepsAttemptedValueAndPostsNotice() async throws {
        let initial = MediaItem.imageFixture(id: 8, renderedCaption: "<p>Old caption</p>")
        let raw = MediaRawText.fixture(rawCaption: "Old caption")
        let fixture = MediaDetailTestFixture(media: initial, rawText: raw)
        fixture.backend.updateError = FakeMediaBackendError.injected("Server unavailable")

        fixture.viewModel.onAppear()
        try await waitUntil { fixture.viewModel.display.rawText != nil }

        fixture.viewModel.commitField(.caption, value: "Draft caption")
        try await waitUntil { !fixture.viewModel.inFlightSaveFields.contains(.caption) }

        #expect(fixture.viewModel.displayValue(for: .caption) == "Draft caption")
        #expect(fixture.viewModel.pendingValues[.caption] == "Draft caption")
        #expect(fixture.noticePresenter.notices.count == 1)
        #expect(fixture.noticePresenter.notices.first?.title == "Unable to save changes")
        #expect(fixture.noticePresenter.notices.first?.message == "Server unavailable")
        #expect(
            !fixture.tracker.events.contains {
                if case .mediaLibraryEditedItemMetadata = $0 { return true }
                return false
            }
        )
    }

    @Test func successfulDeleteTracksEventAndRequestsPop() async {
        let initial = MediaItem.imageFixture(id: 9)
        let fixture = MediaDetailTestFixture(media: initial, rawText: .fixture())

        await fixture.viewModel.delete()

        #expect(fixture.viewModel.shouldPop)
        #expect(!fixture.viewModel.isDeleting)
        #expect(fixture.viewModel.deleteErrorMessage == nil)
        #expect(
            fixture.tracker.events.contains {
                if case .mediaLibraryDeletedItems(let count) = $0 { return count == 1 }
                return false
            }
        )
    }

    // MARK: - Failed-fetch log sanitization

    @Test func rawTextFetchErrorSummaryOmitsResponseBodyAndItemText() {
        let secretBody =
            #"{"title":{"raw":"Secret Title"},"caption":{"raw":"Secret Caption"},"description":{"raw":"Secret Description"}}"#

        let parseSummary = MediaDetailViewModel.rawTextFetchErrorSummary(
            WpApiError.ResponseParsingError(
                reason: "invalid field near Secret Title",
                response: secretBody,
                requestUrl: "https://example.com/wp-json/wp/v2/media/19?context=edit",
                requestMethod: .get
            )
        )
        #expect(parseSummary == "ResponseParsingError")
        #expect(!parseSummary.contains("Secret Title"))
        #expect(!parseSummary.contains("Secret Caption"))
        #expect(!parseSummary.contains("Secret Description"))

        let wpErrorSummary = MediaDetailViewModel.rawTextFetchErrorSummary(
            WpApiError.WpError(
                errorCode: .ForbiddenContext,
                errorMessage: "Sorry, you are not allowed to edit this post.",
                statusCode: 403,
                response: secretBody,
                requestUrl: "https://example.com/wp-json/wp/v2/media/19?context=edit",
                requestMethod: .get
            )
        )
        #expect(wpErrorSummary == "WpError(errorCode: ForbiddenContext, statusCode: 403)")
        #expect(!wpErrorSummary.contains("Secret"))

        let unknownSummary = MediaDetailViewModel.rawTextFetchErrorSummary(
            WpApiError.UnknownError(
                statusCode: 502,
                response: secretBody,
                requestUrl: "https://example.com/wp-json/wp/v2/media/19?context=edit",
                requestMethod: .get
            )
        )
        #expect(unknownSummary == "UnknownError(statusCode: 502)")
        #expect(!unknownSummary.contains("Secret"))

        let requestSummary = MediaDetailViewModel.rawTextFetchErrorSummary(
            WpApiError.RequestExecutionFailed(
                statusCode: nil,
                redirects: nil,
                reason: .genericError(errorMessage: "Secret Title"),
                requestUrl: "https://example.com/wp-json/wp/v2/media/19?context=edit",
                requestMethod: .get
            )
        )
        #expect(requestSummary == "RequestExecutionFailed(reason: genericError)")
        #expect(!requestSummary.contains("Secret"))

        let timedOutWithStatus = MediaDetailViewModel.rawTextFetchErrorSummary(
            WpApiError.RequestExecutionFailed(
                statusCode: 503,
                redirects: nil,
                reason: .httpTimeoutError,
                requestUrl: "https://example.com/wp-json/wp/v2/media/19?context=edit",
                requestMethod: .get
            )
        )
        #expect(timedOutWithStatus == "RequestExecutionFailed(statusCode: 503, reason: httpTimeoutError)")
    }
}
