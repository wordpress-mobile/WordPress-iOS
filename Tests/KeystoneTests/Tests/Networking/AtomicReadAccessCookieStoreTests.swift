import Foundation
import Synchronization
import Testing
@testable import WordPress

@Suite("AtomicReadAccessCookieStore")
struct AtomicReadAccessCookieStoreTests {
    private struct TestError: Error, Equatable {}

    private final class MutableClock: Sendable {
        private let current: Mutex<Date>

        init(_ initial: Date) {
            self.current = Mutex(initial)
        }

        var now: Date {
            current.withLock { $0 }
        }

        func advance(by interval: TimeInterval) {
            current.withLock { $0 = $0.addingTimeInterval(interval) }
        }
    }

    private actor FetchRecorder {
        struct Call: Equatable {
            let siteID: Int
            let authToken: String
        }

        private(set) var calls: [Call] = []

        func record(siteID: Int, authToken: String) {
            calls.append(Call(siteID: siteID, authToken: authToken))
        }
    }

    private actor Gate {
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private var entered = 0
        private var enterWaiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []
        private var isOpen = false

        func wait() async {
            entered += 1
            resumeEnterWaiters()
            if isOpen { return }
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }

        func waitUntilEntered(count: Int = 1) async {
            if entered >= count { return }
            await withCheckedContinuation { continuation in
                enterWaiters.append((count, continuation))
            }
        }

        func open() {
            isOpen = true
            let pending = waiters
            waiters.removeAll()
            for continuation in pending {
                continuation.resume()
            }
        }

        private func resumeEnterWaiters() {
            var remaining: [(Int, CheckedContinuation<Void, Never>)] = []
            for entry in enterWaiters {
                if entered >= entry.target {
                    entry.continuation.resume()
                } else {
                    remaining.append(entry)
                }
            }
            enterWaiters = remaining
        }
    }

    private func makeCookie(value: String = "cookie-1", expiresAt: Date) -> HTTPCookie {
        HTTPCookie(properties: [
            .name: "wordpress_logged_in_hash",
            .value: value,
            .domain: "atomicarts0.com",
            .path: "/",
            .expires: expiresAt
        ])!
    }

    @Test func sequentialAsksForSameSiteAndUserShareOneFetchWithHostToken() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let recorder = FetchRecorder()
        let expected = makeCookie(value: "v1", expiresAt: start.addingTimeInterval(3600))
        let store = AtomicReadAccessCookieStore(
            fetchCookie: { siteID, authToken in
                await recorder.record(siteID: siteID, authToken: authToken)
                return expected
            },
            clock: { start }
        )

        let first = try await store.cookie(siteID: 42, username: "alice", authToken: "token-a")
        let second = try await store.cookie(siteID: 42, username: "alice", authToken: "token-a")

        #expect(first.value == "v1")
        #expect(second.value == "v1")
        let calls = await recorder.calls
        #expect(calls == [.init(siteID: 42, authToken: "token-a")])
    }

    @Test func concurrentAsksForSameKeyShareOneFetch() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let gate = Gate()
        let recorder = FetchRecorder()
        let expected = makeCookie(value: "shared", expiresAt: start.addingTimeInterval(3600))
        let store = AtomicReadAccessCookieStore(
            fetchCookie: { siteID, authToken in
                await recorder.record(siteID: siteID, authToken: authToken)
                await gate.wait()
                return expected
            },
            clock: { start }
        )

        let t1 = Task { try await store.cookie(siteID: 42, username: "alice", authToken: "token-a") }
        let t2 = Task { try await store.cookie(siteID: 42, username: "alice", authToken: "token-a") }

        while await store.inFlightWaiterCount(siteID: 42, username: "alice", authToken: "token-a") < 2 {
            await Task.yield()
        }
        await gate.waitUntilEntered(count: 1)
        await gate.open()

        let c1 = try await t1.value
        let c2 = try await t2.value
        #expect(c1.value == "shared")
        #expect(c2.value == "shared")
        let calls = await recorder.calls
        #expect(calls.count == 1)
    }

    @Test func refreshesWhenClockReachesFiveMinutesBeforeExpiry() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = MutableClock(start)
        let counter = Mutex(0)
        let store = AtomicReadAccessCookieStore(
            fetchCookie: { _, _ in
                let n = counter.withLock { count -> Int in
                    count += 1
                    return count
                }
                return self.makeCookie(value: "v\(n)", expiresAt: clock.now.addingTimeInterval(3600))
            },
            clock: { clock.now }
        )

        let first = try await store.cookie(siteID: 42, username: "alice", authToken: "token-a")
        #expect(first.value == "v1")

        // 5 minutes + 1 second before expiry: still cached
        clock.advance(by: 3600 - 301)
        let stillCached = try await store.cookie(siteID: 42, username: "alice", authToken: "token-a")
        #expect(stillCached.value == "v1")
        #expect(counter.withLock { $0 } == 1)

        // Exactly 5 minutes before expiry: fetches again
        clock.advance(by: 1)
        let refreshed = try await store.cookie(siteID: 42, username: "alice", authToken: "token-a")
        #expect(refreshed.value == "v2")
        #expect(counter.withLock { $0 } == 2)
    }

    @Test func failedFetchReportsToAllWaitersAndNextAskRetries() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let gate = Gate()
        let attempt = Mutex(0)
        let store = AtomicReadAccessCookieStore(
            fetchCookie: { _, _ in
                let current = attempt.withLock { count -> Int in
                    count += 1
                    return count
                }
                if current == 1 {
                    await gate.wait()
                    throw TestError()
                }
                return self.makeCookie(value: "recovered", expiresAt: start.addingTimeInterval(3600))
            },
            clock: { start }
        )

        let t1 = Task { try await store.cookie(siteID: 42, username: "alice", authToken: "token-a") }
        let t2 = Task { try await store.cookie(siteID: 42, username: "alice", authToken: "token-a") }

        while await store.inFlightWaiterCount(siteID: 42, username: "alice", authToken: "token-a") < 2 {
            await Task.yield()
        }
        await gate.waitUntilEntered(count: 1)
        await gate.open()

        await #expect(throws: TestError.self) { _ = try await t1.value }
        await #expect(throws: TestError.self) { _ = try await t2.value }

        let recovered = try await store.cookie(siteID: 42, username: "alice", authToken: "token-a")
        #expect(recovered.value == "recovered")
        #expect(attempt.withLock { $0 } == 2)
    }

    @Test func sameSiteWithDifferentUsernameFetchesSeparatelyWithSecondToken() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let recorder = FetchRecorder()
        let store = AtomicReadAccessCookieStore(
            fetchCookie: { siteID, authToken in
                await recorder.record(siteID: siteID, authToken: authToken)
                return self.makeCookie(value: "cookie-\(authToken)", expiresAt: start.addingTimeInterval(3600))
            },
            clock: { start }
        )

        let alice = try await store.cookie(siteID: 42, username: "alice", authToken: "token-alice")
        let bob = try await store.cookie(siteID: 42, username: "bob", authToken: "token-bob")

        #expect(alice.value == "cookie-token-alice")
        #expect(bob.value == "cookie-token-bob")
        let calls = await recorder.calls
        #expect(
            calls == [
                .init(siteID: 42, authToken: "token-alice"),
                .init(siteID: 42, authToken: "token-bob")
            ]
        )
    }

    @Test func sameSiteAndUsernameWithNewTokenFetchesAgainWithNewToken() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let recorder = FetchRecorder()
        let store = AtomicReadAccessCookieStore(
            fetchCookie: { siteID, authToken in
                await recorder.record(siteID: siteID, authToken: authToken)
                return self.makeCookie(value: "cookie-\(authToken)", expiresAt: start.addingTimeInterval(3600))
            },
            clock: { start }
        )

        let first = try await store.cookie(siteID: 42, username: "alice", authToken: "old-token")
        let second = try await store.cookie(siteID: 42, username: "alice", authToken: "new-token")

        #expect(first.value == "cookie-old-token")
        #expect(second.value == "cookie-new-token")
        let calls = await recorder.calls
        #expect(
            calls == [
                .init(siteID: 42, authToken: "old-token"),
                .init(siteID: 42, authToken: "new-token")
            ]
        )
    }

    @Test func concurrentFetchesForDifferentUsersReturnEachUsersOwnCookie() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let aliceGate = Gate()
        let bobGate = Gate()
        let store = AtomicReadAccessCookieStore(
            fetchCookie: { _, authToken in
                if authToken == "token-alice" {
                    await aliceGate.wait()
                } else {
                    await bobGate.wait()
                }
                return self.makeCookie(value: "cookie-\(authToken)", expiresAt: start.addingTimeInterval(3600))
            },
            clock: { start }
        )

        async let aliceTask = store.cookie(siteID: 42, username: "alice", authToken: "token-alice")
        await aliceGate.waitUntilEntered(count: 1)

        async let bobTask = store.cookie(siteID: 42, username: "bob", authToken: "token-bob")
        await bobGate.waitUntilEntered(count: 1)

        await aliceGate.open()
        await bobGate.open()

        let (alice, bob) = try await (aliceTask, bobTask)
        #expect(alice.value == "cookie-token-alice")
        #expect(bob.value == "cookie-token-bob")
    }

    @Test func twoSitesGetSeparateCookies() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let recorder = FetchRecorder()
        let store = AtomicReadAccessCookieStore(
            fetchCookie: { siteID, authToken in
                await recorder.record(siteID: siteID, authToken: authToken)
                return self.makeCookie(value: "site-\(siteID)", expiresAt: start.addingTimeInterval(3600))
            },
            clock: { start }
        )

        let c1 = try await store.cookie(siteID: 100, username: "alice", authToken: "token-a")
        let c2 = try await store.cookie(siteID: 200, username: "alice", authToken: "token-a")

        #expect(c1.value == "site-100")
        #expect(c2.value == "site-200")
        let calls = await recorder.calls
        #expect(
            calls == [
                .init(siteID: 100, authToken: "token-a"),
                .init(siteID: 200, authToken: "token-a")
            ]
        )
    }

    @Test func cancelledCallerStopsWaitingImmediatelyWhileFetchContinuesAndCaches() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let gate = Gate()
        let completedGate = Gate()
        let recorder = FetchRecorder()
        let store = AtomicReadAccessCookieStore(
            fetchCookie: { siteID, authToken in
                await recorder.record(siteID: siteID, authToken: authToken)
                await gate.wait()
                let cookie = self.makeCookie(value: "kept", expiresAt: start.addingTimeInterval(3600))
                await completedGate.open()
                return cookie
            },
            clock: { start }
        )

        let cancelledTask = Task {
            try await store.cookie(siteID: 42, username: "alice", authToken: "token-a")
        }
        await gate.waitUntilEntered(count: 1)

        cancelledTask.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await cancelledTask.value
        }

        // Release the held fetch and verify the cookie is cached for subsequent asks.
        await gate.open()
        await completedGate.wait()

        let cached = try await store.cookie(siteID: 42, username: "alice", authToken: "token-a")
        #expect(cached.value == "kept")
        let calls = await recorder.calls
        #expect(calls.count == 1)
    }

    @Test func cookieNearExpiryIsReturnedOnceAndNotCached() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let counter = Mutex(0)
        let store = AtomicReadAccessCookieStore(
            fetchCookie: { _, _ in
                let n = counter.withLock { count -> Int in
                    count += 1
                    return count
                }
                return self.makeCookie(value: "short-\(n)", expiresAt: start.addingTimeInterval(120))
            },
            clock: { start }
        )

        let first = try await store.cookie(siteID: 42, username: "alice", authToken: "token-a")
        let second = try await store.cookie(siteID: 42, username: "alice", authToken: "token-a")

        #expect(first.value == "short-1")
        #expect(second.value == "short-2")
        #expect(counter.withLock { $0 } == 2)
    }
}
