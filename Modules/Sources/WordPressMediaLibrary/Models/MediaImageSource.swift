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
}
