import AutomatticTracks

// Experiments run only in Jetpack; `start()` is a no-op in the WordPress app.
enum ABTest: String, CaseIterable {
    case unknown = "unknown"
    case siteCreationShortFlow = "jpios_site_creation_short_flow_v1"

    /// Returns a variation for the given experiment
    var variation: Variation {
        variation(in: ExPlat.shared)
    }

    /// Flag indicating whether the experiment's variation is treament or not.
    var isTreatmentVariation: Bool {
        isTreatmentVariation(in: ExPlat.shared)
    }

    /// A person whose assignment has not arrived yet counts as control, so callers never wait on ExPlat.
    func variation(in abTesting: ABTesting?) -> Variation {
        abTesting?.experiment(rawValue) ?? .control
    }

    func isTreatmentVariation(in abTesting: ABTesting?) -> Bool {
        switch variation(in: abTesting) {
        case .treatment, .customTreatment: return true
        case .control: return false
        }
    }
}

extension ABTest {
    /// The latest assignment fetch. Read and written on the main thread only.
    private static var pendingRefresh: Task<Void, Never>?

    /// Start the AB Testing platform if any experiment exists
    ///
    static func start() {
        guard ABTest.allCases.count > 1,
            AccountHelper.isLoggedIn,
            AppConfiguration.isJetpack,
            let exPlat = ExPlat.shared
        else {
            return
        }
        let experimentNames = ABTest.allCases.filter { $0 != .unknown }.map { $0.rawValue }
        exPlat.register(experiments: experimentNames)
        pendingRefresh = Task {
            await withCheckedContinuation { continuation in
                exPlat.refresh { continuation.resume() }
            }
        }
    }

    /// Waits for the assignment fetch that `start()` began, if it is still running.
    ///
    /// A person who acts right after launch or sign-in would otherwise be read as control
    /// while ExPlat has them in treatment. The timeout keeps a slow network from blocking them.
    @MainActor
    static func waitForPendingRefresh(timeout: Duration = .seconds(2)) async {
        guard let pendingRefresh else {
            return
        }
        await wait(for: pendingRefresh, timeout: timeout)
    }

    /// Returns when `task` finishes or `timeout` passes, whichever comes first.
    ///
    /// A task group cannot do this: it waits for every child before returning, and awaiting
    /// `task.value` does not end early on cancellation.
    static func wait(for task: Task<Void, Never>, timeout: Duration) async {
        let (signals, continuation) = AsyncStream.makeStream(of: Void.self)
        let waiter = Task {
            await task.value
            continuation.yield()
        }
        let timer = Task {
            try? await Task.sleep(for: timeout)
            continuation.yield()
        }
        defer {
            waiter.cancel()
            timer.cancel()
        }
        var iterator = signals.makeAsyncIterator()
        _ = await iterator.next()
    }
}
