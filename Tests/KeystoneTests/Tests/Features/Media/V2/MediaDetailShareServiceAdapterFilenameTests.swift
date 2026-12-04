import Foundation
import Testing
import UniformTypeIdentifiers
import WordPressMediaLibrary
@testable import WordPress

@MainActor
struct MediaDetailShareServiceAdapterFilenameTests {

    private func resolve(
        suggested: String?,
        mimeType: String?,
        sourceUrl: String = "https://example.com/wp-content/uploads/photo.png"
    ) -> String {
        let item = DownloadableMediaItem(
            sourceUrl: URL(string: sourceUrl)!,
            mimeType: mimeType,
            suggestedFilename: suggested
        )
        return MediaDetailShareServiceAdapter.resolveFilename(for: item)
    }

    @Test func dotSegmentTitleGetsMimeExtension() {
        #expect(resolve(suggested: "Logo v2.0", mimeType: "image/png") == "Logo v2.0.png")
    }

    @Test func matchingExtensionIsKept() {
        #expect(resolve(suggested: "photo.jpg", mimeType: "image/jpeg") == "photo.jpg")
        #expect(resolve(suggested: "photo.jpeg", mimeType: "image/jpeg") == "photo.jpeg")
        #expect(resolve(suggested: "PHOTO.JPG", mimeType: "image/jpeg") == "PHOTO.JPG")
    }

    @Test func missingExtensionDerivedFromMimeType() {
        #expect(resolve(suggested: "vacation", mimeType: "image/png") == "vacation.png")
    }

    @Test func missingExtensionFallsBackToSourceURL() {
        #expect(resolve(suggested: "vacation", mimeType: nil) == "vacation.png")
    }

    @Test func dotSegmentTitleWithoutMimeTypeUsesURLExtension() {
        #expect(resolve(suggested: "Logo v2.0", mimeType: nil) == "Logo v2.0.png")
    }

    @Test func mismatchedRealExtensionIsRetyped() {
        #expect(resolve(suggested: "notes.txt", mimeType: "image/png") == "notes.txt.png")
    }

    @Test func genericMimeTypeKeepsRealExtension() {
        #expect(resolve(suggested: "report.pdf", mimeType: "application/octet-stream") == "report.pdf")
    }

    @Test func longNameTruncatesStemAndKeepsExtension() {
        let longStem = String(repeating: "a", count: 250)
        let resolved = resolve(suggested: "\(longStem).jpg", mimeType: "image/jpeg")
        #expect(resolved == "\(String(repeating: "a", count: 200)).jpg")
    }

    @Test func longMultibyteNameFitsTheFileSystemLimit() {
        let family = "👨‍👩‍👧‍👦"
        let title = String(repeating: family, count: 30)
        let resolved = resolve(suggested: title, mimeType: "image/png")
        #expect(resolved.utf8.count <= 255)
        #expect(resolved.hasSuffix(".png"))
        let stem = String(resolved.dropLast(".png".count))
        #expect(!stem.isEmpty)
        #expect(stem == String(repeating: family, count: stem.count))

        let url = URL.temporaryDirectory.appending(path: resolved)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(FileManager.default.createFile(atPath: url.path, contents: Data()))
    }

    @Test func numberedDuplicateOfAFullLengthNameFitsTheFileSystemLimit() {
        let item = DownloadableMediaItem(
            sourceUrl: URL(string: "https://example.com/wp-content/uploads/photo.png")!,
            mimeType: "image/png",
            suggestedFilename: String(repeating: "👨‍👩‍👧‍👦", count: 30)
        )
        let first = MediaDetailShareServiceAdapter.uniqueFilename(for: item, against: [])
        let second = MediaDetailShareServiceAdapter.uniqueFilename(for: item, against: [first])
        #expect(second != first)
        #expect(second.utf8.count <= 255)
        #expect(second.hasSuffix("-2.png"))
    }

    @Test func unusableNamesFallBackToMedia() {
        #expect(resolve(suggested: "", mimeType: "image/png") == "media.png")
        #expect(resolve(suggested: ".", mimeType: "image/png") == "media.png")
        #expect(resolve(suggested: "..", mimeType: "image/png") == "media.png")
    }

    @Test func nilSuggestionUsesURLFilename() {
        #expect(resolve(suggested: nil, mimeType: "image/png") == "photo.png")
    }
}
