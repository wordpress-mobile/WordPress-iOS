import Testing
import UIKit
import WebKit

@testable import WordPress

@MainActor
struct ReaderDetailAnchorTests {
    /// The only characters that an HTML ID can't contain are whitespace.
    nonisolated static let ids = [
        "section-2",
        "résumé",
        "見出し",
        "👋",
        "100%",
        "it's",
        #"a"b"#,
        #"a\b"#,
        "a`${b}`",
        "f(x);"
    ]

    @Test("a post opened from a link with an anchor scrolls to it", arguments: ids)
    func scrollsToTheAnchorOfThePostURL(id: String) async throws {
        let screen = try await Screen(postURL: url("https://example.com/post", anchor: id), headingID: id)

        screen.coordinator.webViewDidLoad()
        try await screen.waitForScripts()

        #expect(screen.scrollView.offsets == [Screen.headingOffset])
    }

    @Test("a tap on an anchor in the post scrolls to it", arguments: ids)
    func scrollsToTheTappedAnchor(id: String) async throws {
        let screen = try await Screen(postURL: url("https://example.com/post"), headingID: id)

        try screen.coordinator.handle(url(ReaderWebView.baseURL.absoluteString, anchor: id))
        try await screen.waitForScripts()

        #expect(screen.scrollView.offsets == [Screen.headingOffset])
    }

    @Test("an anchor that isn't in the post doesn't scroll")
    func ignoresAnUnknownAnchor() async throws {
        let screen = try await Screen(postURL: url("https://example.com/post", anchor: "other"), headingID: "heading")

        screen.coordinator.webViewDidLoad()
        try await screen.waitForScripts()

        #expect(screen.scrollView.offsets.isEmpty)
    }

    private func url(_ string: String, anchor: String? = nil) throws -> URL {
        var components = try #require(URLComponents(string: string))
        components.fragment = anchor
        return try #require(components.url)
    }
}

/// The post screen, showing a page with one heading, without the rest of its views.
@MainActor
private final class Screen {
    /// The heading is 1000 points down the page, and the page is 50 points down the screen.
    static let headingOffset = CGPoint(x: 0, y: 1050)

    let scrollView = ScrollViewSpy()
    let coordinator: ReaderDetailCoordinator

    private let webView = ReaderWebView(frame: CGRect(x: 0, y: 50, width: 400, height: 800))
    private let controller: ReaderDetailViewController

    init(postURL: URL, headingID: String) async throws {
        let controller = ReaderDetailViewController.controllerWithPostURL(postURL)
        self.controller = controller
        coordinator = try #require(controller.coordinator)
        controller.scrollView = scrollView
        controller.webView = webView

        let html = """
            <!DOCTYPE html>
            <body style="margin: 0"><div style="height: 1000px"></div><h2 style="margin: 0">Heading</h2></body>
            """
        webView.loadHTMLString(html, baseURL: nil)
        while webView.isLoading {
            try await Task.sleep(for: .milliseconds(10))
        }
        _ = try await webView.callAsyncJavaScript(
            "document.querySelector('h2').id = id; return true",
            arguments: ["id": headingID],
            in: nil,
            contentWorld: .page
        )
    }

    /// Scripts run in order, so the ones sent before this call have finished when it returns.
    func waitForScripts() async throws {
        _ = try await webView.callAsyncJavaScript("return true", arguments: [:], in: nil, contentWorld: .page)
    }
}

/// Records the offsets that it's asked to scroll to.
private final class ScrollViewSpy: UIScrollView {
    private(set) var offsets: [CGPoint] = []

    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        offsets.append(contentOffset)
    }
}
