import XCTest

final class CommentsV2Screen: ScreenObject {
    enum Filter: String {
        case all, pending, approved, spam, trash
    }

    private static func rows(in app: XCUIApplication) -> XCUIElementQuery {
        let list = app.collectionViews["comments-list"]
        return list.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'comment-row-'"))
    }

    var firstRow: XCUIElement { Self.rows(in: app).firstMatch }
    var emptyState: XCUIElement { app.descendants(matching: .any)["comments-empty-state"] }
    var errorState: XCUIElement { app.descendants(matching: .any)["comments-error-state"] }

    init(app: XCUIApplication) throws {
        try super.init(expectedElementGetters: [{ Self.rows(in: $0).firstMatch }], app: app)
    }

    func select(_ filter: Filter) throws {
        try select(tab: app.buttons[filter.rawValue])
    }

    func row(id: Int) -> XCUIElement {
        Self.rows(in: app)["comment-row-\(id)"]
    }

    func goToFirstComment() throws -> CommentDetailV2Screen {
        try tap(firstRow)
        return try CommentDetailV2Screen(app: app)
    }
}
