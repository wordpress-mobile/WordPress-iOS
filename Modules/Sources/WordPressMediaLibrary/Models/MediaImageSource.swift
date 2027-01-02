import AsyncImageKit
import Foundation
import WordPressAPI
import WordPressAPIInternal

/// Whether a media image or video still frame loads through the site's media
/// host or without credentials (for example, a VideoPress poster or tokenized
/// VideoPress URL).
enum MediaImageCredentials: Equatable, Sendable {
    case siteHost
    case none

    func resolveHost(_ siteHost: any MediaHostProtocol) -> (any MediaHostProtocol)? {
        switch self {
        case .siteHost: return siteHost
        case .none: return nil
        }
    }

    func imageRequest(for url: URL, decodeSize: ImageSize?, siteHost: any MediaHostProtocol) -> ImageRequest {
        ImageRequest(url: url, host: resolveHost(siteHost), options: ImageRequestOptions(size: decodeSize))
    }
}

/// How a grid tile or detail header loads its preview image.
enum MediaImageSource: Equatable, Sendable {
    static let tileOriginalDecodeSize = ImageSize(width: 300, height: 300)
    static let headerOriginalDecodeSize = ImageSize(width: 1024, height: 1024)

    case image(URL, credentials: MediaImageCredentials, decodeSize: ImageSize? = nil)
    case stillFrame(URL, credentials: MediaImageCredentials)
    case tokenGatedVideo(guid: String)
    case none

    /// The one rule for an item's preview image, shared by the grid tile and
    /// the detail header. `posterWidth` sizes a VideoPress poster;
    /// `originalImageDecodeSize` caps decoded pixels whenever an image loads
    /// from its original `sourceUrl`.
    static func make(
        kind: MediaKind,
        sourceUrl: String,
        payload: MediaDetailsPayload?,
        videoPressDetails: VideoPressMediaDetails?,
        jetpackVideoPress: JetpackVideoPress?,
        posterWidth: Int,
        requiresOriginalImageFiles: Bool,
        originalImageDecodeSize: ImageSize
    ) -> MediaImageSource {
        switch kind {
        case .image:
            if !requiresOriginalImageFiles,
                case .image(let imageDetails) = payload,
                let sizedURL = MediaThumbnailURL.pickSized(from: imageDetails)
            {
                return .image(sizedURL, credentials: .siteHost, decodeSize: nil)
            }
            guard let originalURL = URL(string: sourceUrl) else {
                return .none
            }
            return .image(originalURL, credentials: .siteHost, decodeSize: originalImageDecodeSize)
        case .video:
            if let jetpackVideoPress,
                jetpackVideoPress.needsPlaybackToken,
                let guid = jetpackVideoPress.guid
            {
                return .tokenGatedVideo(guid: guid)
            }
            if let videoPressDetails,
                let posterURL = MediaPosterURL.url(
                    from: videoPressDetails.videopress.poster,
                    width: posterWidth
                )
            {
                return .image(posterURL, credentials: .none, decodeSize: nil)
            }
            return URL(string: sourceUrl).map { .stillFrame($0, credentials: .siteHost) } ?? .none
        case .audio, .document:
            return .none
        }
    }

    /// Turns resolved VideoPress URLs into the concrete picture source for a
    /// tile or detail header. Always loads with no host because tokenized URLs
    /// carry their own playback credential.
    static func resolved(
        from urls: VideoPressMediaURLs,
        posterWidth: Int
    ) -> MediaImageSource {
        if let posterURL = urls.posterURL.flatMap(MediaPosterURL.usableURL) {
            return .image(
                MediaPosterURL.settingWidth(posterWidth, on: posterURL),
                credentials: .none,
                decodeSize: nil
            )
        }
        if let videoURL = urls.videoURL.flatMap(MediaPosterURL.usableURL) {
            return .stillFrame(videoURL, credentials: .none)
        }
        return .none
    }

    /// Synchronous cached lookup for first-frame rendering. Returns `nil` when
    /// no valid answer is cached (distinct from `.none`, which means a cached
    /// answer carried no usable URLs).
    @MainActor
    static func cachedTokenGatedSource(
        guid: String,
        posterWidth: Int,
        urlSource: any VideoPressURLSource
    ) -> MediaImageSource? {
        urlSource.cachedURLs(forGUID: guid).map { resolved(from: $0, posterWidth: posterWidth) }
    }

    /// Resolves a token-gated video's picture source from `urlSource`,
    /// returning `.none` on failure so the view shows the video placeholder
    /// without alerting.
    static func resolveTokenGatedSource(
        guid: String,
        posterWidth: Int,
        urlSource: any VideoPressURLSource
    ) async -> MediaImageSource {
        if let cached = await cachedTokenGatedSource(
            guid: guid,
            posterWidth: posterWidth,
            urlSource: urlSource
        ) {
            return cached
        }
        do {
            let urls = try await urlSource.urls(forGUID: guid)
            return resolved(from: urls, posterWidth: posterWidth)
        } catch {
            return .none
        }
    }
}
