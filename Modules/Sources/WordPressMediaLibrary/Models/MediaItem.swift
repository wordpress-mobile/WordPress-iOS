import Foundation
import WordPressAPI
import WordPressAPIInternal

/// Module-owned snapshot of one media item from a view-context list. Carries
/// only plain Swift values and parsed details records (`MediaDetailsPayload`
/// and `VideoPressMediaDetails`); no Rust-backed object crosses the seam.
///
/// `renderedTitle`, `renderedCaption`, and `renderedDescription` hold rendered
/// HTML from the server, which can include invented markup or fallback text.
/// Keeping "rendered" in their names prevents callers from passing them to an
/// editor or showing them unprocessed by mistake.
struct MediaItem: Equatable, Sendable {
    let id: Int64
    let renderedTitle: String
    let slug: String
    let sourceUrl: String
    let mimeType: String
    let altText: String
    let renderedCaption: String
    let renderedDescription: String
    let dateGmt: Date
    let detailsPayload: MediaDetailsPayload?
    let videoPressDetails: VideoPressMediaDetails?
    let jetpackVideoPress: JetpackVideoPress?

    init(
        id: Int64,
        renderedTitle: String,
        slug: String,
        sourceUrl: String,
        mimeType: String,
        altText: String,
        renderedCaption: String,
        renderedDescription: String,
        dateGmt: Date,
        detailsPayload: MediaDetailsPayload?,
        videoPressDetails: VideoPressMediaDetails? = nil,
        jetpackVideoPress: JetpackVideoPress? = nil
    ) {
        self.id = id
        self.renderedTitle = renderedTitle
        self.slug = slug
        self.sourceUrl = sourceUrl
        self.mimeType = mimeType
        self.altText = altText
        self.renderedCaption = renderedCaption
        self.renderedDescription = renderedDescription
        self.dateGmt = dateGmt
        self.detailsPayload = detailsPayload
        self.videoPressDetails = videoPressDetails
        self.jetpackVideoPress = jetpackVideoPress
    }
}

/// Editable text fields of one media item, fetched in edit context or returned
/// by a metadata save. Never constructed from a `MediaItem`'s rendered text.
struct MediaRawText: Equatable, Sendable {
    var rawTitle: String?
    var rawCaption: String
    var rawDescription: String
    var altText: String

    func value(for field: MediaEditableField) -> String {
        switch field {
        case .title: return rawTitle ?? ""
        case .caption: return rawCaption
        case .description: return rawDescription
        case .altText: return altText
        }
    }
}

/// One entry in a media list: its identity, sync state, and resolved media
/// value when data is available. `media` is nil for placeholder and
/// failed-without-data states.
struct MediaListItem: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case loaded(isUpToDate: Bool)
        case loading
        case error(message: String)
    }

    let id: Int64
    let state: State
    let media: MediaItem?
}

/// Three-valued pagination indicator. `unknown` is distinct from `no` so the
/// paging loop keeps fetching when a server omits page counts until a page
/// stops adding items.
enum MediaMorePages: Equatable, Sendable {
    case yes
    case no
    case unknown
}

/// Result of fetching a page from a `MediaList`.
struct MediaPageResult: Equatable, Sendable {
    /// Number of items in the list's stored snapshot after the page call.
    let totalItems: Int
    let hasMorePages: MediaMorePages
}
