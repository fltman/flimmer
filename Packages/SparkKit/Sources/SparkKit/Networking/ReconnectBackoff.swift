import Foundation

/// Reconnect delays for the app's WebSockets: exponential with jitter, so many clients that
/// lost the same server don't all come back in the same instant.
public enum ReconnectBackoff {
    /// Seconds to wait before reconnect attempt number `attempt` (1 = first retry).
    /// Half of the exponential delay is fixed, the other half is scaled by `jitter` (0...1).
    public static func delay(attempt: Int, base: Double = 0.5, cap: Double = 30,
                             jitter: Double = Double.random(in: 0...1)) -> Double {
        let exponential = min(cap, base * pow(2, Double(min(max(attempt, 0), 16))))
        return exponential / 2 + exponential / 2 * min(max(jitter, 0), 1)
    }

    /// Sleeps for `delay(attempt:)`; returns early when the task is cancelled.
    public static func sleep(attempt: Int) async {
        try? await Task.sleep(for: .seconds(delay(attempt: attempt)))
    }
}
