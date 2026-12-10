import XCTest

final class CommentDetailV2Screen: ScreenObject {
    private let replyButtonGetter: ElementGetter = { $0.buttons["comment-detail-reply-button"] }

    var replyButton: XCUIElement { replyButtonGetter(app) }

    init(app: XCUIApplication) throws {
        try super.init(expectedElementGetters: [replyButtonGetter], app: app)
    }

    func authorHeader(named name: String) -> XCUIElement {
        let header = NSPredicate(format: "label BEGINSWITH %@", name)
        return app.otherElements["comment-detail"].buttons.matching(header).firstMatch
    }
}
