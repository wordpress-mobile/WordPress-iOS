import XCTest

/// The detail screen for a single media item.
final class MediaDetailScreen: ScreenObject {
    private let titleRowGetter: ElementGetter = {
        $0.buttons["media-detail-title"]
    }

    var form: XCUIElement { app.collectionViews["media-detail"] }
    var titleRow: XCUIElement { titleRowGetter(app) }
    var captionRow: XCUIElement { app.buttons["media-detail-caption"] }
    var dimensionsRow: XCUIElement { form.staticTexts["media-detail-dimensions"] }
    var fileSizeRow: XCUIElement { form.staticTexts["media-detail-file-size"] }

    /// The title shown in the editable Title row.
    var titleValue: String? {
        titleRow.value as? String
    }

    /// The caption shown in the editable Caption row.
    var captionValue: String? {
        captionRow.value as? String
    }

    init(app: XCUIApplication) throws {
        try super.init(expectedElementGetters: [titleRowGetter], app: app)
    }

    /// Scrolls the lazy detail form to the Dimensions row and returns its accessibility label.
    func scrollToDimensions() throws -> String {
        let row = dimensionsRow
        try scroll(to: row, in: form, waitsForExistence: false)
        return row.label
    }

    /// Scrolls the lazy detail form to the File Size row and returns its accessibility label.
    @discardableResult
    func scrollToFileSize() throws -> String {
        let row = fileSizeRow
        try scroll(to: row, in: form, waitsForExistence: false)
        return row.label
    }

    /// Navigates back to the media library grid.
    func goBackToMedia() throws -> MediaScreen {
        goBack()
        return try MediaScreen(app: app)
    }
}
