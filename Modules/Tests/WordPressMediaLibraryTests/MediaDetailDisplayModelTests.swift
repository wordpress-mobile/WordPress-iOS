import AsyncImageKit
import Foundation
import Testing
import WordPressAPI
import WordPressAPIInternal
@testable import WordPressMediaLibrary

@Suite("MediaDetailDisplayModel")
struct MediaDetailDisplayModelTests {
    @Test func videoPressItemUsesDetailsDimensionsNoFileSizeAndResizedPoster() {
        let media = makeMedia(
            mimeType: "video/videopress",
            sourceUrl: "https://videos.files.wordpress.com/abc/clip.mp4",
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(
                    duration: 32_759,
                    poster: "https://videos.files.wordpress.com/abc/poster.jpg"
                )
            )
        )

        let model = MediaDetailDisplayModel(media: media)

        #expect(model.kind == .video)
        #expect(model.dimensionsString == "1280 × 720")
        #expect(model.fileSizeString == nil)
        #expect(
            model.headerImageSource
                == .image(
                    URL(string: "https://videos.files.wordpress.com/abc/poster.jpg?w=1280")!,
                    credentials: .none,
                    decodeSize: nil
                )
        )
    }

    @Test func videoPressItemWithEmptyPosterFallsBackToStillFrame() {
        let sourceUrl = "https://videos.files.wordpress.com/abc/clip.mp4"
        let media = makeMedia(
            mimeType: "video/videopress",
            sourceUrl: sourceUrl,
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(duration: 4000, poster: "")
            )
        )

        let model = MediaDetailDisplayModel(media: media)

        #expect(model.kind == .video)
        #expect(model.headerImageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))
        #expect(model.dimensionsString == "1280 × 720")
    }

    @Test func plainVideoUsesPayloadDimensionsAndFileSize() {
        let sourceUrl = "https://example.com/uploads/clip.mp4"
        let media = makeMedia(
            mimeType: "video/mp4",
            sourceUrl: sourceUrl,
            detailsPayload: .video(Self.sampleVideoDetails(fileSize: 2_500_000, width: 1920, height: 1080))
        )

        let model = MediaDetailDisplayModel(media: media)

        #expect(model.kind == .video)
        #expect(model.dimensionsString == "1920 × 1080")
        #expect(model.fileSizeString == "2.5 MB")
        #expect(model.headerImageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))
    }

    @Test func imageUsesPayloadDimensionsFileSizeAndSizedHeaderImage() {
        let mediumUrl = "https://example.com/uploads/photo-300x200.jpg"
        let media = makeMedia(
            mimeType: "image/jpeg",
            sourceUrl: "https://example.com/uploads/photo.jpg",
            detailsPayload: .image(
                ImageMediaDetails(
                    fileSize: 500_000,
                    width: 4032,
                    height: 3024,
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

        let model = MediaDetailDisplayModel(media: media)

        #expect(model.kind == .image)
        #expect(model.dimensionsString == "4032 × 3024")
        #expect(model.fileSizeString == "500 KB")
        #expect(model.headerImageSource == .image(URL(string: mediumUrl)!, credentials: .siteHost, decodeSize: nil))
    }

    @Test func itemWithoutPayloadHasNoDimensionsAndNoFileSize() {
        let media = makeMedia(
            mimeType: "image/jpeg",
            sourceUrl: "https://example.com/uploads/old.jpg"
        )

        let model = MediaDetailDisplayModel(media: media)

        #expect(model.kind == .image)
        #expect(model.dimensionsString == nil)
        #expect(model.fileSizeString == nil)
        #expect(
            model.headerImageSource
                == .image(
                    URL(string: "https://example.com/uploads/old.jpg")!,
                    credentials: .siteHost,
                    decodeSize: ImageSize(width: 1024, height: 1024)
                )
        )
    }

    @Test func audioWithVideoPayloadHidesDimensionsButShowsFileSize() {
        let media = makeMedia(
            mimeType: "audio/mpeg",
            sourceUrl: "https://example.com/uploads/track.mp3",
            detailsPayload: .video(Self.sampleVideoDetails(fileSize: 3_000_000, width: 640, height: 480))
        )

        let model = MediaDetailDisplayModel(media: media)

        #expect(model.kind == .audio)
        #expect(model.dimensionsString == nil)
        #expect(model.fileSizeString == "3 MB")
        #expect(model.headerImageSource == .none)
    }

    @Test func zeroWidthOrHeightHidesDimensionsFromAnySource() {
        let zeroWidthVideoPress = MediaDetailDisplayModel(
            media: makeMedia(
                mimeType: "video/videopress",
                sourceUrl: "https://videos.files.wordpress.com/abc/clip.mp4",
                videoPressDetails: VideoPressMediaDetails(
                    width: 0,
                    height: 720,
                    videopress: VideoPressDetails(duration: 4000, poster: "")
                )
            )
        )
        let zeroHeightVideoPress = MediaDetailDisplayModel(
            media: makeMedia(
                mimeType: "video/videopress",
                sourceUrl: "https://videos.files.wordpress.com/abc/clip.mp4",
                videoPressDetails: VideoPressMediaDetails(
                    width: 1280,
                    height: 0,
                    videopress: VideoPressDetails(duration: 4000, poster: "")
                )
            )
        )
        let zeroImage = MediaDetailDisplayModel(
            media: makeMedia(
                mimeType: "image/jpeg",
                sourceUrl: "https://example.com/uploads/empty.jpg",
                detailsPayload: .image(
                    ImageMediaDetails(fileSize: 1000, width: 0, height: 0, file: "empty.jpg", sizes: nil)
                )
            )
        )

        #expect(zeroWidthVideoPress.dimensionsString == nil)
        #expect(zeroHeightVideoPress.dimensionsString == nil)
        #expect(zeroImage.dimensionsString == nil)
    }

    @Test func mp4WithAudioPayloadHidesDimensionsButShowsFileSize() {
        let media = makeMedia(
            mimeType: "video/mp4",
            sourceUrl: "https://example.com/uploads/no-creation-time.mp4",
            detailsPayload: .audio(Self.sampleAudioDetails(fileSize: 4_000_000))
        )

        let model = MediaDetailDisplayModel(media: media)

        #expect(model.kind == .video)
        #expect(model.dimensionsString == nil)
        #expect(model.fileSizeString == "4 MB")
    }

    @Test func videoPressDetailsWinOverVideoPayloadForDimensionsAndHeader() {
        let media = makeMedia(
            mimeType: "video/videopress",
            sourceUrl: "https://videos.files.wordpress.com/abc/clip.mp4",
            detailsPayload: .video(Self.sampleVideoDetails(fileSize: 5_000_000, width: 640, height: 360)),
            videoPressDetails: VideoPressMediaDetails(
                width: 2024,
                height: 3840,
                videopress: VideoPressDetails(
                    duration: 32_759,
                    poster: "https://videos.files.wordpress.com/abc/poster.jpg"
                )
            )
        )

        let model = MediaDetailDisplayModel(media: media)

        #expect(model.dimensionsString == "2024 × 3840")
        #expect(model.fileSizeString == "5 MB")
        #expect(
            model.headerImageSource
                == .image(
                    URL(string: "https://videos.files.wordpress.com/abc/poster.jpg?w=1280")!,
                    credentials: .none,
                    decodeSize: nil
                )
        )
    }

    @Test func imageWithAbsentFileSizeShowsDimensionsAndHidesFileSize() {
        let mediumUrl = "https://example.com/uploads/pre-wp6-300x200.jpg"
        let media = makeMedia(
            mimeType: "image/jpeg",
            sourceUrl: "https://example.com/uploads/pre-wp6.jpg",
            detailsPayload: .image(
                ImageMediaDetails(
                    fileSize: nil,
                    width: 1600,
                    height: 1200,
                    file: "2020/04/pre-wp6.jpg",
                    sizes: [
                        "medium": ScaledImageDetails(
                            file: "pre-wp6-300x200.jpg",
                            width: 300,
                            height: 200,
                            sourceUrl: mediumUrl
                        )
                    ]
                )
            )
        )

        let model = MediaDetailDisplayModel(media: media)

        #expect(model.kind == .image)
        #expect(model.dimensionsString == "1600 × 1200")
        #expect(model.fileSizeString == nil)
        #expect(model.headerImageSource == .image(URL(string: mediumUrl)!, credentials: .siteHost, decodeSize: nil))
    }

    @Test func imageWithSizesUsesOriginalWithHeaderDecodeSizeWhenHostRequiresOriginals() {
        let sourceUrl = "https://example.com/uploads/photo.jpg"
        let mediumUrl = "https://example.com/uploads/photo-300x200.jpg"
        let media = makeMedia(
            mimeType: "image/jpeg",
            sourceUrl: sourceUrl,
            detailsPayload: .image(
                ImageMediaDetails(
                    fileSize: 500_000,
                    width: 4032,
                    height: 3024,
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

        let model = MediaDetailDisplayModel(media: media, requiresOriginalImageFiles: true)

        #expect(
            model.headerImageSource
                == .image(
                    URL(string: sourceUrl)!,
                    credentials: .siteHost,
                    decodeSize: ImageSize(width: 1024, height: 1024)
                )
        )
    }

    @Test func tokenGatedVideoPressHeaderUsesGuid() {
        let media = makeMedia(
            mimeType: "video/videopress",
            sourceUrl: "https://videos.files.wordpress.com/AbCd1234/clip.mp4",
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(
                    duration: 12_000,
                    poster: "https://videos.files.wordpress.com/AbCd1234/poster.jpg"
                )
            ),
            jetpackVideoPress: JetpackVideoPress(guid: "AbCd1234", needsPlaybackToken: true)
        )

        let model = MediaDetailDisplayModel(media: media)

        #expect(model.headerImageSource == .tokenGatedVideo(guid: "AbCd1234"))
    }

    @Test func videoPressWithFalseFlagUsesHeaderPosterWithNoHost() {
        let media = makeMedia(
            mimeType: "video/videopress",
            sourceUrl: "https://videos.files.wordpress.com/AbCd1234/clip.mp4",
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(
                    duration: 12_000,
                    poster: "https://videos.files.wordpress.com/AbCd1234/poster.jpg"
                )
            ),
            jetpackVideoPress: JetpackVideoPress(guid: "AbCd1234", needsPlaybackToken: false)
        )

        let model = MediaDetailDisplayModel(media: media)

        #expect(
            model.headerImageSource
                == .image(
                    URL(string: "https://videos.files.wordpress.com/AbCd1234/poster.jpg?w=1280")!,
                    credentials: .none,
                    decodeSize: nil
                )
        )
    }

    // MARK: - Helpers

    private func makeMedia(
        mimeType: String,
        sourceUrl: String,
        detailsPayload: MediaDetailsPayload? = nil,
        videoPressDetails: VideoPressMediaDetails? = nil,
        jetpackVideoPress: JetpackVideoPress? = nil
    ) -> MediaItem {
        MediaItem(
            id: 42,
            renderedTitle: "Sample",
            slug: "sample",
            sourceUrl: sourceUrl,
            mimeType: mimeType,
            altText: "",
            renderedCaption: "",
            renderedDescription: "",
            dateGmt: Date(timeIntervalSince1970: 1_700_000_000),
            detailsPayload: detailsPayload,
            videoPressDetails: videoPressDetails,
            jetpackVideoPress: jetpackVideoPress
        )
    }

    private static func sampleVideoDetails(fileSize: UInt64, width: UInt32, height: UInt32) -> VideoMediaDetails {
        VideoMediaDetails(
            fileSize: fileSize,
            length: 10,
            width: width,
            height: height,
            fileFormat: "mp4",
            dataFormat: "quicktime",
            createdTimestamp: nil
        )
    }

    private static func sampleAudioDetails(fileSize: UInt64) -> AudioMediaDetails {
        AudioMediaDetails(
            fileSize: fileSize,
            length: 10,
            lengthFormatted: "0:10",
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
