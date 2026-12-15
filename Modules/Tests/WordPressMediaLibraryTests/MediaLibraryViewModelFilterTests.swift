import Foundation
import Testing
import WordPressAPI
import WordPressAPIInternal

@testable import WordPressMediaLibrary

@MainActor
struct MediaLibraryViewModelFilterTests {
    private let mixed: [MediaGridItem] = [
        MediaGridItem(testID: 1, kind: .image),
        MediaGridItem(testID: 2, kind: .video),
        MediaGridItem(testID: 3, kind: nil) // unknown
    ]

    @Test func noFilterShowsEverything() {
        let result = MediaLibraryViewModel.applyingKindFilter(mixed, kind: nil)
        #expect(result.map(\.id) == [1, 2, 3])
    }

    @Test func videoFilterShowsOnlyVideos() {
        let result = MediaLibraryViewModel.applyingKindFilter(mixed, kind: .video)
        #expect(result.map(\.id) == [2])
    }

    @Test func unknownKindExcludedFromSpecificFilter() {
        let result = MediaLibraryViewModel.applyingKindFilter(mixed, kind: .image)
        #expect(result.map(\.id) == [1]) // id 3 (unknown) excluded
    }

    @Test func filterClassifiesItemsByMimeTypeAcrossMissingAndMismatchedPayloads() async {
        let audioDetails = AudioMediaDetails(
            fileSize: 4096,
            length: 12,
            lengthFormatted: "0:12",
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
        let videoPress = MediaItem(
            id: 101,
            renderedTitle: "VideoPress Clip",
            slug: "videopress-clip",
            sourceUrl: "https://videos.files.wordpress.com/abc/clip.mp4",
            mimeType: "video/videopress",
            altText: "",
            renderedCaption: "",
            renderedDescription: "",
            dateGmt: Date(timeIntervalSince1970: 1_700_000_000),
            detailsPayload: nil,
            videoPressDetails: VideoPressMediaDetails(
                width: 2024,
                height: 3840,
                videopress: VideoPressDetails(
                    duration: 32_759,
                    poster: "https://videos.files.wordpress.com/abc/poster.jpg"
                )
            )
        )
        let mp4WithAudioPayload = MediaItem(
            id: 102,
            renderedTitle: "No Creation Time MP4",
            slug: "no-creation-time-mp4",
            sourceUrl: "https://example.com/media/no-creation-time.mp4",
            mimeType: "video/mp4",
            altText: "",
            renderedCaption: "",
            renderedDescription: "",
            dateGmt: Date(timeIntervalSince1970: 1_700_000_001),
            detailsPayload: .audio(audioDetails)
        )
        let mp3 = MediaItem(
            id: 103,
            renderedTitle: "Audio Track",
            slug: "audio-track",
            sourceUrl: "https://example.com/media/track.mp3",
            mimeType: "audio/mpeg",
            altText: "",
            renderedCaption: "",
            renderedDescription: "",
            dateGmt: Date(timeIntervalSince1970: 1_700_000_002),
            detailsPayload: .audio(audioDetails)
        )
        let pdf = MediaItem(
            id: 104,
            renderedTitle: "Brochure",
            slug: "brochure",
            sourceUrl: "https://example.com/media/brochure.pdf",
            mimeType: "application/pdf",
            altText: "",
            renderedCaption: "",
            renderedDescription: "",
            dateGmt: Date(timeIntervalSince1970: 1_700_000_003),
            detailsPayload: .document(DocumentMediaDetails(fileSize: 2048))
        )
        let oldImage = MediaItem(
            id: 105,
            renderedTitle: "Old Photo",
            slug: "old-photo",
            sourceUrl: "https://example.com/media/old-photo.jpg",
            mimeType: "image/jpeg",
            altText: "",
            renderedCaption: "",
            renderedDescription: "",
            dateGmt: Date(timeIntervalSince1970: 1_700_000_004),
            detailsPayload: nil
        )

        let fixture = MediaLibraryTestFixture(
            serverItems: [videoPress, mp4WithAudioPayload, mp3, pdf, oldImage].map { .loaded($0) }
        )

        await fixture.viewModel.loadIfNeeded()

        fixture.viewModel.setKind(.video)
        #expect(fixture.viewModel.displayItems.map(\.id) == [101, 102])

        fixture.viewModel.setKind(.audio)
        #expect(fixture.viewModel.displayItems.map(\.id) == [103])

        fixture.viewModel.setKind(.document)
        #expect(fixture.viewModel.displayItems.map(\.id) == [104])

        fixture.viewModel.setKind(.image)
        #expect(fixture.viewModel.displayItems.map(\.id) == [105])
    }
}
