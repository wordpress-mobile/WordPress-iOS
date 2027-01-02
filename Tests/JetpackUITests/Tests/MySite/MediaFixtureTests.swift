import XCTest

/// Smoke test for Media Library V2 against the HTTP fixtures.
///
/// Exercises the production path from the site menu through `WordPressMediaSiteBackend` and
/// wordpress-rs parsing to the grid and detail screens across two view-context pages of media and
/// edit-context detail fetches. Only reads, so it shares one sign-in.
///
/// Tile labels reflect only that each item loaded and what its MIME type is; they do not prove
/// that `media_details` parsed into a payload. The image's Dimensions row and the PDF's File Size
/// row verify those two payloads. The PDF's Caption row verifies that the detail screen's
/// edit-context fetch parsed and applied raw text. The audio payload is not checked in CI.
final class MediaFixtureTests: JetpackUITestCase {
    override class var backend: Backend { .fixtures }
    override class var resetsAppBeforeEachTest: Bool { false }

    private static let mediaPath = "/wp/v2/sites/106707880/media"
    private static let imageIDs = [384, 383, 382, 381, 379, 377, 376, 375, 374, 373]
    private static let pdfID = 372
    private static let pdfLabel = "Document, sample-brochure.pdf"
    private static let pdfRawCaption = "Smoke test caption"
    private static let mp3ID = 371
    private static let featuredImageID = 384
    private static let featuredImageTitle = "destination-landmark-las-vegas-165799"
    private static let featuredImageDimensions = "4608 × 3072"

    func testMediaLibraryLoadsTwoPagesAndOpensDetails() throws {
        let media = try MySiteScreen(app: app)
            .goToSiteMenu()
            .goToMedia()

        // Wait for both view-context list pages before inspecting tiles so a warm cache's
        // pre-existing 12 tiles cannot satisfy the grid check before page 1 replaces the list
        // and page 2 completes it.
        try waitForMediaListRequests(pages: [1, 2])
        waitForAllTilesLoaded(in: media)
        XCTAssertTrue(
            media.addMenuButton.exists,
            "Expected Add menu button in the Media navigation bar"
        )

        let imageDetail = try media.openTile(id: Self.featuredImageID)
        try waitForSingleItemEditRequest(id: Self.featuredImageID)
        XCTAssertEqual(imageDetail.titleValue, Self.featuredImageTitle)
        let dimensions = try imageDetail.scrollToDimensions()
        XCTAssertTrue(
            dimensions.contains(Self.featuredImageDimensions),
            "Expected Dimensions row to contain \(Self.featuredImageDimensions), got \(dimensions)"
        )

        let mediaAfterImage = try imageDetail.goBackToMedia()
        try mediaAfterImage.wait(until: "PDF tile \(Self.pdfID) to be loaded") {
            let tile = mediaAfterImage.tile(id: Self.pdfID)
            return tile.exists && tile.label == Self.pdfLabel
        }

        let pdfDetail = try mediaAfterImage.openTile(id: Self.pdfID)
        try waitForSingleItemEditRequest(id: Self.pdfID)
        try pdfDetail.wait(until: "PDF Caption row to show raw caption \(Self.pdfRawCaption)") {
            pdfDetail.captionRow.exists && pdfDetail.captionValue == Self.pdfRawCaption
        }
        try pdfDetail.scrollToFileSize()

        // Allow any trailing or unexpected follow-up requests to reach the log before checking it.
        Thread.sleep(forTimeInterval: 2)
        try assertMediaRequestsSucceeded()
    }

    private func waitForMediaListRequests(pages: [Int], timeout: TimeInterval = 20) throws {
        guard let requestLog else {
            throw RequestLogUnavailableError()
        }

        let deadline = Date(timeIntervalSinceNow: timeout)
        while true {
            let requests = try requestLog.requests()
            let allAnswered = pages.allSatisfy { page in
                requests.contains { request in
                    isViewContextMediaListRequest(request, page: page)
                        && request.fixture != nil
                        && (200..<300).contains(request.status)
                }
            }
            if allAnswered {
                return
            }
            guard Date() < deadline else {
                let mediaRequests = requests.filter(isSiteMediaRequest).map(\.description).joined(separator: "\n")
                XCTFail(
                    "Timed out waiting for 2xx fixture responses for view-context media list pages \(pages) "
                        + "with status=inherit,private. Media requests sent:\n\(mediaRequests)"
                )
                return
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
    }

    private func waitForSingleItemEditRequest(id: Int, timeout: TimeInterval = 20) throws {
        guard let requestLog else {
            throw RequestLogUnavailableError()
        }

        let deadline = Date(timeIntervalSinceNow: timeout)
        while true {
            let requests = try requestLog.requests()
            let answered = requests.contains { request in
                isSingleItemEditRequest(request, id: id)
                    && request.fixture != nil
                    && (200..<300).contains(request.status)
            }
            if answered {
                return
            }
            guard Date() < deadline else {
                let mediaRequests = requests.filter(isSiteMediaRequest).map(\.description).joined(separator: "\n")
                XCTFail(
                    "Timed out waiting for 2xx fixture response for single-item edit-context request for media \(id). "
                        + "Media requests sent:\n\(mediaRequests)"
                )
                return
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
    }

    private func waitForAllTilesLoaded(in media: MediaScreen, timeout: TimeInterval = 20) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while true {
            let unmet = unmetTileExpectations(in: media)
            if unmet.isEmpty {
                return
            }
            guard Date() < deadline else {
                XCTFail("Timed out waiting for all 12 media tiles to load:\n\(unmet.joined(separator: "\n"))")
                return
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
    }

    private func unmetTileExpectations(in media: MediaScreen) -> [String] {
        let images = Self.imageIDs.map { id in
            unmetExpectation(forTile: id, in: media, expected: "prefix \"Image\"") { $0.hasPrefix("Image") }
        }
        let pdf = unmetExpectation(forTile: Self.pdfID, in: media, expected: "\"\(Self.pdfLabel)\"") {
            $0 == Self.pdfLabel
        }
        let mp3 = unmetExpectation(forTile: Self.mp3ID, in: media, expected: "prefix \"Audio\"") {
            $0.hasPrefix("Audio")
        }
        return (images + [pdf, mp3]).compactMap { $0 }
    }

    /// Describes why the tile for `id` is not loaded yet, or returns `nil` if it is.
    private func unmetExpectation(
        forTile id: Int,
        in media: MediaScreen,
        expected: String,
        matches: (String) -> Bool
    ) -> String? {
        let tile = media.tile(id: id)
        guard tile.exists else {
            return "media-tile-\(id): missing (expected \(expected))"
        }
        let label = tile.label
        return matches(label) ? nil : "media-tile-\(id): \"\(label)\" (expected \(expected))"
    }

    private func assertMediaRequestsSucceeded() throws {
        guard let requestLog else {
            throw RequestLogUnavailableError()
        }

        let mediaRequests = try requestLog.requests().filter(isSiteMediaRequest)
        let failed = mediaRequests.filter { $0.fixture == nil || !(200..<300).contains($0.status) }
        XCTAssertTrue(
            failed.isEmpty,
            "Unexpected or failed media requests:\n\(failed.map(\.description).joined(separator: "\n"))"
        )

        let editCollectionRequests = mediaRequests.filter { request in
            request.url.path() == Self.mediaPath
                && queryValue(named: "context", in: request) == "edit"
        }
        XCTAssertTrue(
            editCollectionRequests.isEmpty,
            "Unexpected edit-context request on media collection path:\n"
                + "\(editCollectionRequests.map(\.description).joined(separator: "\n"))"
        )

        for page in [1, 2] {
            let count = mediaRequests.filter { isViewContextMediaListRequest($0, page: page) }.count
            XCTAssertEqual(
                count,
                1,
                "Expected exactly 1 view-context list request with status=inherit,private for page \(page), got \(count)"
            )
        }

        for id in [Self.featuredImageID, Self.pdfID] {
            let count = mediaRequests.filter { isSingleItemEditRequest($0, id: id) }.count
            XCTAssertEqual(
                count,
                1,
                "Expected exactly 1 edit-context single-item request for media \(id), got \(count)"
            )
        }
    }

    private func isSiteMediaRequest(_ request: RequestLog.Request) -> Bool {
        let path = request.url.path()
        return path == Self.mediaPath || path.hasPrefix("\(Self.mediaPath)/")
    }

    private func isViewContextMediaListRequest(_ request: RequestLog.Request, page: Int) -> Bool {
        guard request.method == "GET", request.url.path() == Self.mediaPath else {
            return false
        }
        let queryItems = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let hasPage = queryItems.contains { $0.name == "page" && $0.value == "\(page)" }
        let hasInclude = queryItems.contains { $0.name == "include" }
        let isViewContext = queryItems.contains { $0.name == "context" && $0.value == "view" }
        let hasExpectedStatus = queryItems.contains { $0.name == "status" && $0.value == "inherit,private" }
        return hasPage && !hasInclude && isViewContext && hasExpectedStatus
    }

    private func isSingleItemEditRequest(_ request: RequestLog.Request, id: Int) -> Bool {
        request.method == "GET"
            && request.url.path() == "\(Self.mediaPath)/\(id)"
            && queryValue(named: "context", in: request) == "edit"
    }

    private func queryValue(named name: String, in request: RequestLog.Request) -> String? {
        URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == name })?
            .value
    }
}
