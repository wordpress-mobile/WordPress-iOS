import Foundation
import Synchronization
import Testing
import WordPressAPI
import WordPressAPIInternal
import WordPressData
import WordPressMediaLibrary
@testable import WordPress

@MainActor
@Suite("VideoPressURLSourceAdapter")
struct VideoPressURLSourceAdapterTests {
    private struct TestError: Error, Equatable {}

    private final class MutableClock: Sendable {
        private let current: Mutex<Date>

        init(_ initial: Date) {
            self.current = Mutex(initial)
        }

        var now: Date { current.withLock { $0 } }

        func advance(by interval: TimeInterval) {
            current.withLock { $0 = $0.addingTimeInterval(interval) }
        }
    }

    private actor RequestLog {
        struct TokenCall: Equatable {
            let siteID: WpComSiteId
            let guid: String
        }

        private(set) var videoGUIDs: [String] = []
        private(set) var tokenCalls: [TokenCall] = []

        func recordVideo(guid: String) {
            videoGUIDs.append(guid)
        }

        func recordToken(siteID: WpComSiteId, guid: String) {
            tokenCalls.append(TokenCall(siteID: siteID, guid: guid))
        }
    }

    private actor CancellableGate {
        private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]
        private var entered = 0
        private var cancelled = 0
        private var enterWaiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []
        private var cancelWaiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []
        private var isOpen = false

        var cancelledCount: Int { cancelled }

        func wait() async throws {
            entered += 1
            resume(&enterWaiters, reached: entered)
            if isOpen { return }
            let id = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    if Task.isCancelled {
                        cancelled += 1
                        resume(&cancelWaiters, reached: cancelled)
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    if isOpen {
                        continuation.resume()
                        return
                    }
                    waiters[id] = continuation
                }
            } onCancel: {
                Task { await self.cancel(id: id) }
            }
        }

        func waitUntilEntered(count: Int = 1) async {
            if entered >= count { return }
            await withCheckedContinuation { continuation in
                enterWaiters.append((count, continuation))
            }
        }

        func waitUntilCancelled(count: Int = 1) async {
            if cancelled >= count { return }
            await withCheckedContinuation { continuation in
                cancelWaiters.append((count, continuation))
            }
        }

        func open() {
            isOpen = true
            let pending = waiters.values
            waiters.removeAll()
            for continuation in pending {
                continuation.resume()
            }
        }

        private func cancel(id: UUID) {
            if let continuation = waiters.removeValue(forKey: id) {
                cancelled += 1
                resume(&cancelWaiters, reached: cancelled)
                continuation.resume(throwing: CancellationError())
            }
        }

        private func resume(
            _ list: inout [(target: Int, continuation: CheckedContinuation<Void, Never>)],
            reached value: Int
        ) {
            var remaining: [(Int, CheckedContinuation<Void, Never>)] = []
            for entry in list {
                if value >= entry.target {
                    entry.continuation.resume()
                } else {
                    remaining.append(entry)
                }
            }
            list = remaining
        }
    }

    @Test func fetchSendsOnePairForSiteAndGuidAndAttachesMetadataToken() async throws {
        let log = RequestLog()
        let adapter = VideoPressURLSourceAdapter(
            siteID: 246_482_522,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                return VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: "https://videos.files.wordpress.com/abcd1234/clip.jpg"
                )
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "jwt-1")
            }
        )

        let urls = try await adapter.urls(forGUID: "abcd1234")

        #expect(
            urls
                == VideoPressMediaURLs(
                    posterURL: URL(string: "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=jwt-1"),
                    videoURL: URL(string: "https://videos.files.wordpress.com/abcd1234/clip.mp4?metadata_token=jwt-1")
                )
        )
        #expect(await log.videoGUIDs == ["abcd1234"])
        #expect(await log.tokenCalls == [.init(siteID: 246_482_522, guid: "abcd1234")])
    }

    @Test func preservesOtherQueryParametersAndReplacesExistingMetadataToken() async throws {
        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { _ in
                VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4?metadata_token=old&hd=1",
                    poster: "https://videos.files.wordpress.com/abcd1234/clip.jpg?quality=80"
                )
            },
            fetchPlaybackToken: { _, _ in
                VideoPressPlaybackToken(metadataToken: "new-token")
            }
        )

        let urls = try await adapter.urls(forGUID: "abcd1234")

        #expect(
            urls.posterURL?.absoluteString
                == "https://videos.files.wordpress.com/abcd1234/clip.jpg?quality=80&metadata_token=new-token"
        )
        #expect(
            urls.videoURL?.absoluteString
                == "https://videos.files.wordpress.com/abcd1234/clip.mp4?hd=1&metadata_token=new-token"
        )
    }

    @Test func secondFetchUsesCacheWithoutSendingRequests() async throws {
        let log = RequestLog()
        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                return VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: "https://videos.files.wordpress.com/abcd1234/clip.jpg"
                )
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "jwt-1")
            }
        )

        let first = try await adapter.urls(forGUID: "abcd1234")
        let cached = adapter.cachedURLs(forGUID: "abcd1234")
        let second = try await adapter.urls(forGUID: "abcd1234")

        #expect(cached == first)
        #expect(second == first)
        #expect(await log.videoGUIDs.count == 1)
        #expect(await log.tokenCalls.count == 1)
    }

    @Test func concurrentFetchesForSameGuidShareOneRequestPair() async throws {
        let gate = CancellableGate()
        let log = RequestLog()
        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                try await gate.wait()
                return VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: "https://videos.files.wordpress.com/abcd1234/clip.jpg"
                )
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "jwt-shared")
            }
        )

        let t1 = Task { try await adapter.urls(forGUID: "abcd1234") }
        let t2 = Task { try await adapter.urls(forGUID: "abcd1234") }
        while adapter.inFlightWaiterCount(forGUID: "abcd1234") < 2 {
            await Task.yield()
        }
        await gate.waitUntilEntered(count: 1)

        await gate.open()
        let u1 = try await t1.value
        let u2 = try await t2.value
        #expect(u1 == u2)
        #expect(await log.videoGUIDs.count == 1)
        #expect(await log.tokenCalls.count == 1)
    }

    @Test func twoGuidsEachSendOneRequestPair() async throws {
        let log = RequestLog()
        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                return VideoPressVideo(
                    original: "https://videos.files.wordpress.com/\(guid)/clip.mp4",
                    poster: "https://videos.files.wordpress.com/\(guid)/clip.jpg"
                )
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "tok-\(guid)")
            }
        )

        let first = try await adapter.urls(forGUID: "guid0001")
        let second = try await adapter.urls(forGUID: "guid0002")

        #expect(
            first.posterURL?.absoluteString
                == "https://videos.files.wordpress.com/guid0001/clip.jpg?metadata_token=tok-guid0001"
        )
        #expect(
            second.posterURL?.absoluteString
                == "https://videos.files.wordpress.com/guid0002/clip.jpg?metadata_token=tok-guid0002"
        )
        #expect(await log.videoGUIDs == ["guid0001", "guid0002"])
        #expect(await log.tokenCalls.count == 2)
    }

    @Test func recordOrTokenFailureThrowsCachesNothingAndRetriesNextFetch() async throws {
        let videoAttempts = Mutex(0)
        let recordFailsFirst = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { _ in
                let attempt = videoAttempts.withLock { n -> Int in
                    n += 1
                    return n
                }
                if attempt == 1 {
                    throw TestError()
                }
                return VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: nil
                )
            },
            fetchPlaybackToken: { _, _ in
                VideoPressPlaybackToken(metadataToken: "tok")
            }
        )

        await #expect(throws: TestError.self) {
            _ = try await recordFailsFirst.urls(forGUID: "abcd1234")
        }
        #expect(recordFailsFirst.cachedURLs(forGUID: "abcd1234") == nil)
        let recoveredFromRecord = try await recordFailsFirst.urls(forGUID: "abcd1234")
        #expect(
            recoveredFromRecord.videoURL?.absoluteString
                == "https://videos.files.wordpress.com/abcd1234/clip.mp4?metadata_token=tok"
        )
        #expect(videoAttempts.withLock { $0 } == 2)

        let tokenAttempts = Mutex(0)
        let tokenFailsFirst = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { _ in
                VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: nil
                )
            },
            fetchPlaybackToken: { _, _ in
                let attempt = tokenAttempts.withLock { n -> Int in
                    n += 1
                    return n
                }
                if attempt == 1 {
                    throw TestError()
                }
                return VideoPressPlaybackToken(metadataToken: "tok-2")
            }
        )

        await #expect(throws: TestError.self) {
            _ = try await tokenFailsFirst.urls(forGUID: "abcd1234")
        }
        #expect(tokenFailsFirst.cachedURLs(forGUID: "abcd1234") == nil)
        let recoveredFromToken = try await tokenFailsFirst.urls(forGUID: "abcd1234")
        #expect(
            recoveredFromToken.videoURL?.absoluteString
                == "https://videos.files.wordpress.com/abcd1234/clip.mp4?metadata_token=tok-2"
        )
        #expect(tokenAttempts.withLock { $0 } == 2)
    }

    @Test func recordWithNoPosterReturnsVideoURLOnlyAndCachesIt() async throws {
        let log = RequestLog()
        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                return VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: nil
                )
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "tok")
            }
        )

        let urls = try await adapter.urls(forGUID: "abcd1234")
        #expect(urls.posterURL == nil)
        #expect(
            urls.videoURL?.absoluteString == "https://videos.files.wordpress.com/abcd1234/clip.mp4?metadata_token=tok"
        )
        #expect(adapter.cachedURLs(forGUID: "abcd1234") == urls)
        _ = try await adapter.urls(forGUID: "abcd1234")
        #expect(await log.videoGUIDs.count == 1)
    }

    @Test func nonHTTPSchemeOriginalIsDroppedWhilePosterSurvives() async throws {
        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { _ in
                VideoPressVideo(
                    original: "ftp://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: "https://videos.files.wordpress.com/abcd1234/clip.jpg"
                )
            },
            fetchPlaybackToken: { _, _ in
                VideoPressPlaybackToken(metadataToken: "tok")
            }
        )

        let urls = try await adapter.urls(forGUID: "abcd1234")

        #expect(
            urls.posterURL?.absoluteString == "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=tok"
        )
        #expect(urls.videoURL == nil)
    }

    @Test func httpOriginalIsUpgradedToHTTPSWithToken() async throws {
        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { _ in
                VideoPressVideo(
                    original: "http://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: nil
                )
            },
            fetchPlaybackToken: { _, _ in
                VideoPressPlaybackToken(metadataToken: "tok")
            }
        )

        let urls = try await adapter.urls(forGUID: "abcd1234")

        #expect(
            urls.videoURL?.absoluteString == "https://videos.files.wordpress.com/abcd1234/clip.mp4?metadata_token=tok"
        )
    }

    @Test func hostlessOriginalOrEmptyRecordThrowsCachesNothingAndRetries() async throws {
        let hostlessLog = RequestLog()
        let hostlessAdapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { guid in
                await hostlessLog.recordVideo(guid: guid)
                return VideoPressVideo(original: "https://", poster: nil)
            },
            fetchPlaybackToken: { siteID, guid in
                await hostlessLog.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "tok")
            }
        )

        await #expect(throws: VideoPressURLSourceAdapter.Error.emptyVideoRecord) {
            _ = try await hostlessAdapter.urls(forGUID: "abcd1234")
        }
        #expect(hostlessAdapter.cachedURLs(forGUID: "abcd1234") == nil)
        await #expect(throws: VideoPressURLSourceAdapter.Error.emptyVideoRecord) {
            _ = try await hostlessAdapter.urls(forGUID: "abcd1234")
        }
        #expect(await hostlessLog.videoGUIDs.count == 2)
        #expect(await hostlessLog.tokenCalls.count == 2)

        let emptyLog = RequestLog()
        let emptyAdapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { guid in
                await emptyLog.recordVideo(guid: guid)
                return VideoPressVideo(original: nil, poster: nil)
            },
            fetchPlaybackToken: { siteID, guid in
                await emptyLog.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "tok")
            }
        )

        await #expect(throws: VideoPressURLSourceAdapter.Error.emptyVideoRecord) {
            _ = try await emptyAdapter.urls(forGUID: "abcd1234")
        }
        #expect(emptyAdapter.cachedURLs(forGUID: "abcd1234") == nil)
        await #expect(throws: VideoPressURLSourceAdapter.Error.emptyVideoRecord) {
            _ = try await emptyAdapter.urls(forGUID: "abcd1234")
        }
        #expect(await emptyLog.videoGUIDs.count == 2)
        #expect(await emptyLog.tokenCalls.count == 2)
    }

    @Test func cacheExpiresAtTwentyFourHoursFromFetchStart() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = MutableClock(start)
        let log = RequestLog()
        let counter = Mutex(0)
        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                return VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: "https://videos.files.wordpress.com/abcd1234/clip.jpg"
                )
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                let n = counter.withLock { c -> Int in
                    c += 1
                    return c
                }
                return VideoPressPlaybackToken(metadataToken: "tok-\(n)")
            },
            clock: { clock.now }
        )

        let first = try await adapter.urls(forGUID: "abcd1234")
        #expect(
            first.posterURL?.absoluteString
                == "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=tok-1"
        )

        clock.advance(by: 24 * 60 * 60 - 1)
        #expect(adapter.cachedURLs(forGUID: "abcd1234") == first)

        clock.advance(by: 1)
        #expect(adapter.cachedURLs(forGUID: "abcd1234") == nil)

        let refreshed = try await adapter.urls(forGUID: "abcd1234")
        #expect(
            refreshed.posterURL?.absoluteString
                == "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=tok-2"
        )
        #expect(await log.videoGUIDs.count == 2)
        #expect(await log.tokenCalls.count == 2)
    }

    @Test func cancellingOneOfTwoCallersLetsSecondFinishAndCache() async throws {
        let gate = CancellableGate()
        let log = RequestLog()
        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                try await gate.wait()
                return VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: "https://videos.files.wordpress.com/abcd1234/clip.jpg"
                )
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "tok-shared")
            }
        )

        let t1 = Task { try await adapter.urls(forGUID: "abcd1234") }
        let t2 = Task { try await adapter.urls(forGUID: "abcd1234") }
        while adapter.inFlightWaiterCount(forGUID: "abcd1234") < 2 {
            await Task.yield()
        }
        await gate.waitUntilEntered(count: 1)

        t1.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await t1.value
        }

        await gate.open()
        let result = try await t2.value
        #expect(
            result.posterURL?.absoluteString
                == "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=tok-shared"
        )

        let third = try await adapter.urls(forGUID: "abcd1234")
        #expect(third == result)
        #expect(await log.videoGUIDs.count == 1)
        #expect(await log.tokenCalls.count == 1)
    }

    @Test func cancellingWaiterBeforeRegistrationDoesNotCancelSharedFetchForOtherWaiter() async throws {
        let gate = CancellableGate()
        let log = RequestLog()
        var secondTask: Task<VideoPressMediaURLs, Error>?
        var registrationAttempts = 0

        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                try await gate.wait()
                return VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: "https://videos.files.wordpress.com/abcd1234/clip.jpg"
                )
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "tok-survived")
            },
            onBeforeRegisterWaiter: {
                registrationAttempts += 1
                if registrationAttempts == 2 {
                    secondTask?.cancel()
                }
            }
        )

        let firstTask = Task { try await adapter.urls(forGUID: "abcd1234") }
        while adapter.inFlightWaiterCount(forGUID: "abcd1234") < 1 {
            await Task.yield()
        }
        await gate.waitUntilEntered(count: 1)

        secondTask = Task { try await adapter.urls(forGUID: "abcd1234") }
        await #expect(throws: CancellationError.self) {
            _ = try await secondTask!.value
        }

        // Let the enqueued `onCancel` task run before releasing the gate to verify
        // the cancelled waiter is not counted twice.
        await Task.yield()
        await Task.yield()
        #expect(adapter.inFlightWaiterCount(forGUID: "abcd1234") == 1)
        #expect(await gate.cancelledCount == 0)

        await gate.open()
        let result = try await firstTask.value
        #expect(
            result.posterURL?.absoluteString
                == "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=tok-survived"
        )
        #expect(adapter.cachedURLs(forGUID: "abcd1234") == result)
        #expect(await log.videoGUIDs.count == 1)
        #expect(await log.tokenCalls.count == 1)
    }

    @Test func cancellingLastCallerCancelsBothRequestsCachesNothingAndNextFetchRetries() async throws {
        let videoGate = CancellableGate()
        let tokenGate = CancellableGate()
        let log = RequestLog()
        let adapter = VideoPressURLSourceAdapter(
            siteID: 100,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                try await videoGate.wait()
                return VideoPressVideo(
                    original: "https://videos.files.wordpress.com/abcd1234/clip.mp4",
                    poster: "https://videos.files.wordpress.com/abcd1234/clip.jpg"
                )
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                try await tokenGate.wait()
                return VideoPressPlaybackToken(metadataToken: "tok-after")
            }
        )

        let task = Task { try await adapter.urls(forGUID: "abcd1234") }
        await videoGate.waitUntilEntered(count: 1)
        await tokenGate.waitUntilEntered(count: 1)

        task.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
        await videoGate.waitUntilCancelled(count: 1)
        await tokenGate.waitUntilCancelled(count: 1)

        #expect(adapter.cachedURLs(forGUID: "abcd1234") == nil)

        await videoGate.open()
        await tokenGate.open()

        let result = try await adapter.urls(forGUID: "abcd1234")
        #expect(
            result.posterURL?.absoluteString
                == "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=tok-after"
        )
        #expect(await log.videoGUIDs.count == 2)
        #expect(await log.tokenCalls.count == 2)
    }

    @Test func missingWordPressComAccountOrSiteIDThrowsWithNoRequests() async {
        let log = RequestLog()
        let noAccount = VideoPressURLSourceAdapter(
            siteID: 100,
            hasWordPressComAccount: false,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                return VideoPressVideo(original: nil, poster: nil)
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "tok")
            }
        )
        let noSiteID = VideoPressURLSourceAdapter(
            siteID: nil,
            hasWordPressComAccount: true,
            fetchVideo: { guid in
                await log.recordVideo(guid: guid)
                return VideoPressVideo(original: nil, poster: nil)
            },
            fetchPlaybackToken: { siteID, guid in
                await log.recordToken(siteID: siteID, guid: guid)
                return VideoPressPlaybackToken(metadataToken: "tok")
            }
        )

        #expect(noAccount.cachedURLs(forGUID: "abcd1234") == nil)
        await #expect(throws: VideoPressURLSourceAdapter.Error.missingWordPressComSite) {
            _ = try await noAccount.urls(forGUID: "abcd1234")
        }
        #expect(noAccount.cachedURLs(forGUID: "abcd1234") == nil)

        #expect(noSiteID.cachedURLs(forGUID: "abcd1234") == nil)
        await #expect(throws: VideoPressURLSourceAdapter.Error.missingWordPressComSite) {
            _ = try await noSiteID.urls(forGUID: "abcd1234")
        }
        #expect(noSiteID.cachedURLs(forGUID: "abcd1234") == nil)

        let contextManager = ContextManager.forTesting()
        let selfHosted = BlogBuilder(contextManager.mainContext, dotComID: nil)
            .isNotHostedAtWPcom()
            .build()
        let selfHostedAdapter = VideoPressURLSourceAdapter(blog: selfHosted)
        #expect(selfHostedAdapter.cachedURLs(forGUID: "abcd1234") == nil)
        await #expect(throws: VideoPressURLSourceAdapter.Error.missingWordPressComSite) {
            _ = try await selfHostedAdapter.urls(forGUID: "abcd1234")
        }
        #expect(selfHostedAdapter.cachedURLs(forGUID: "abcd1234") == nil)

        #expect(await log.videoGUIDs.isEmpty)
        #expect(await log.tokenCalls.isEmpty)
    }
}
