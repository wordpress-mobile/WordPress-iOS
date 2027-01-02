import AsyncImageKit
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

    @Test func videoPressWithDetailsUsesResizedPosterAndRoundedDuration() {
        let media = makeMedia(
            id: 9,
            mimeType: "video/videopress",
            sourceUrl: "https://videos.files.wordpress.com/abc/clip.mp4",
            videoPressDetails: VideoPressMediaDetails(
                width: 2024,
                height: 3840,
                videopress: VideoPressDetails(
                    duration: 32_759,
                    poster: "https://videos.files.wordpress.com/abc/poster.jpg"
                )
            )
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(
            item.imageSource
                == .image(
                    URL(string: "https://videos.files.wordpress.com/abc/poster.jpg?w=300")!,
                    credentials: .none,
                    decodeSize: nil
                )
        )
        #expect(item.durationString == "0:33")
        #expect(item.aspectRatio == nil)
        #expect(item.accessibilityLabel.hasPrefix("Video"))
    }

    @Test func videoPressWithoutDetailsUsesStillFrameAndNoBadge() {
        let sourceUrl = "https://example.com/wp-content/uploads/clip.mp4"
        let media = makeMedia(id: 10, mimeType: "video/videopress", sourceUrl: sourceUrl)
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))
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
        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))
        #expect(item.durationString == nil)
        #expect(item.aspectRatio == nil)
    }

    @Test func mp4WithoutPayloadUsesVideoKindStillFrameAndNoBadge() {
        let sourceUrl = "https://example.com/wp-content/uploads/raw.mp4"
        let media = makeMedia(id: 12, mimeType: "video/mp4", sourceUrl: sourceUrl)
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))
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
        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))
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
        #expect(item.imageSource == .image(URL(string: mediumUrl)!, credentials: .siteHost, decodeSize: nil))
        #expect(item.aspectRatio == CGFloat(1200) / CGFloat(800))
        #expect(item.durationString == nil)
    }

    @Test func jpegWithoutPayloadUsesSourceImageWithoutAspectRatio() {
        let sourceUrl = "https://example.com/wp-content/uploads/old-2019.jpg"
        let media = makeMedia(id: 15, mimeType: "image/jpeg", sourceUrl: sourceUrl)
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .image)
        #expect(
            item.imageSource
                == .image(
                    URL(string: sourceUrl)!,
                    credentials: .siteHost,
                    decodeSize: ImageSize(width: 300, height: 300)
                )
        )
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

    @Test func videoPressWithEmptyPosterFallsBackToStillFrameAndKeepsDuration() {
        let sourceUrl = "https://videos.files.wordpress.com/abc/clip.mp4"
        let media = makeMedia(
            id: 19,
            mimeType: "video/videopress",
            sourceUrl: sourceUrl,
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(duration: 4000, poster: "")
            )
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))
        #expect(item.durationString == "0:04")
    }

    @Test func videoPressDurationRoundingAndZeroSuppression() {
        let cases: [(UInt64, String?)] = [
            (4000, "0:04"),
            (32_759, "0:33"),
            (500, "0:01"),
            (499, nil),
            (0, nil)
        ]

        for (index, entry) in cases.enumerated() {
            let media = makeMedia(
                id: Int64(20 + index),
                mimeType: "video/videopress",
                sourceUrl: "https://videos.files.wordpress.com/abc/clip.mp4",
                videoPressDetails: VideoPressMediaDetails(
                    width: 1280,
                    height: 720,
                    videopress: VideoPressDetails(
                        duration: entry.0,
                        poster: "https://videos.files.wordpress.com/abc/poster.jpg"
                    )
                )
            )
            let item = MediaGridItem(item: .loaded(media))
            #expect(item.durationString == entry.1)
        }
    }

    @Test func videoPressMaxUInt64DurationClampsWithoutTrapping() {
        let media = makeMedia(
            id: 30,
            mimeType: "video/videopress",
            sourceUrl: "https://videos.files.wordpress.com/abc/clip.mp4",
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(
                    duration: .max,
                    poster: "https://videos.files.wordpress.com/abc/poster.jpg"
                )
            )
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.durationString == "1193046:28:15")
        #expect(item.durationString == MediaGridDuration.string(forSeconds: .max))
    }

    @Test func videoPressPosterValidationHandlesSchemesAndMissingHost() {
        let sourceUrl = "https://videos.files.wordpress.com/abc/clip.mp4"

        let noHost = MediaGridItem(
            item: .loaded(
                makeMedia(
                    id: 31,
                    mimeType: "video/videopress",
                    sourceUrl: sourceUrl,
                    videoPressDetails: VideoPressMediaDetails(
                        width: 1280,
                        height: 720,
                        videopress: VideoPressDetails(duration: 4000, poster: "https://")
                    )
                )
            )
        )
        #expect(noHost.imageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))

        let ftpScheme = MediaGridItem(
            item: .loaded(
                makeMedia(
                    id: 32,
                    mimeType: "video/videopress",
                    sourceUrl: sourceUrl,
                    videoPressDetails: VideoPressMediaDetails(
                        width: 1280,
                        height: 720,
                        videopress: VideoPressDetails(duration: 4000, poster: "ftp://example.com/poster.jpg")
                    )
                )
            )
        )
        #expect(ftpScheme.imageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))

        let uppercaseHTTPS = MediaGridItem(
            item: .loaded(
                makeMedia(
                    id: 33,
                    mimeType: "video/videopress",
                    sourceUrl: sourceUrl,
                    videoPressDetails: VideoPressMediaDetails(
                        width: 1280,
                        height: 720,
                        videopress: VideoPressDetails(
                            duration: 4000,
                            poster: "HTTPS://videos.files.wordpress.com/abc/poster.jpg"
                        )
                    )
                )
            )
        )
        #expect(
            uppercaseHTTPS.imageSource
                == .image(
                    URL(string: "HTTPS://videos.files.wordpress.com/abc/poster.jpg?w=300")!,
                    credentials: .none,
                    decodeSize: nil
                )
        )
    }

    @Test func videoPressDetailsWinOverVideoPayloadInGridItem() {
        let media = makeMedia(
            id: 34,
            mimeType: "video/videopress",
            sourceUrl: "https://videos.files.wordpress.com/abc/clip.mp4",
            detailsPayload: .video(Self.sampleVideoDetails(length: 99)),
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(
                    duration: 4000,
                    poster: "https://videos.files.wordpress.com/abc/poster.jpg"
                )
            )
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(
            item.imageSource
                == .image(
                    URL(string: "https://videos.files.wordpress.com/abc/poster.jpg?w=300")!,
                    credentials: .none,
                    decodeSize: nil
                )
        )
        #expect(item.durationString == "0:04")
    }

    @Test func loadingPlaceholderCarriesLoadingAccessibilityLabel() {
        let item = MediaGridItem(item: MediaListItem(id: 35, state: .loading, media: nil))

        #expect(item.kind == nil)
        #expect(item.accessibilityLabel == "Loading media")
    }

    @Test func failedPlaceholderCarriesFailedAccessibilityLabel() {
        let item = MediaGridItem(item: MediaListItem(id: 36, state: .error(message: "500"), media: nil))

        #expect(item.kind == nil)
        #expect(item.accessibilityLabel == "Media failed to load")
    }

    @Test func audioAndPdfTilesShowPlainTextOfRenderedTitle() {
        let renderedTitle = "Tom &#038; &#8220;Jerry&#8221; <b>x</b>"
        let audio = MediaGridItem(
            item: .loaded(
                makeMedia(
                    id: 37,
                    mimeType: "audio/mpeg",
                    sourceUrl: "https://example.com/wp-content/uploads/track.mp3",
                    renderedTitle: renderedTitle
                )
            )
        )
        let pdf = MediaGridItem(
            item: .loaded(
                makeMedia(
                    id: 38,
                    mimeType: "application/pdf",
                    sourceUrl: "https://example.com/wp-content/uploads/doc.pdf",
                    renderedTitle: renderedTitle
                )
            )
        )

        #expect(audio.displayTitle == "Tom & “Jerry” x")
        #expect(pdf.displayTitle == "Tom & “Jerry” x")
    }

    @Test func pdfWithEmptyRenderedTitleFallsBackToSlug() {
        let pdf = MediaGridItem(
            item: .loaded(
                makeMedia(
                    id: 39,
                    mimeType: "application/pdf",
                    sourceUrl: "https://example.com/wp-content/uploads/doc.pdf",
                    renderedTitle: "",
                    slug: "quarterly-report"
                )
            )
        )

        #expect(pdf.displayTitle == "quarterly-report")
    }

    @Test func mp4WithNegativeCreatedTimestampShowsVideoKindAndDurationBadge() {
        let media = makeMedia(
            id: 40,
            mimeType: "video/mp4",
            sourceUrl: "https://example.com/wp-content/uploads/no-creation-time.mp4",
            detailsPayload: .video(
                VideoMediaDetails(
                    fileSize: 2048,
                    length: 8,
                    width: 1280,
                    height: 720,
                    fileFormat: "mp4",
                    dataFormat: "quicktime",
                    createdTimestamp: -2_082_844_800
                )
            )
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(item.durationString == "0:08")
    }

    @Test func imageAndVideoTilesLeaveDisplayTitleEmpty() {
        let image = MediaGridItem(
            item: .loaded(
                makeMedia(
                    id: 41,
                    mimeType: "image/jpeg",
                    sourceUrl: "https://example.com/wp-content/uploads/photo.jpg",
                    renderedTitle: "Tom &#038; Jerry"
                )
            )
        )
        let video = MediaGridItem(
            item: .loaded(
                makeMedia(
                    id: 42,
                    mimeType: "video/mp4",
                    sourceUrl: "https://example.com/wp-content/uploads/clip.mp4",
                    renderedTitle: "Tom &#038; Jerry"
                )
            )
        )

        #expect(image.displayTitle.isEmpty)
        #expect(video.displayTitle.isEmpty)
    }

    @Test func jpegWithImagePayloadAndAbsentFileSizeUsesSizedImageAndAspectRatio() {
        let mediumUrl = "https://example.com/wp-content/uploads/pre-wp6-300x200.jpg"
        let media = makeMedia(
            id: 43,
            mimeType: "image/jpeg",
            sourceUrl: "https://example.com/wp-content/uploads/pre-wp6.jpg",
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
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .image)
        #expect(item.imageSource == .image(URL(string: mediumUrl)!, credentials: .siteHost, decodeSize: nil))
        #expect(item.aspectRatio == CGFloat(1600) / CGFloat(1200))
    }

    // MARK: - Original-file image loading and credentials

    @Test func jpegWithSizesUsesOriginalWithTileDecodeSizeWhenHostRequiresOriginals() {
        let sourceUrl = "https://example.com/wp-content/uploads/photo.jpg"
        let mediumUrl = "https://example.com/wp-content/uploads/photo-300x200.jpg"
        let media = makeMedia(
            id: 44,
            mimeType: "image/jpeg",
            sourceUrl: sourceUrl,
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
        let item = MediaGridItem(item: .loaded(media), requiresOriginalImageFiles: true)

        #expect(
            item.imageSource
                == .image(
                    URL(string: sourceUrl)!,
                    credentials: .siteHost,
                    decodeSize: ImageSize(width: 300, height: 300)
                )
        )
    }

    @Test func jpegWithUnusableSizesUsesOriginalWithTileDecodeSize() {
        let sourceUrl = "https://example.com/wp-content/uploads/small.jpg"
        let media = makeMedia(
            id: 45,
            mimeType: "image/jpeg",
            sourceUrl: sourceUrl,
            detailsPayload: .image(
                ImageMediaDetails(
                    fileSize: 5000,
                    width: 200,
                    height: 150,
                    file: "small.jpg",
                    sizes: [
                        "custom": ScaledImageDetails(
                            file: "small-custom.jpg",
                            width: 100,
                            height: 75,
                            sourceUrl: "https://example.com/wp-content/uploads/small-custom.jpg"
                        )
                    ]
                )
            )
        )
        let item = MediaGridItem(item: .loaded(media), requiresOriginalImageFiles: false)

        #expect(
            item.imageSource
                == .image(
                    URL(string: sourceUrl)!,
                    credentials: .siteHost,
                    decodeSize: ImageSize(width: 300, height: 300)
                )
        )
    }

    @Test func videoPressPosterIgnoresHostRequiresOriginalsAndUsesNoHostOrDecodeSize() {
        let media = makeMedia(
            id: 46,
            mimeType: "video/videopress",
            sourceUrl: "https://videos.files.wordpress.com/abc/clip.mp4",
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(
                    duration: 10_000,
                    poster: "https://videos.files.wordpress.com/abc/poster.jpg"
                )
            )
        )
        let item = MediaGridItem(item: .loaded(media), requiresOriginalImageFiles: true)

        #expect(
            item.imageSource
                == .image(
                    URL(string: "https://videos.files.wordpress.com/abc/poster.jpg?w=300")!,
                    credentials: .none,
                    decodeSize: nil
                )
        )
    }

    // MARK: - Token-gated videos

    @Test func tokenGatedVideoPressUsesGuidAndKeepsDetailsDurationBadge() {
        let media = makeMedia(
            id: 47,
            mimeType: "video/videopress",
            sourceUrl: "https://videos.files.wordpress.com/AbCd1234/clip.mp4",
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(
                    duration: 15_400,
                    poster: "https://videos.files.wordpress.com/AbCd1234/poster.jpg"
                )
            ),
            jetpackVideoPress: JetpackVideoPress(guid: "AbCd1234", needsPlaybackToken: true)
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(item.imageSource == .tokenGatedVideo(guid: "AbCd1234"))
        #expect(item.durationString == "0:15")
    }

    @Test func tokenGatedSimpleSiteMp4UsesGuidAndKeepsPayloadDurationBadge() {
        let media = makeMedia(
            id: 48,
            mimeType: "video/mp4",
            sourceUrl: "https://private.wordpress.com/wp-content/uploads/car.mp4",
            detailsPayload: .video(Self.sampleVideoDetails(length: 72)),
            jetpackVideoPress: JetpackVideoPress(guid: "hIG8aJCD", needsPlaybackToken: true)
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.kind == .video)
        #expect(item.imageSource == .tokenGatedVideo(guid: "hIG8aJCD"))
        #expect(item.durationString == "1:12")
    }

    @Test func videoPressWithFalseFlagUsesDetailsPosterWithNoHost() {
        let media = makeMedia(
            id: 49,
            mimeType: "video/videopress",
            sourceUrl: "https://videos.files.wordpress.com/AbCd1234/clip.mp4",
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(
                    duration: 10_000,
                    poster: "https://videos.files.wordpress.com/AbCd1234/poster.jpg"
                )
            ),
            jetpackVideoPress: JetpackVideoPress(guid: "AbCd1234", needsPlaybackToken: false)
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(
            item.imageSource
                == .image(
                    URL(string: "https://videos.files.wordpress.com/AbCd1234/poster.jpg?w=300")!,
                    credentials: .none,
                    decodeSize: nil
                )
        )
    }

    @Test func plainMp4WithTrueFlagAndNoGuidUsesStillFrameThroughHost() {
        let sourceUrl = "https://atomicarts0.com/wp-content/uploads/plain.mp4"
        let media = makeMedia(
            id: 50,
            mimeType: "video/mp4",
            sourceUrl: sourceUrl,
            jetpackVideoPress: JetpackVideoPress(guid: nil, needsPlaybackToken: true)
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))
    }

    @Test func videoPressWithUnusablePosterAndFalseFlagFallsBackToStillFrameThroughHost() {
        let sourceUrl = "https://videos.files.wordpress.com/AbCd1234/clip.mp4"
        let media = makeMedia(
            id: 51,
            mimeType: "video/videopress",
            sourceUrl: sourceUrl,
            videoPressDetails: VideoPressMediaDetails(
                width: 1280,
                height: 720,
                videopress: VideoPressDetails(duration: 4000, poster: "ftp://example.com/poster.jpg")
            ),
            jetpackVideoPress: JetpackVideoPress(guid: "AbCd1234", needsPlaybackToken: false)
        )
        let item = MediaGridItem(item: .loaded(media))

        #expect(item.imageSource == .stillFrame(URL(string: sourceUrl)!, credentials: .siteHost))
    }

    // MARK: - Helpers

    private func makeMedia(
        id: Int64,
        mimeType: String,
        sourceUrl: String,
        renderedTitle: String? = nil,
        slug: String? = nil,
        detailsPayload: MediaDetailsPayload? = nil,
        videoPressDetails: VideoPressMediaDetails? = nil,
        jetpackVideoPress: JetpackVideoPress? = nil
    ) -> MediaItem {
        MediaItem(
            id: id,
            renderedTitle: renderedTitle ?? "Item \(id)",
            slug: slug ?? "item-\(id)",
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
