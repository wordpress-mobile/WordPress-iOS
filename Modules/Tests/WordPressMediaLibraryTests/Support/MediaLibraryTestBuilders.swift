import Foundation
import WordPressAPI
import WordPressAPIInternal

@testable import WordPressMediaLibrary

/// Builds `MediaListItem` fixtures for grid-item tests. Payload-less items
/// (`media == nil`) map to `MediaGridItem.kind == nil`, which is what
/// `MediaGridItemKindTests` asserts.
enum MediaItemBuilder {
    static func failedNoData(id: Int64) -> MediaListItem {
        MediaListItem(id: id, state: .error(message: "boom"), media: nil)
    }

    static func missing(id: Int64) -> MediaListItem {
        MediaListItem(id: id, state: .loading, media: nil)
    }
}
