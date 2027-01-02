import XCTest

/// The site's media library.
final class MediaScreen: ScreenObject {
    var grid: XCUIElement { app.scrollViews["media-grid"] }
    var addMenuButton: XCUIElement { app.navigationBars.buttons["media-add-menu"] }

    init(app: XCUIApplication) throws {
        try super.init(expectedElementGetters: [Self.navigationBarTitle("Media")], app: app)
    }

    /// The tile for one media item, identified by its server ID.
    ///
    /// Queries any descendant rather than buttons alone so placeholder and failed tiles are visible
    /// to label checks before an item finishes loading.
    func tile(id: Int) -> XCUIElement {
        grid.descendants(matching: .any)["media-tile-\(id)"].firstMatch
    }

    /// Opens the detail screen for the tile with `id`.
    func openTile(id: Int) throws -> MediaDetailScreen {
        try tap(tile(id: id))
        return try MediaDetailScreen(app: app)
    }
}
