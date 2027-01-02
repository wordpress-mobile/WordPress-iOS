import Foundation
import WordPressAPI
import WordPressAPIInternal

/// Pure conversions between wordpress-rs media types and module-owned values.
/// Kept outside `WordPressMediaSiteBackend` so every mapping case can be
/// unit-tested directly without constructing a `WordPressClient` or `WpService`.
enum WordPressMediaMapping {
    static func mapItem(_ item: MediaMetadataCollectionItem) -> MediaListItem {
        switch item.state {
        case .fresh(let entity):
            return MediaListItem(
                id: item.id,
                state: .loaded(isUpToDate: true),
                media: mapMedia(entity.data)
            )
        case .stale(let entity):
            return MediaListItem(
                id: item.id,
                state: .loaded(isUpToDate: false),
                media: mapMedia(entity.data)
            )
        case .fetchingWithData(let entity):
            return MediaListItem(
                id: item.id,
                state: .loading,
                media: mapMedia(entity.data)
            )
        case .failedWithData(let message, let entity):
            return MediaListItem(
                id: item.id,
                state: .error(message: message),
                media: mapMedia(entity.data)
            )
        case .fetching, .missing:
            return MediaListItem(
                id: item.id,
                state: .loading,
                media: nil
            )
        case .failed(let message):
            return MediaListItem(
                id: item.id,
                state: .error(message: message),
                media: nil
            )
        }
    }

    static func mapMedia(_ media: MediaWithViewContext) -> MediaItem {
        let videoPressDetails =
            media.mimeType == "video/videopress"
            ? media.mediaDetails.parseVideopress(mimeType: media.mimeType)
            : nil
        let jetpackVideoPress =
            media.mimeType.hasPrefix("video/")
            ? media.additionalFields?.parseJetpackVideopress()
            : nil
        return MediaItem(
            id: media.id,
            renderedTitle: media.title.rendered,
            slug: media.slug,
            sourceUrl: media.sourceUrl,
            mimeType: media.mimeType,
            altText: media.altText,
            renderedCaption: media.caption.rendered,
            renderedDescription: media.description.rendered,
            dateGmt: media.dateGmt,
            detailsPayload: media.mediaDetails.parseAsMimeType(mimeType: media.mimeType),
            videoPressDetails: videoPressDetails,
            jetpackVideoPress: jetpackVideoPress
        )
    }

    static func mapRawText(_ media: MediaWithEditContext) -> MediaRawText {
        MediaRawText(
            rawTitle: media.title.raw,
            rawCaption: media.caption.raw,
            rawDescription: media.description.raw,
            altText: media.altText
        )
    }

    static func mapMorePages(_ hasMorePages: Bool?) -> MediaMorePages {
        switch hasMorePages {
        case .some(true): return .yes
        case .some(false): return .no
        case .none: return .unknown
        }
    }

    static func mapPageResult(_ result: SyncResult) -> MediaPageResult {
        MediaPageResult(
            totalItems: Int(clamping: result.totalItems),
            hasMorePages: mapMorePages(result.hasMorePages)
        )
    }

    static func makeUpdateParams(field: MediaEditableField, value: String) -> MediaUpdateParams {
        switch field {
        case .title: return MediaUpdateParams(title: value)
        case .caption: return MediaUpdateParams(caption: value)
        case .description: return MediaUpdateParams(description: value)
        case .altText: return MediaUpdateParams(altText: value)
        }
    }
}
