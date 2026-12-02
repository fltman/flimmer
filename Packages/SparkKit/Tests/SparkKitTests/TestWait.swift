import Foundation
import Testing

/// Waiting for an event in a test (flake2, 2026-11-26): `until` polls the condition every 5 ms,
/// at most `seconds`, and records an issue at the caller's line when it does not hold by then. It
/// never returns quietly, and it returns as soon as the condition holds.
///
/// It replaces two ways of waiting that raced on a loaded Mac:
/// - a bare `await Task.yield()`, after which the test assumed that another task had started
///   (LibraryEditorTests: the first press's request had not begun, 1 of 50 under load);
/// - a loop of N yields (`for _ in 0..<50 where !done { await Task.yield() }`): N yields can
///   pass in microseconds while the work they wait for is on another thread or actor.
///
/// It runs on the caller's actor (`#isolation`), so a condition can read main-actor state.
enum TestWait {
    @discardableResult
    static func until(_ seconds: Double = 10, isolation: isolated (any Actor)? = #isolation,
                      sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        while true {
            if await condition() { return true }
            guard ContinuousClock.now < deadline else {
                Issue.record("TestWait.until: the condition did not hold within \(seconds) s", sourceLocation: sourceLocation)
                return false
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}
