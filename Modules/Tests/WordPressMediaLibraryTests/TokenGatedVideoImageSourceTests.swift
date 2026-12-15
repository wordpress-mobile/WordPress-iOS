import Foundation
import Testing
@testable import WordPressMediaLibrary

@MainActor
@Suite("Token-gated video image source")
struct TokenGatedVideoImageSourceTests {
    private struct TestError: Error {}

    @Test func posterAddsTileAndHeaderWidthWithNoHostAndPreservesToken() async {
        let source = FakeVideoPressURLSource()
        source.fetchResults["abcd1234"] = .success(
            VideoPressMediaURLs(
                posterURL: URL(string: "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=T"),
                videoURL: URL(string: "https://videos.files.wordpress.com/abcd1234/clip.mp4?metadata_token=T")
            )
        )

        let tile = await MediaImageSource.resolveTokenGatedSource(
            guid: "abcd1234",
            posterWidth: MediaPosterURL.tileWidth,
            urlSource: source
        )
        let header = await MediaImageSource.resolveTokenGatedSource(
            guid: "abcd1234",
            posterWidth: MediaPosterURL.headerWidth,
            urlSource: source
        )

        guard case .image(let tileURL, let tileCredentials, let tileDecodeSize) = tile else {
            Issue.record("Expected .image for tile, got \(tile)")
            return
        }
        #expect(tileCredentials == .none)
        #expect(tileDecodeSize == nil)
        #expect(baseURLString(tileURL) == "https://videos.files.wordpress.com/abcd1234/clip.jpg")
        #expect(
            querySet(tileURL) == [
                URLQueryItem(name: "metadata_token", value: "T"), URLQueryItem(name: "w", value: "300")
            ]
        )

        guard case .image(let headerURL, let headerCredentials, let headerDecodeSize) = header else {
            Issue.record("Expected .image for header, got \(header)")
            return
        }
        #expect(headerCredentials == .none)
        #expect(headerDecodeSize == nil)
        #expect(baseURLString(headerURL) == "https://videos.files.wordpress.com/abcd1234/clip.jpg")
        #expect(
            querySet(headerURL)
                == [URLQueryItem(name: "metadata_token", value: "T"), URLQueryItem(name: "w", value: "1280")]
        )
    }

    @Test func missingPosterFallsBackToStillFrameWithNoHost() async {
        let videoURL = URL(string: "https://videos.files.wordpress.com/abcd1234/clip.mp4?metadata_token=T")!
        let source = FakeVideoPressURLSource()
        source.fetchResults["abcd1234"] = .success(VideoPressMediaURLs(posterURL: nil, videoURL: videoURL))

        let resolved = await MediaImageSource.resolveTokenGatedSource(
            guid: "abcd1234",
            posterWidth: MediaPosterURL.tileWidth,
            urlSource: source
        )

        #expect(resolved == .stillFrame(videoURL, credentials: .none))
    }

    @Test func unusablePosterSchemeFallsBackToStillFrame() async {
        let videoURL = URL(string: "https://videos.files.wordpress.com/abcd1234/clip.mp4?metadata_token=T")!
        let source = FakeVideoPressURLSource()
        source.fetchResults["abcd1234"] = .success(
            VideoPressMediaURLs(
                posterURL: URL(string: "ftp://videos.files.wordpress.com/abcd1234/clip.jpg"),
                videoURL: videoURL
            )
        )

        let resolved = await MediaImageSource.resolveTokenGatedSource(
            guid: "abcd1234",
            posterWidth: MediaPosterURL.tileWidth,
            urlSource: source
        )

        #expect(resolved == .stillFrame(videoURL, credentials: .none))
    }

    @Test func neitherURLProducesNone() async {
        let source = FakeVideoPressURLSource()
        source.fetchResults["abcd1234"] = .success(VideoPressMediaURLs(posterURL: nil, videoURL: nil))

        let resolved = await MediaImageSource.resolveTokenGatedSource(
            guid: "abcd1234",
            posterWidth: MediaPosterURL.tileWidth,
            urlSource: source
        )

        #expect(resolved == .none)
    }

    @Test func throwingSourceProducesNoneAndSecondAskRetriesFetch() async {
        let source = FakeVideoPressURLSource()
        source.fetchResults["abcd1234"] = .failure(TestError())

        let first = await MediaImageSource.resolveTokenGatedSource(
            guid: "abcd1234",
            posterWidth: MediaPosterURL.tileWidth,
            urlSource: source
        )
        let second = await MediaImageSource.resolveTokenGatedSource(
            guid: "abcd1234",
            posterWidth: MediaPosterURL.tileWidth,
            urlSource: source
        )

        #expect(first == .none)
        #expect(second == .none)
        #expect(source.fetchCounts["abcd1234"] == 2)
    }

    @Test func cachedAnswerResolvesSynchronouslyWithoutFetching() async {
        let source = FakeVideoPressURLSource()
        source.cachedAnswers["abcd1234"] = VideoPressMediaURLs(
            posterURL: URL(string: "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=T"),
            videoURL: nil
        )

        let immediate = MediaImageSource.cachedTokenGatedSource(
            guid: "abcd1234",
            posterWidth: MediaPosterURL.tileWidth,
            urlSource: source
        )
        let resolved = await MediaImageSource.resolveTokenGatedSource(
            guid: "abcd1234",
            posterWidth: MediaPosterURL.tileWidth,
            urlSource: source
        )

        #expect(
            immediate
                == .image(
                    URL(string: "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=T&w=300")!,
                    credentials: .none,
                    decodeSize: nil
                )
        )
        #expect(resolved == immediate)
        #expect(source.fetchCounts["abcd1234", default: 0] == 0)
    }

    @Test func heldFetchShowsNothingUntilReleasedThenResolvesPoster() async {
        let source = FakeVideoPressURLSource()
        source.heldGUIDs.insert("abcd1234")
        source.fetchResults["abcd1234"] = .success(
            VideoPressMediaURLs(
                posterURL: URL(string: "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=T"),
                videoURL: nil
            )
        )

        #expect(
            MediaImageSource.cachedTokenGatedSource(
                guid: "abcd1234",
                posterWidth: MediaPosterURL.tileWidth,
                urlSource: source
            ) == nil
        )

        let task = Task {
            await MediaImageSource.resolveTokenGatedSource(
                guid: "abcd1234",
                posterWidth: MediaPosterURL.tileWidth,
                urlSource: source
            )
        }
        await source.waitForHeldFetch(guid: "abcd1234")
        #expect(
            MediaImageSource.cachedTokenGatedSource(
                guid: "abcd1234",
                posterWidth: MediaPosterURL.tileWidth,
                urlSource: source
            ) == nil
        )

        source.releaseFetch(guid: "abcd1234")
        let resolved = await task.value

        #expect(
            resolved
                == .image(
                    URL(string: "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=T&w=300")!,
                    credentials: .none,
                    decodeSize: nil
                )
        )
    }

    // MARK: - Helpers

    private func baseURLString(_ url: URL) -> String? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.query = nil
        return components.string
    }

    private func querySet(_ url: URL) -> Set<URLQueryItem> {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Set(items)
    }
}
