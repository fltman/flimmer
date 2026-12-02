import Foundation
import Testing

/// A server that answers when the test says so: the order and the overlap of calls can be seen.
@MainActor final class SlowServer<Value: Sendable> {
    private(set) var received: [Value] = []
    var fails = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func receive(_ value: Value) async throws {
        received.append(value)
        await withCheckedContinuation { waiting.append($0) }
        if fails { throw URLError(.badServerResponse) }
    }
    /// Waits until `count` calls have come and one waits for its answer, at most 10 s, and FAILS
    /// the test at the caller's line when they have not by then. It used to spin on Task.yield
    /// with no end: a call that never came hung the test, and the spin kept the main actor busy.
    func waitFor(_ count: Int, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while received.count < count || waiting.isEmpty {
            guard ContinuousClock.now < deadline else {
                Issue.record("waitFor: \(received.count) of \(count) calls within 10 s", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }
    func answer() { if !waiting.isEmpty { waiting.removeFirst().resume() } }
}
