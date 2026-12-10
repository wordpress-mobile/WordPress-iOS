import XCTest

/// The details of one notification.
final class NotificationDetailsScreen: ScreenObject {
    enum Destination {
        case titled(String)
        case comment
    }

    init(_ destination: Destination, app: XCUIApplication) throws {
        let element: ElementGetter = switch destination {
        case let .titled(title): { $0.navigationBars[title] }
        case .comment: { $0.buttons["comment-detail-reply-button"] }
        }
        try super.init(expectedElementGetters: [element], app: app)
    }

    /// Steps to the newer notification, the one above this one in the list.
    func goToNextNotification(expecting destination: Destination) throws -> NotificationDetailsScreen {
        try tap(app.buttons["Next notification"])
        return try NotificationDetailsScreen(destination, app: app)
    }

    /// Steps to the older notification, the one below this one in the list.
    func goToPreviousNotification(expecting destination: Destination) throws -> NotificationDetailsScreen {
        try tap(app.buttons["Previous notification"])
        return try NotificationDetailsScreen(destination, app: app)
    }
}
