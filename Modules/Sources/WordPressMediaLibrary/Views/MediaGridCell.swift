import SwiftUI
import AsyncImageKit

struct MediaGridCell: View {
    let item: MediaGridItem
    let isAspectRatioMode: Bool
    let mediaHost: any MediaHostProtocol
    let videoPressURLSource: any VideoPressURLSource

    static func accessibilityIdentifier(for id: Int64) -> String {
        "media-tile-\(id)"
    }

    var body: some View {
        // GeometryReader inside .aspectRatio(1, .fit) gives the cell a
        // square frame and a known size. Without this, `.resizable()` +
        // `.aspectRatio(.fit)` on the image renders at the image's
        // intrinsic pixel-derived size and overflows the cell horizontally
        // into adjacent grid positions.
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack(alignment: .bottomTrailing) {
                Color(uiColor: .secondarySystemBackground)
                content
                    .frame(width: side, height: side)
                    .clipped()
                durationOverlay
                stateOverlay
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: isAspectRatioMode ? 4 : 0))
        // Clipping hides overflow but does not constrain the thumbnail's hit area.
        .contentShape(Rectangle())
        .accessibilityRepresentation {
            Color.clear
                .accessibilityElement()
                .accessibilityLabel(item.accessibilityLabel)
                .accessibilityIdentifier(Self.accessibilityIdentifier(for: item.id))
        }
    }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .image:
            imageContent
        case .video:
            videoContent
        case .audio:
            kindIcon(systemImage: "waveform", title: item.displayTitle)
        case .document:
            kindIcon(systemImage: "doc", title: item.displayTitle)
        case .none:
            // Unknown kind (loading or failed-no-data): render the same grey
            // square the placeholder produced before; the state overlay draws
            // the spinner/error on top.
            Color(uiColor: .secondarySystemBackground)
        }
    }

    /// Video tile content driven by `item.imageSource`: a poster image, an
    /// extracted still frame, or the centered play-rectangle placeholder icon.
    /// The duration badge sits on top via `durationOverlay`.
    @ViewBuilder private var videoContent: some View {
        switch item.imageSource {
        case .image(let url, let credentials, let decodeSize):
            let request = credentials.imageRequest(for: url, decodeSize: decodeSize, siteHost: mediaHost)
            CachedAsyncImage(request: request) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: isAspectRatioMode ? .fit : .fill)
                } else {
                    videoPlaceholder
                }
            }
            .clipped()
        case .stillFrame(let url, let credentials):
            CachedAsyncImage(videoUrl: url, host: credentials.resolveHost(mediaHost)) { image in
                // Letterboxed in aspect-ratio mode, like images (and V1's
                // `SiteMediaCollectionCell`, which applies the ratio to videos).
                image.resizable().aspectRatio(contentMode: isAspectRatioMode ? .fit : .fill)
            } placeholder: {
                videoPlaceholder
            }
            .clipped()
        case .tokenGatedVideo(let guid):
            TokenGatedVideoImageView(
                guid: guid,
                posterWidth: MediaPosterURL.tileWidth,
                contentMode: isAspectRatioMode ? .fit : .fill,
                urlSource: videoPressURLSource
            ) {
                videoPlaceholder
            }
            .clipped()
        case .none:
            videoPlaceholder
        }
    }

    private var videoPlaceholder: some View {
        Image(systemName: "play.rectangle.fill")
            .font(.title)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    /// Aspect-ratio mode letterboxes the image inside the square cell using
    /// `.fit` on the resizable image — this keeps the rendered image
    /// constrained to cell bounds and avoids the overflow that an outer
    /// `.aspectRatio(ratio, .fit)` modifier on the CachedAsyncImage wrapper
    /// produced (image escaping its cell horizontally into adjacent
    /// positions). Default mode uses `.fill` so the image crops to cover
    /// the cell. The whole cell rounds at 4pt in aspect-ratio mode (see
    /// outer `.clipShape` in `body`); this is a small deviation from V1
    /// which rounds only the inner image container, but the alternative
    /// caused a much worse rendering bug. See `SiteMediaCollectionCell` for
    /// the V1 reference.
    @ViewBuilder private var imageContent: some View {
        if case .image(let url, let credentials, let decodeSize) = item.imageSource {
            let request = credentials.imageRequest(for: url, decodeSize: decodeSize, siteHost: mediaHost)
            if isAspectRatioMode {
                CachedAsyncImage(request: request) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Color(uiColor: .secondarySystemBackground)
                    }
                }
            } else {
                CachedAsyncImage(request: request) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Color(uiColor: .secondarySystemBackground)
                    }
                }
                .clipped()
            }
        } else {
            Color(uiColor: .secondarySystemBackground)
        }
    }

    @ViewBuilder private var durationOverlay: some View {
        if let duration = item.durationString {
            Text(duration)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                // The letterbox band in the aspect ratio grid is light grey, so
                // the badge brings its own dark background.
                .padding(.horizontal, 4)
                .background(.black.opacity(0.5), in: Capsule())
                .padding(.trailing, 4)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var stateOverlay: some View {
        switch item.state {
        case .loading, .loaded(isUpToDate: false):
            Color.black.opacity(0.05)
        case .error:
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .secondarySystemBackground))
                .accessibilityHidden(true)
        case .loaded(isUpToDate: true):
            EmptyView()
        }
    }

    private func kindIcon(systemImage: String, title: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: systemImage).font(.title2)
            Text(title)
                .font(.caption2)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
                .padding(.horizontal, 4)
        }
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}
