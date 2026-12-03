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
}
