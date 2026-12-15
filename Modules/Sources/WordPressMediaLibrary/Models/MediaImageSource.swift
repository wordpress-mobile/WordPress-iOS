import Foundation
import WordPressAPI
import WordPressAPIInternal

/// How a grid tile or detail header loads its preview image.
enum MediaImageSource: Equatable, Sendable {
    case image(URL)
    case stillFrame(URL)
    case none

    /// The URL of an `.image` source, or `nil` for any other case.
    var imageURL: URL? {
        if case .image(let url) = self {
            return url
        }
        return nil
    }

    /// The one rule for an item's preview image.
    static func make(
        kind: MediaKind,
        sourceUrl: String,
        payload: MediaDetailsPayload?
    ) -> MediaImageSource {
        switch kind {
        case .image:
            let url: URL?
            if case .image(let imageDetails) = payload {
                url = MediaThumbnailURL.pick(from: imageDetails, sourceUrl: sourceUrl)
            } else {
                url = URL(string: sourceUrl)
            }
            return url.map(MediaImageSource.image) ?? .none
        case .video:
            return URL(string: sourceUrl).map(MediaImageSource.stillFrame) ?? .none
        case .audio, .document:
            return .none
        }
    }
}
