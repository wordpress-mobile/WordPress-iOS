import Foundation

/// A short message for the app-level notice.
public struct MediaNotice {
    public let title: String
    public let message: String?

    public init(title: String, message: String? = nil) {
        self.title = title
        self.message = message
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
