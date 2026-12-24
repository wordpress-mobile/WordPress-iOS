import Combine
import Foundation
import WordPressAPI
import WordPressAPIInternal
import WordPressCore

/// Production `MediaSiteBackend` backed by wordpress-rs. This is the only code
/// outside the upload path that names a wordpress-rs media item, collection, or
/// service; `MediaLibraryScreen` resolves the service from `WordPressClient`
/// and builds this type.
final class WordPressMediaSiteBackend: MediaSiteBackend {
    private let service: WpService
    private let client: WordPressClient

    init(service: WpService, client: WordPressClient) {
        self.service = service
        self.client = client
    }

    @MainActor
    func makeList(search: String?) -> any MediaList {
        // Explicit `inherit` and `private` statuses match wp-admin's media
        // library and require `edit_posts`, so a Subscriber receives a server
        // error instead of a 200 list whose item fetches all fail.
        let collection = service.media()
            .createMediaMetadataCollectionWithViewContext(
                filter: MediaListFilter(
                    search: search,
                    status: [.inherit, .private],
                    mediaType: nil
                ),
                perPage: 100
            )
        return WordPressMediaList(collection: collection, client: client)
    }

    func fetchRawText(id: Int64) async throws -> MediaRawText {
        let media = try await client.api.media.retrieveWithEditContext(mediaId: MediaId(id)).data
        return WordPressMediaMapping.mapRawText(media)
    }

    func deleteMedia(id: Int64) async throws {
        let service = try await client.service
        _ = try await service.media().deleteMediaPermanently(mediaId: MediaId(id))
    }

    func updateMedia(id: Int64, field: MediaEditableField, value: String) async throws -> MediaRawText {
        let service = try await client.service
        let params = WordPressMediaMapping.makeUpdateParams(field: field, value: value)
        let server = try await service.media().updateMedia(mediaId: MediaId(id), params: params)
        return WordPressMediaMapping.mapRawText(server)
    }
}

private final class WordPressMediaList: MediaList {
    private let collection: any MediaMetadataCollectionWithViewContextProtocol
    private let client: WordPressClient

    init(collection: any MediaMetadataCollectionWithViewContextProtocol, client: WordPressClient) {
        self.collection = collection
        self.client = client
    }

    func refresh() async throws -> MediaPageResult {
        let result = try await collection.refresh()
        return WordPressMediaMapping.mapPageResult(result)
    }

    func loadNextPage() async throws -> MediaPageResult {
        let result = try await collection.loadNextPage()
        return WordPressMediaMapping.mapPageResult(result)
    }

    @MainActor
    func hasMorePages() -> MediaMorePages {
        WordPressMediaMapping.mapMorePages(collection.hasMorePages())
    }

    func loadItems() async throws -> [MediaListItem] {
        let items = try await collection.loadItems()
        return items.map(WordPressMediaMapping.mapItem)
    }

    @MainActor
    func changes() -> AsyncStream<Void> {
        let client = self.client
        let collection = self.collection
        // Captures `collection` weakly (and never `self`) so the process-wide
        // cache publisher cannot keep discarded library or search lists alive.
        // Each call creates a fresh stream so re-observing after a detail push
        // or tab switch receives subsequent cache updates.
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task { [weak collection] in
                guard !Task.isCancelled else {
                    continuation.finish()
                    return
                }
                let batches = await client.cache.databaseUpdatesPublisher()
                    .filter { @Sendable [weak collection] in
                        collection?.isRelevantUpdate(hook: $0) == true
                    }
                    .collect(.byTime(DispatchQueue.main, .milliseconds(50)))
                    .values
                for await _ in batches {
                    continuation.yield()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
