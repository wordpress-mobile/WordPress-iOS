import Foundation
import WordPressAPI
import WordPressAPIInternal

/// Snapshot model the V2 detail screen reads and binds to. Built once from
/// a `MediaItem` at detail-VM init, then mutated in place when a per-field
/// save returns its server response.
struct MediaDetailDisplayModel: Equatable, Sendable {
    let id: Int64
    var title: String?
    var caption: String
    var description: String
    var altText: String
    let mimeType: String
    let sourceUrl: String
    let detailsPayload: MediaDetailsPayload?
    let dateGmt: Date
    let slug: String
    let kind: MediaKind

    init(media: MediaItem) {
        self.id = media.id
        self.title = media.rawTitle
        self.caption = media.rawCaption
        self.description = media.rawDescription
        self.altText = media.altText
        self.mimeType = media.mimeType
        self.sourceUrl = media.sourceUrl
        self.detailsPayload = media.detailsPayload
        self.dateGmt = media.dateGmt
        self.slug = media.slug
        self.kind = .from(mimeType: media.mimeType)
    }

    /// Adopts the server's value for one field after a successful save. The
    /// other fields stay at their local values so a concurrent different-
    /// field save can't clobber siblings by returning a stale snapshot.
    mutating func apply(_ field: MediaEditableField, fromServer server: MediaItem) {
        switch field {
        case .title: self.title = server.rawTitle
        case .caption: self.caption = server.rawCaption
        case .description: self.description = server.rawDescription
        case .altText: self.altText = server.altText
        }
    }
}
