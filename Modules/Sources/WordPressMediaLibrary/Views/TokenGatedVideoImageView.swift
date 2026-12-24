import AsyncImageKit
import SwiftUI

/// Renders a token-gated VideoPress video's poster or still frame.
///
/// Reads `urlSource`'s synchronous memory cache on the first frame so a tile
/// scrolled away and back shows its poster immediately without flickering a
/// placeholder. When uncached, fetches in `.task(id: guid)`; failures leave
/// the placeholder in place with no alert and retry the next time the view
/// appears.
struct TokenGatedVideoImageView<Placeholder: View>: View {
    let guid: String
    let posterWidth: Int
    let contentMode: ContentMode
    let urlSource: any VideoPressURLSource
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loaded: LoadedSource?

    private struct LoadedSource {
        let guid: String
        let source: MediaImageSource
    }

    private var effectiveSource: MediaImageSource {
        if let loaded, loaded.guid == guid {
            return loaded.source
        }
        return MediaImageSource.cachedTokenGatedSource(
            guid: guid,
            posterWidth: posterWidth,
            urlSource: urlSource
        ) ?? .none
    }

    var body: some View {
        content
            .task(id: guid) {
                if let cached = MediaImageSource.cachedTokenGatedSource(
                    guid: guid,
                    posterWidth: posterWidth,
                    urlSource: urlSource
                ) {
                    loaded = LoadedSource(guid: guid, source: cached)
                    return
                }
                let resolved = await MediaImageSource.resolveTokenGatedSource(
                    guid: guid,
                    posterWidth: posterWidth,
                    urlSource: urlSource
                )
                guard !Task.isCancelled else { return }
                loaded = LoadedSource(guid: guid, source: resolved)
            }
    }

    @ViewBuilder private var content: some View {
        switch effectiveSource {
        case .image(let url, _, let decodeSize):
            let request = ImageRequest(
                url: url,
                host: nil,
                options: ImageRequestOptions(size: decodeSize)
            )
            CachedAsyncImage(request: request) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: contentMode)
                } else {
                    placeholder()
                }
            }
        case .stillFrame(let url, _):
            CachedAsyncImage(videoUrl: url, host: nil) { image in
                image.resizable().aspectRatio(contentMode: contentMode)
            } placeholder: {
                placeholder()
            }
        case .tokenGatedVideo, .none:
            placeholder()
        }
    }
}
