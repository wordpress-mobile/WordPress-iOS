import CoreGraphics
import Foundation
import Testing
import WordPressAPI
import WordPressAPIInternal

@testable import WordPressMediaLibrary

struct MediaGridItemKindTests {
    @Test func failedWithoutDataHasUnknownKind() {
        let item = MediaGridItem(item: MediaItemBuilder.failedNoData(id: 1))
        #expect(item.kind == nil)
    }

    @Test func missingHasUnknownKind() {
        let item = MediaGridItem(item: MediaItemBuilder.missing(id: 2))
        #expect(item.kind == nil)
    }

    @Test func videoPressWithoutDetailsUsesStillFrameAndNoBadge() {
        let sourceUrl = "https://example.com/wp-content/uploads/clip.mp4"
        let media = makeMedia(id: 10, mimeType: "video/videopress", sourceUrl: sourceUrl)
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!))
        #expect(item.durationString == nil)
        #expect(item.aspectRatio == nil)
        #expect(item.accessibilityLabel.hasPrefix("Video"))
    }

    @Test func mp4WithAudioPayloadUsesVideoKindStillFrameAndNoBadge() {
        let sourceUrl = "https://example.com/wp-content/uploads/no-creation-time.mp4"
        let media = makeMedia(
            id: 11,
            mimeType: "video/mp4",
            sourceUrl: sourceUrl,
            detailsPayload: .audio(Self.sampleAudioDetails(length: 42))
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!))
        #expect(item.durationString == nil)
        #expect(item.aspectRatio == nil)
    }

    @Test func mp4WithoutPayloadUsesVideoKindStillFrameAndNoBadge() {
        let sourceUrl = "https://example.com/wp-content/uploads/raw.mp4"
        let media = makeMedia(id: 12, mimeType: "video/mp4", sourceUrl: sourceUrl)
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!))
        #expect(item.durationString == nil)
        #expect(item.aspectRatio == nil)
    }

    @Test func mp4WithVideoPayloadUsesStillFrameAndPayloadDuration() {
        let sourceUrl = "https://example.com/wp-content/uploads/movie.mp4"
        let media = makeMedia(
            id: 13,
            mimeType: "video/mp4",
            sourceUrl: sourceUrl,
            detailsPayload: .video(Self.sampleVideoDetails(length: 95))
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!))
        #expect(item.durationString == "1:35")
        #expect(item.aspectRatio == nil)
    }

    @Test func jpegWithImagePayloadUsesSizedImageAndAspectRatio() {
        let mediumUrl = "https://example.com/wp-content/uploads/photo-300x200.jpg"
        let media = makeMedia(
            id: 14,
            mimeType: "image/jpeg",
            sourceUrl: "https://example.com/wp-content/uploads/photo.jpg",
            detailsPayload: .image(
                ImageMediaDetails(
                    fileSize: 50_000,
                    width: 1200,
                    height: 800,
                    file: "photo.jpg",
                    sizes: [
                        "medium": ScaledImageDetails(
                            file: "photo-300x200.jpg",
                            width: 300,
                            height: 200,
                            sourceUrl: mediumUrl
                        )
                    ]
                )
            )
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .image)
        #expect(item.imageSource == .image(URL(string: mediumUrl)!))
        #expect(item.aspectRatio == CGFloat(1200) / CGFloat(800))
        #expect(item.durationString == nil)
    }

    @Test func jpegWithoutPayloadUsesSourceImageWithoutAspectRatio() {
        let sourceUrl = "https://example.com/wp-content/uploads/old-2019.jpg"
        let media = makeMedia(id: 15, mimeType: "image/jpeg", sourceUrl: sourceUrl)
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .image)
        #expect(item.imageSource == .image(URL(string: sourceUrl)!))
        #expect(item.aspectRatio == nil)
        #expect(item.durationString == nil)
        #expect(item.accessibilityLabel.hasPrefix("Image"))
    }

    @Test func audioWithVideoPayloadUsesAudioKindWithNoImageOrBadge() {
        let media = makeMedia(
            id: 16,
            mimeType: "audio/mpeg",
            sourceUrl: "https://example.com/wp-content/uploads/track.mp3",
            detailsPayload: .video(Self.sampleVideoDetails(length: 60))
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .audio)
        #expect(item.imageSource == .none)
        #expect(item.durationString == nil)
        #expect(item.aspectRatio == nil)
    }

    @Test func audioWithoutPayloadUsesAudioKind() {
        let media = makeMedia(
            id: 17,
            mimeType: "audio/mpeg",
            sourceUrl: "https://example.com/wp-content/uploads/song.mp3"
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .audio)
        #expect(item.imageSource == .none)
        #expect(item.durationString == nil)
    }

    @Test func pdfWithoutPayloadUsesDocumentKindAndFilenameLabel() {
        let media = makeMedia(
            id: 18,
            mimeType: "application/pdf",
            sourceUrl: "https://example.com/wp-content/uploads/brochure.pdf"
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .document)
        #expect(item.imageSource == .none)
        #expect(item.durationString == nil)
        #expect(item.accessibilityLabel == "Document, brochure.pdf")
    }

    // MARK: - Helpers

    private func makeMedia(
        id: Int64,
        mimeType: String,
        sourceUrl: String,
        detailsPayload: MediaDetailsPayload? = nil
    ) -> MediaItem {
        MediaItem(
            id: id,
            rawTitle: "Item \(id)",
            slug: "item-\(id)",
            sourceUrl: sourceUrl,
            mimeType: mimeType,
            altText: "",
            rawCaption: "",
            rawDescription: "",
            dateGmt: Date(timeIntervalSince1970: 1_700_000_000),
            detailsPayload: detailsPayload
        )
    }

    private static func sampleVideoDetails(length: UInt32) -> VideoMediaDetails {
        VideoMediaDetails(
            fileSize: 2048,
            length: length,
            width: 1920,
            height: 1080,
            fileFormat: "mp4",
            dataFormat: "quicktime",
            createdTimestamp: nil
        )
    }

    private static func sampleAudioDetails(length: UInt64) -> AudioMediaDetails {
        AudioMediaDetails(
            fileSize: 1024,
            length: length,
            lengthFormatted: "0:42",
            dataFormat: "mp4",
            codec: nil,
            sampleRate: nil,
            channels: nil,
            bitsPerSample: nil,
            lossless: nil,
            channelMode: nil,
            bitrate: nil,
            compressionRatio: nil,
            fileFormat: "mp4"
        )
    }
}
