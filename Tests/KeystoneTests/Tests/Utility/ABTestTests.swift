import Testing

@testable import WordPress

struct ABTestTests {
    @Test func waitReturnsWhenTheTaskFinishes() async {
        let task = Task {}

        let elapsed = await ContinuousClock()
            .measure {
                await ABTest.wait(for: task, timeout: .seconds(60))
            }

        #expect(elapsed < .seconds(10))
    }

    @Test func waitReturnsAtTheTimeoutWhenTheTaskIsStillRunning() async {
        let task = Task<Void, Never> {
            try? await Task.sleep(for: .seconds(60))
        }
        defer { task.cancel() }

        let elapsed = await ContinuousClock()
            .measure {
                await ABTest.wait(for: task, timeout: .milliseconds(50))
            }

        #expect(elapsed < .seconds(10))
    }
}
