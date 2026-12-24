import Foundation
import WordPressKit
import WordPressShared

/// Process-wide in-memory cache of read-access cookies for private Atomic sites.
///
/// Keyed by `(siteID, username, authToken)` so a cookie fetched for one account
/// or token is never handed to another. Concurrent callers for the same key share
/// one fetch; cancelling a caller stops its wait immediately while letting the
/// fetch finish and populate the cache for other video tiles on the same site.
actor AtomicReadAccessCookieStore {
    static let shared = AtomicReadAccessCookieStore()

    /// Cookies within this lead window of their expiry are refreshed on the next ask.
    static let refreshLeadTime: TimeInterval = 5 * 60

    typealias FetchCookie = @Sendable (_ siteID: Int, _ authToken: String) async throws -> HTTPCookie
    typealias Clock = @Sendable () -> Date

    private struct Key: Hashable, Sendable {
        let siteID: Int
        let username: String
        let authToken: String
    }

    private final class InFlightFetch {
        var waiters: [UUID: CheckedContinuation<HTTPCookie, Error>] = [:]
        var cancelledBeforeRegister: Set<UUID> = []
        var result: Result<HTTPCookie, Error>?
    }

    private let fetchCookie: FetchCookie
    private let clock: Clock
    private var cachedCookies: [Key: HTTPCookie] = [:]
    private var inFlight: [Key: InFlightFetch] = [:]

    init(
        fetchCookie: @escaping FetchCookie = AtomicReadAccessCookieStore.defaultFetchCookie,
        clock: @escaping Clock = Date.init
    ) {
        self.fetchCookie = fetchCookie
        self.clock = clock
    }

    func inFlightWaiterCount(siteID: Int, username: String, authToken: String) -> Int {
        let key = Key(siteID: siteID, username: username, authToken: authToken)
        return inFlight[key]?.waiters.count ?? 0
    }

    func cookie(siteID: Int, username: String, authToken: String) async throws -> HTTPCookie {
        try Task.checkCancellation()

        let now = clock()
        pruneExpiredEntries(at: now)

        let key = Key(siteID: siteID, username: username, authToken: authToken)
        if let cached = cachedCookies[key] {
            return cached
        }

        let fetch: InFlightFetch
        if let existing = inFlight[key] {
            fetch = existing
        } else {
            let created = InFlightFetch()
            inFlight[key] = created
            fetch = created
            Task {
                await self.runFetch(for: key, fetch: created)
            }
        }

        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if fetch.cancelledBeforeRegister.remove(waiterID) != nil || Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if let result = fetch.result {
                    continuation.resume(with: result)
                    return
                }
                fetch.waiters[waiterID] = continuation
            }
        } onCancel: {
            Task {
                await self.cancelWaiter(id: waiterID, on: fetch)
            }
        }
    }

    private func runFetch(for key: Key, fetch: InFlightFetch) async {
        let result: Result<HTTPCookie, Error>
        do {
            let cookie = try await fetchCookie(key.siteID, key.authToken)
            result = .success(cookie)
        } catch {
            result = .failure(error)
        }
        completeFetch(for: key, fetch: fetch, result: result)
    }

    private func completeFetch(
        for key: Key,
        fetch: InFlightFetch,
        result: Result<HTTPCookie, Error>
    ) {
        fetch.result = result
        fetch.cancelledBeforeRegister.removeAll()
        if inFlight[key] === fetch {
            inFlight[key] = nil
        }

        if case .success(let cookie) = result {
            let now = clock()
            if isUsable(cookie, at: now) {
                cachedCookies[key] = cookie
            }
            let expiryDescription = cookie.expiresDate?.ISO8601Format() ?? "none"
            Loggers.networking.debug(
                "Fetched read-access cookie for site \(key.siteID), expires \(expiryDescription)"
            )
        }

        let waiters = fetch.waiters.values
        fetch.waiters.removeAll()
        for continuation in waiters {
            continuation.resume(with: result)
        }
    }

    private func cancelWaiter(id: UUID, on fetch: InFlightFetch) {
        if let continuation = fetch.waiters.removeValue(forKey: id) {
            continuation.resume(throwing: CancellationError())
        } else if fetch.result == nil {
            fetch.cancelledBeforeRegister.insert(id)
        }
    }

    private func pruneExpiredEntries(at now: Date) {
        cachedCookies = cachedCookies.filter { isUsable($0.value, at: now) }
    }

    private func isUsable(_ cookie: HTTPCookie, at now: Date) -> Bool {
        guard let expiresDate = cookie.expiresDate else {
            return false
        }
        return expiresDate.timeIntervalSince(now) > Self.refreshLeadTime
    }

    private static func defaultFetchCookie(siteID: Int, authToken: String) async throws -> HTTPCookie {
        let api = WordPressComRestApi.defaultApi(
            oAuthToken: authToken,
            userAgent: WPUserAgent.wordPress(),
            localeKey: WordPressComRestApi.LocaleKeyV2
        )
        let remote = AtomicAuthenticationServiceRemote(wordPressComRestApi: api)
        return try await withCheckedThrowingContinuation { continuation in
            remote.getAuthCookie(
                siteID: siteID,
                success: { cookie in
                    continuation.resume(returning: cookie)
                },
                failure: { error in
                    continuation.resume(throwing: error)
                }
            )
        }
    }
}
