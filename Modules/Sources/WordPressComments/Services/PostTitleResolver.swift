import Foundation
import WordPressAPI
import WordPressCore
import WordPressShared

struct CommentPost: Hashable, Sendable {
    let id: Int64
    let route: PostEndpointType?
}

/// Resolves post titles for comment rows. Core REST comments carry only a
/// post ID; titles arrive from a separate batched request and fill in
/// asynchronously. One instance per screen, shared by every tab's view model,
/// so the same title is never fetched twice.
///
/// Resolution is best-effort by design: a failure never blocks or fails the
/// comments list, it only leaves rows in the author-only presentation.
@MainActor
final class PostTitleResolver: ObservableObject {
    /// A fetcher's outcome for one batch: the titles it resolved, and the IDs it
    /// could not resolve because a lookup errored (as opposed to authoritatively
    /// returning no match). Resolved titles are kept even when some IDs fail, so
    /// a partial-endpoint failure never discards titles that did come back; only
    /// the `retryable` IDs re-enter the resolve queue.
    struct FetchResult: Sendable {
        var titles: [Int64: String]
        var retryable: Set<Int64>

        init(titles: [Int64: String], retryable: Set<Int64> = []) {
            self.titles = titles
            self.retryable = retryable
        }
    }

    typealias Fetcher = @Sendable (_ posts: [CommentPost]) async throws -> FetchResult

    enum TitleState: Equatable {
        case resolved(String)
        case loading
        case unavailable
    }

    @Published private(set) var titles: [Int64: String] = [:]

    private let fetcher: Fetcher
    private var inFlight: Set<Int64> = []
    /// Final misses include absent posts, untitled posts and missing REST routes.
    /// Published so a row moving from `.loading` to `.unavailable` triggers a
    /// view update even though `titles` is untouched.
    @Published private var notFound: Set<Int64> = []
    /// Fetch threw. Shown as unavailable, but retried on the next resolve()
    /// that references them. Published for the same reason as `notFound`.
    @Published private var failed: Set<Int64> = []

    init(fetcher: @escaping Fetcher) {
        self.fetcher = fetcher
    }

    func titleState(for postID: Int64) -> TitleState {
        if let title = titles[postID] {
            return .resolved(title)
        }
        if notFound.contains(postID) || failed.contains(postID) {
            return .unavailable
        }
        return .loading
    }

    func resolve(_ posts: [CommentPost]) {
        Task { await resolveAndWait(posts) }
    }

    func resolveAndWait(_ posts: [CommentPost]) async {
        // Several comments may refer to one post. Prefer a row with a route.
        let unique = Dictionary(posts.map { ($0.id, $0) }, uniquingKeysWith: { $0.route == nil ? $1 : $0 })
        let pending = Set(unique.keys)
            .subtracting(titles.keys)
            .subtracting(inFlight)
            .subtracting(notFound)
        guard !pending.isEmpty else { return }
        failed.subtract(pending)
        inFlight.formUnion(pending)
        defer { inFlight.subtract(pending) }
        do {
            let result = try await fetcher(pending.compactMap { unique[$0] })
            titles.merge(result.titles) { _, new in new }
            failed.formUnion(result.retryable)
            // Neither resolved nor flagged retryable means the lookup completed
            // and authoritatively found no match; never refetched.
            notFound.formUnion(
                pending.subtracting(result.titles.keys).subtracting(result.retryable)
            )
        } catch {
            failed.formUnion(pending)
        }
    }

    /// Reads cached titles before querying the REST routes for the remaining posts.
    /// TODO: Consider making this a plain nonisolated async function
    /// (`liveFetch(posts:client:)`) wrapped in a `Fetcher` closure at the call
    /// site, instead of a factory that returns a closure. Deferred for now.
    static func liveFetcher(client: WordPressClient) -> Fetcher {
        cacheFirstFetcher(
            cache: { posts in
                let cached = try await client.service.posts().readPostsByIdsFromDb(postIds: posts.map(\.id))
                return FetchResult(titles: titles(from: cached))
            },
            network: networkFetcher(client: client)
        )
    }

    static func cacheFirstFetcher(cache: @escaping Fetcher, network: @escaping Fetcher) -> Fetcher {
        { posts in
            let cached: FetchResult
            do {
                cached = try await cache(posts)
            } catch {
                return try await network(posts)
            }

            let unresolved = posts.filter { cached.titles[$0.id] == nil }
            guard !unresolved.isEmpty else {
                return cached
            }

            do {
                let network = try await network(unresolved)
                return FetchResult(
                    titles: cached.titles.merging(network.titles) { _, network in network },
                    retryable: network.retryable
                )
            } catch {
                return FetchResult(titles: cached.titles, retryable: Set(unresolved.map(\.id)))
            }
        }
    }

    nonisolated static func normalizedTitle(_ rendered: String?) -> String? {
        guard let rendered else {
            return nil
        }
        let title = rendered.makePlainText()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    nonisolated private static func titles(from posts: [AnyPostWithEditContext]) -> [Int64: String] {
        var titles: [Int64: String] = [:]
        for post in posts {
            if let title = normalizedTitle(post.title?.rendered) {
                titles[post.id] = title
            }
        }
        return titles
    }

    private static func networkFetcher(client: WordPressClient) -> Fetcher {
        networkFetcher { endpoint, params in
            let response = try await client.api.posts.filterListWithViewContext(
                postEndpointType: endpoint,
                params: params,
                fields: [.id, .title]
            )
            var titles: [Int64: String] = [:]
            for post in response.data {
                if let id = post.id {
                    titles[id] = normalizedTitle(post.title?.rendered) ?? ""
                }
            }
            return titles
        }
    }

    typealias TitleRequest = @Sendable (PostEndpointType, PostListParams) async throws -> [Int64: String]

    static func networkFetcher(request: @escaping TitleRequest) -> Fetcher {
        let lookup = TitleLookup(request: request)
        return { posts in
            var groups = Dictionary(grouping: posts) { $0.route ?? .posts }
            var result = FetchResult(titles: [:])
            // Resolve posts first so unknown IDs that miss can share the known pages request.
            if let posts = groups.removeValue(forKey: .posts) {
                let matched = await lookup.resolve(posts, from: .posts, into: &result)
                groups[.pages, default: []] += posts.filter {
                    $0.route == nil && !matched.contains($0.id) && !result.retryable.contains($0.id)
                }
            }
            for (route, posts) in groups where !posts.isEmpty {
                await lookup.resolve(posts, from: route, into: &result)
            }
            return result
        }
    }

    private actor TitleLookup {
        private let request: TitleRequest
        // An Author can query unpublished posts even when pages reject the same filter.
        private var defaultStatusOnly: Set<PostEndpointType> = []

        init(request: @escaping TitleRequest) {
            self.request = request
        }

        @discardableResult
        func resolve(
            _ posts: [CommentPost],
            from endpoint: PostEndpointType,
            into result: inout FetchResult
        ) async -> Set<Int64> {
            let ids = posts.map(\.id)
            do {
                let matches = try await fetch(ids, from: endpoint)
                result.titles.merge(matches.filter { !$0.value.isEmpty }) { _, new in new }
                return Set(matches.keys)
            } catch WpApiError.WpError(.CustomError("rest_no_route"), _, 404, _, _, _) {
                return []
            } catch {
                result.retryable.formUnion(ids)
                return []
            }
        }

        private func fetch(_ ids: [Int64], from endpoint: PostEndpointType) async throws -> [Int64: String] {
            let perPage = UInt32(ids.count)
            if !defaultStatusOnly.contains(endpoint) {
                do {
                    return try await request(endpoint, PostListParams(perPage: perPage, include: ids, status: [.any]))
                } catch WpApiError.WpError(.InvalidParam, _, 400, _, _, _) {
                    defaultStatusOnly.insert(endpoint)
                }
            }
            return try await request(endpoint, PostListParams(perPage: perPage, include: ids))
        }
    }
}
