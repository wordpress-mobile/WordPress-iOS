import SwiftUI
import AsyncImageKit

struct MediaPreviewHeader: View {
    let display: MediaDetailDisplayModel
    let mediaHost: any MediaHostProtocol
    let videoPressURLSource: any VideoPressURLSource

    var body: some View {
        ZStack {
            switch display.kind {
            case .image:
                if case .image(let url, let credentials, let decodeSize) = display.headerImageSource {
                    let request = credentials.imageRequest(for: url, decodeSize: decodeSize, siteHost: mediaHost)
                    CachedAsyncImage(request: request) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFit()
                        case .empty: ProgressView()
                        case .failure: typeIcon
                        @unknown default: typeIcon
                        }
                    }
                } else {
                    typeIcon
                }
            case .video:
                // TODO: Play the video when the preview is tapped. Planned as a
                // separate feature; until then this shows only a poster or still frame.
                // V1 reference: `MediaItemViewController` presents an
                // `AVPlayerViewController`, using a tokenized VideoPress URL for
                // private sites (`Media.videoAsset`).
                switch display.headerImageSource {
                case .image(let url, let credentials, let decodeSize):
                    let request = credentials.imageRequest(for: url, decodeSize: decodeSize, siteHost: mediaHost)
                    CachedAsyncImage(request: request) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFit()
                        } else {
                            typeIcon
                        }
                    }
                case .stillFrame(let url, let credentials):
                    CachedAsyncImage(videoUrl: url, host: credentials.resolveHost(mediaHost)) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        typeIcon
                    }
                case .tokenGatedVideo(let guid):
                    TokenGatedVideoImageView(
                        guid: guid,
                        posterWidth: MediaPosterURL.headerWidth,
                        contentMode: .fit,
                        urlSource: videoPressURLSource
                    ) {
                        typeIcon
                    }
                case .none:
                    typeIcon
                }
            case .audio, .document:
                typeIcon
            }
        }
        .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 320)
        .background(Color(.secondarySystemBackground))
        .accessibilityLabel(accessibilityLabel)
    }

    private var typeIcon: some View {
        Image(systemName: display.kind.systemImageName)
            .font(.system(size: 64))
            .foregroundStyle(.secondary)
    }

    private var accessibilityLabel: String {
        switch display.kind {
        case .image: return Strings.detailPreviewImageAccessibility
        case .video: return Strings.detailPreviewVideoAccessibility
        case .audio: return Strings.detailPreviewAudioAccessibility
        case .document: return Strings.detailPreviewDocumentAccessibility
        }
    }
}
