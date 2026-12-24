import Testing
import WordPressAPI
import WordPressAPIInternal

@testable import WordPressMediaLibrary

struct MediaKindTests {
    @Test func fromMimeTypeClassifiesByPrefix() {
        #expect(MediaKind.from(mimeType: "image/jpeg") == .image)
        #expect(MediaKind.from(mimeType: "image/png") == .image)
        #expect(MediaKind.from(mimeType: "video/mp4") == .video)
        #expect(MediaKind.from(mimeType: "video/videopress") == .video)
        #expect(MediaKind.from(mimeType: "audio/mpeg") == .audio)
        #expect(MediaKind.from(mimeType: "application/pdf") == .document)
        #expect(MediaKind.from(mimeType: "text/plain") == .document)
        #expect(MediaKind.from(mimeType: "") == .document)
    }
}
