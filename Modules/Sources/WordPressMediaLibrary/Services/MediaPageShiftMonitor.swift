import Combine
import Foundation

/// Detects deletes that overlap a media grid's paged load.
///
/// Grids load every page by offset. Deleting items while a load requests
/// later pages shifts the server's list, so the load skips the items that
/// moved into earlier pages. The library grid and a search grid page through
/// the same server list from separate view models, so the tracking is shared.
/// It is process-wide: a delete on one site can also reload another site's
/// grid, which costs only an extra load.
@MainActor
final class MediaPageShiftMonitor {
    static let shared = MediaPageShiftMonitor()

    /// Identifies one batch of deletes from `beginDeletes()`.
    struct DeleteBatch {
        fileprivate let overlapsLoad: Bool
        fileprivate let loadStartCount: Int
    }

    /// Incremented when a delete batch that overlapped a load ends. A grid
    /// whose load started before the change must load again from page 1.
    @Published private(set) var generation = 0

    /// Emits synchronously on `@MainActor` right after `generation` increments
    /// so an observing view model stops a running load before its in-flight
    /// page call can resume on the next turn.
    private let pageShiftSubject = PassthroughSubject<Void, Never>()

    private var activeLoadCount = 0
    private var loadStartCount = 0

    func loadStarted() {
        activeLoadCount += 1
        loadStartCount += 1
    }

    func loadEnded() {
        activeLoadCount -= 1
    }

    func beginDeletes() -> DeleteBatch {
        DeleteBatch(overlapsLoad: activeLoadCount > 0, loadStartCount: loadStartCount)
    }

    func endDeletes(_ batch: DeleteBatch, anySucceeded: Bool) {
        guard anySucceeded else { return }
        if batch.overlapsLoad || loadStartCount != batch.loadStartCount {
            generation += 1
            pageShiftSubject.send()
        }
    }

    /// Runs `handler` synchronously on `@MainActor` each time `generation`
    /// increments. Cancel the returned token to stop observing.
    func onPageShift(_ handler: @escaping @MainActor () -> Void) -> AnyCancellable {
        pageShiftSubject.sink {
            MainActor.assumeIsolated {
                handler()
            }
        }
    }
}
