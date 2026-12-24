import Testing
@testable import WordPressMediaLibrary

@Suite("MediaPlainText")
struct MediaPlainTextTests {
    @Test func stripsTagsAndDecodesNumericAndNamedEntities() {
        let input = "Tom &#038; &#8220;Jerry&#8221; <b>x</b>"
        #expect(MediaPlainText.from(input) == "Tom & “Jerry” x")
    }

    @Test func stripsStockPhotoParagraphLinkAndTrailingNewline() {
        let input = "<p>Photo by op23 on <a href=\"https://example.com/p/1\" rel=\"nofollow\">Pexels.com</a></p>\n"
        #expect(MediaPlainText.from(input) == "Photo by op23 on Pexels.com")
    }

    @Test func attachmentImageLinkParagraphBecomesEmpty() {
        let input = "<p class=\"attachment\"><a href=\"https://example.com/photo.jpg\"><img src=\"https://example.com/photo-300x200.jpg\" alt=\"\" /></a></p>\n"
        #expect(MediaPlainText.from(input).isEmpty)
    }

    @Test func decodesLessThanEntityAfterTagStripping() {
        #expect(MediaPlainText.from("a &lt; b") == "a < b")
    }

    @Test func stripsTagsFromRawTextAndKeepsPlainQuotesAndAmpersand() {
        let input = "Tom & \"Jerry\" <b>x</b>"
        #expect(MediaPlainText.from(input) == "Tom & \"Jerry\" x")
    }

    @Test func twoParagraphsBecomeTwoLinesWithoutOuterLineBreaks() {
        let input = "<p>First paragraph</p>\n<p>Second paragraph</p>\n"
        #expect(MediaPlainText.from(input) == "First paragraph\nSecond paragraph")
    }

    @Test func emptyTextRemainsEmpty() {
        #expect(MediaPlainText.from("").isEmpty)
    }
}
