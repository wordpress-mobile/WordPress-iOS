import Foundation
import WordPressAPI
import WordPressAPIInternal
import WordPressData
import WordPressMediaLibrary

/// App-side `VideoPressURLSource` backed by `WordPressDotComClient`.
///
/// Fetches the VideoPress video record and playback JWT for a GUID, appends
/// `metadata_token` to `https` URLs with a non-empty host, caches successful
/// results in memory for 24 hours from fetch start (for the lifetime of one
/// Media opening), deduplicates concurrent callers per GUID, and cancels both
/// in-flight requests when the last caller for a GUID stops waiting.
@MainActor
final class VideoPressURLSourceAdapter: VideoPressURLSource {
    /// Cached answers expire 24 hours after their fetch started, leaving at
    /// least 24 hours of the 48-hour playback JWT's lifetime remaining.
    static let cacheLifetime: TimeInterval = 24 * 60 * 60

    enum Error: Swift.Error, Equatable {
        case missingWordPressComSite
        case emptyVideoRecord
    }

    typealias FetchVideo = @Sendable (_ guid: String) async throws -> VideoPressVideo
    typealias FetchPlaybackToken =
        @Sendable (_ siteID: WpComSiteId, _ guid: String) async throws -> VideoPressPlaybackToken
    typealias Clock = @Sendable () -> Date

    private struct CacheEntry {
        let urls: VideoPressMediaURLs
        let expiresAt: Date
    }

    private enum Waiter {
        case pending
        case waiting(CheckedContinuation<VideoPressMediaURLs, Swift.Error>)
    }

    private final class InFlightFetch {
        let startedAt: Date
        var task: Task<Void, Never>?
        var waiters: [UUID: Waiter] = [:]
        var result: Result<VideoPressMediaURLs, Swift.Error>?
        var isCancelled = false

        init(startedAt: Date) {
            self.startedAt = startedAt
        }
    }

    private let siteID: WpComSiteId?
    private let hasWordPressComAccount: Bool
    private let fetchVideo: FetchVideo
    private let fetchPlaybackToken: FetchPlaybackToken
    private let clock: Clock
    private let onBeforeRegisterWaiter: (@MainActor () -> Void)?

    private var cache: [String: CacheEntry] = [:]
    private var inFlight: [String: InFlightFetch] = [:]

    convenience init(blog: Blog, client: WordPressDotComClient = WordPressDotComClient()) {
        let hasAccount = blog.account != nil
        let siteID = blog.dotComID.flatMap { $0.int64Value > 0 ? WpComSiteId($0.int64Value) : nil }
        self.init(
            siteID: siteID,
            hasWordPressComAccount: hasAccount,
            fetchVideo: { guid in
                try await client.api.videoPress.video(guid: guid).data
            },
            fetchPlaybackToken: { siteID, guid in
                try await client.api.videoPress.playbackToken(wpComSiteId: siteID, guid: guid).data
            }
        )
    }

    init(
        siteID: WpComSiteId?,
        hasWordPressComAccount: Bool = true,
        fetchVideo: @escaping FetchVideo,
        fetchPlaybackToken: @escaping FetchPlaybackToken,
        clock: @escaping Clock = Date.init,
        onBeforeRegisterWaiter: (@MainActor () -> Void)? = nil
    ) {
        self.siteID = siteID
        self.hasWordPressComAccount = hasWordPressComAccount
        self.fetchVideo = fetchVideo
        self.fetchPlaybackToken = fetchPlaybackToken
        self.clock = clock
        self.onBeforeRegisterWaiter = onBeforeRegisterWaiter
    }

    func cachedURLs(forGUID guid: String) -> VideoPressMediaURLs? {
        guard let entry = cache[guid] else {
            return nil
        }
        if clock() < entry.expiresAt {
            return entry.urls
        }
        cache[guid] = nil
        return nil
    }

    func inFlightWaiterCount(forGUID guid: String) -> Int {
        guard let fetch = inFlight[guid] else {
            return 0
        }
        return fetch.waiters.values.reduce(0) { count, waiter in
            if case .waiting = waiter {
                return count + 1
            }
            return count
        }
    }

    func urls(forGUID guid: String) async throws -> VideoPressMediaURLs {
        try Task.checkCancellation()

        guard hasWordPressComAccount, let siteID else {
            throw Error.missingWordPressComSite
        }

        if let cached = cachedURLs(forGUID: guid) {
            return cached
        }

        let fetch: InFlightFetch
        if let existing = inFlight[guid] {
            fetch = existing
        } else {
            let startedAt = clock()
            let created = InFlightFetch(startedAt: startedAt)
            inFlight[guid] = created
            fetch = created
            Loggers.networking.debug("Fetching VideoPress URLs for site \(siteID) guid \(guid)")
            let fetchVideo = self.fetchVideo
            let fetchPlaybackToken = self.fetchPlaybackToken
            created.task = Task { [weak self] in
                let outcome: Result<VideoPressMediaURLs, Swift.Error>
                do {
                    async let video = fetchVideo(guid)
                    async let token = fetchPlaybackToken(siteID, guid)
                    let (videoRecord, playbackToken) = try await (video, token)
                    let posterURL = Self.tokenizedURL(
                        from: videoRecord.poster,
                        token: playbackToken.metadataToken
                    )
                    let videoURL = Self.tokenizedURL(
                        from: videoRecord.original,
                        token: playbackToken.metadataToken
                    )
                    guard posterURL != nil || videoURL != nil else {
                        throw Error.emptyVideoRecord
                    }
                    outcome = .success(VideoPressMediaURLs(posterURL: posterURL, videoURL: videoURL))
                } catch {
                    outcome = .failure(error)
                }
                self?.completeFetch(for: guid, siteID: siteID, fetch: created, result: outcome)
            }
        }

        let waiterID = UUID()
        fetch.waiters[waiterID] = .pending

        return try await withTaskCancellationHandler {
            onBeforeRegisterWaiter?()
            return try await withCheckedThrowingContinuation { continuation in
                guard fetch.waiters[waiterID] != nil else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if Task.isCancelled {
                    cancelWaiter(id: waiterID, for: guid, on: fetch)
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if let result = fetch.result {
                    fetch.waiters.removeValue(forKey: waiterID)
                    continuation.resume(with: result)
                    return
                }
                fetch.waiters[waiterID] = .waiting(continuation)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelWaiter(id: waiterID, for: guid, on: fetch)
            }
        }
    }

    private func completeFetch(
        for guid: String,
        siteID: WpComSiteId,
        fetch: InFlightFetch,
        result: Result<VideoPressMediaURLs, Swift.Error>
    ) {
        guard !fetch.isCancelled else {
            return
        }

        fetch.result = result
        if inFlight[guid] === fetch {
            inFlight[guid] = nil
        }

        switch result {
        case .success(let urls):
            let expiresAt = fetch.startedAt.addingTimeInterval(Self.cacheLifetime)
            if clock() < expiresAt {
                cache[guid] = CacheEntry(urls: urls, expiresAt: expiresAt)
            }
            Loggers.networking.debug("Fetched VideoPress URLs for site \(siteID) guid \(guid)")
        case .failure(let error):
            Loggers.networking.info(
                "Failed to fetch VideoPress URLs for site \(siteID) guid \(guid): \(MediaErrorLogging.sanitizedSummary(error))"
            )
        }

        var continuations: [CheckedContinuation<VideoPressMediaURLs, Swift.Error>] = []
        for (id, waiter) in fetch.waiters {
            if case .waiting(let continuation) = waiter {
                fetch.waiters.removeValue(forKey: id)
                continuations.append(continuation)
            }
        }
        for continuation in continuations {
            continuation.resume(with: result)
        }
    }

    private func cancelWaiter(id: UUID, for guid: String, on fetch: InFlightFetch) {
        guard fetch.result == nil, !fetch.isCancelled else {
            return
        }
        guard let removed = fetch.waiters.removeValue(forKey: id) else {
            return
        }
        if case .waiting(let continuation) = removed {
            continuation.resume(throwing: CancellationError())
        }
        if fetch.waiters.isEmpty {
            cancelFetch(fetch, for: guid)
        }
    }

    private func cancelFetch(_ fetch: InFlightFetch, for guid: String) {
        fetch.isCancelled = true
        if inFlight[guid] === fetch {
            inFlight[guid] = nil
        }
        fetch.task?.cancel()
    }

    // MARK: - URL Tokenization

    /// Attaches `metadata_token` to an `http` or `https` URL with a non-empty
    /// host, upgrading `http` to `https` first so the token is never sent over
    /// plaintext HTTP. Keeps all other query parameters verbatim and replaces
    /// any existing `metadata_token`.
    nonisolated static func tokenizedURL(from rawURL: String?, token: String) -> URL? {
        guard
            let rawURL,
            var components = URLComponents(string: rawURL),
            let scheme = components.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = components.host,
            !host.isEmpty
        else {
            return nil
        }

        components.scheme = "https"
        var items = (components.percentEncodedQueryItems ?? []).filter { $0.name != "metadata_token" }
        let encodedToken = token.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowedCharacters) ?? token
        items.append(URLQueryItem(name: "metadata_token", value: encodedToken))
        components.percentEncodedQueryItems = items

        guard
            let url = components.url,
            url.scheme?.lowercased() == "https",
            url.host?.isEmpty == false
        else {
            return nil
        }
        return url
    }

    private nonisolated static let queryValueAllowedCharacters: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+#")
        return set
    }()
}
