import Foundation
import Testing
@testable import WordPressMediaLibrary

@Suite("MediaPosterURL")
struct MediaPosterURLTests {
    @Test func urlWithoutQueryGainsWidth() {
        let base = URL(string: "https://videos.files.wordpress.com/abc123/poster.jpg")!
        let resized = MediaPosterURL.settingWidth(300, on: base)

        #expect(resized.absoluteString == "https://videos.files.wordpress.com/abc123/poster.jpg?w=300")
    }

    @Test func urlWithOtherQueryParameterKeepsItAndGainsWidth() {
        let base = URL(string: "https://videos.files.wordpress.com/abc123/poster.jpg?quality=80")!
        let resized = MediaPosterURL.settingWidth(300, on: base)

        #expect(resized.absoluteString == "https://videos.files.wordpress.com/abc123/poster.jpg?quality=80&w=300")
    }

    @Test func urlWithExistingWidthGetsNewValueOnce() {
        let base = URL(string: "https://videos.files.wordpress.com/abc123/poster.jpg?w=640")!
        let resized = MediaPosterURL.settingWidth(1280, on: base)

        #expect(resized.absoluteString == "https://videos.files.wordpress.com/abc123/poster.jpg?w=1280")
    }

    @Test func urlWithDuplicateWidthParametersEndsWithOne() {
        let base = URL(string: "https://videos.files.wordpress.com/abc123/poster.jpg?w=100&foo=bar&w=640")!
        let resized = MediaPosterURL.settingWidth(300, on: base)

        #expect(resized.absoluteString == "https://videos.files.wordpress.com/abc123/poster.jpg?foo=bar&w=300")
    }

    @Test func urlWithMetadataTokenKeepsTokenUnchanged() {
        let token = "abc.def-123_456%2B789"
        let base = URL(string: "https://videos.files.wordpress.com/abc123/poster.jpg?metadata_token=\(token)")!
        let resized = MediaPosterURL.settingWidth(1280, on: base)

        #expect(
            resized.absoluteString
                == "https://videos.files.wordpress.com/abc123/poster.jpg?metadata_token=\(token)&w=1280"
        )
    }
}
