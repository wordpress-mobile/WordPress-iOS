import Foundation

/// A short message for the app-level notice, with an optional action.
public struct MediaNotice {
    public struct Action {
        public let title: String
        public let handler: () -> Void

        public init(title: String, handler: @escaping () -> Void) {
            self.title = title
            self.handler = handler
        }
    }

    public let title: String
    public let message: String?
    public let action: Action?

    public init(title: String, message: String? = nil, action: Action? = nil) {
        self.title = title
        self.message = message
        self.action = action
    }
}

/// App-injected presenter for notices that must stay visible after the
/// screen that posts them is gone. A metadata save keeps running after the
/// user leaves the detail screen, so its failure can't be shown by that
/// screen. The app shows these with its own notice UI.
@MainActor
public protocol MediaNoticePresenting {
    func present(_ notice: MediaNotice)
}
