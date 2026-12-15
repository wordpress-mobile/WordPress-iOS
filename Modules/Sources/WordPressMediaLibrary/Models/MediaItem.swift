import Foundation
import WordPressAPI
import WordPressAPIInternal

/// Module-owned snapshot of one media item. Carries only plain Swift values
/// and the parsed `MediaDetailsPayload` value enum; no Rust-backed object
/// crosses the seam.
///
/// `rawTitle`, `rawCaption`, and `rawDescription` hold raw edit-context text.
/// Keeping "raw" in their names ensures a future view-context list change
/// cannot silently populate editor inputs with rendered HTML.
struct MediaItem: Equatable, Sendable {
    let id: Int64
    let rawTitle: String?
    let slug: String
    let sourceUrl: String
    let mimeType: String
    let altText: String
    let rawCaption: String
    let rawDescription: String
    let dateGmt: Date
    let detailsPayload: MediaDetailsPayload?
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
