import Foundation

/// Per-site backend seam for the Media Library view models.
/// Owns creating paged media lists and executing site-level mutations so
/// view models never touch `WordPressClient`, `WpService`, or collections.
protocol MediaSiteBackend: Sendable {
    @MainActor func makeList(search: String?) -> any MediaList
    func fetchRawText(id: Int64) async throws -> MediaRawText
    func deleteMedia(id: Int64) async throws
    func updateMedia(id: Int64, field: MediaEditableField, value: String) async throws -> MediaRawText
}

/// Per-grid media list seam (one for the library grid, one per committed
/// search query). Each call to `changes()` starts an independent stream whose
/// underlying subscription ends when the consumer stops iterating.
protocol MediaList: AnyObject, Sendable {
    func refresh() async throws -> MediaPageResult
    func loadNextPage() async throws -> MediaPageResult
    @MainActor func hasMorePages() -> MediaMorePages
    func loadItems() async throws -> [MediaListItem]
    @MainActor func changes() -> AsyncStream<Void>
}
