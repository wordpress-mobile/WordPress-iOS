import Testing
@testable import WordPressMediaLibrary

@MainActor
struct MediaPageShiftMonitorTests {
    private let monitor = MediaPageShiftMonitor()

    @Test func deletesWithoutALoadDoNotShiftPages() {
        let batch = monitor.beginDeletes()
        monitor.endDeletes(batch, anySucceeded: true)
        #expect(monitor.generation == 0)
    }

    @Test func deletesDuringALoadShiftPages() {
        monitor.loadStarted()
        let batch = monitor.beginDeletes()
        monitor.loadEnded()
        monitor.endDeletes(batch, anySucceeded: true)
        #expect(monitor.generation == 1)
    }

    @Test func loadStartedDuringDeletesShiftsPages() {
        let batch = monitor.beginDeletes()
        monitor.loadStarted()
        monitor.loadEnded()
        monitor.endDeletes(batch, anySucceeded: true)
        #expect(monitor.generation == 1)
    }

    @Test func failedDeletesDoNotShiftPages() {
        monitor.loadStarted()
        let batch = monitor.beginDeletes()
        monitor.endDeletes(batch, anySucceeded: false)
        #expect(monitor.generation == 0)
    }

    @Test func loadStartedAfterDeletesDoesNotShiftPages() {
        let batch = monitor.beginDeletes()
        monitor.endDeletes(batch, anySucceeded: true)
        monitor.loadStarted()
        monitor.loadEnded()
        let nextBatch = monitor.beginDeletes()
        monitor.endDeletes(nextBatch, anySucceeded: true)
        #expect(monitor.generation == 0)
    }

    @Test func onPageShiftNotifiesSynchronouslyAfterGenerationIncrementsAndStopsOnCancel() {
        var observedGenerations: [Int] = []
        let subscription = monitor.onPageShift { [monitor] in
            observedGenerations.append(monitor.generation)
        }

        monitor.loadStarted()
        let firstBatch = monitor.beginDeletes()
        monitor.endDeletes(firstBatch, anySucceeded: true)
        #expect(observedGenerations == [1])

        let failedBatch = monitor.beginDeletes()
        monitor.endDeletes(failedBatch, anySucceeded: false)
        #expect(observedGenerations == [1])

        subscription.cancel()

        let afterCancelBatch = monitor.beginDeletes()
        monitor.endDeletes(afterCancelBatch, anySucceeded: true)
        #expect(monitor.generation == 2)
        #expect(observedGenerations == [1])
        monitor.loadEnded()
    }
}
