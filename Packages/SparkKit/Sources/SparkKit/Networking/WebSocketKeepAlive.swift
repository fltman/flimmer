import Foundation

/// Pings a web socket until cancelled. A ping that is not answered within `timeout` cancels the
/// socket, which makes its pending `receive()` throw and its loop reconnect: a server that has
/// stopped answering (frozen, or a half-open connection) would otherwise look connected forever.
///
/// The workspace's event socket pings every 25 s (`events`). The canvas's and the screenplay's
/// live documents ping every 5 s and give an answer 5 s (`liveDocument`), so the window's status
/// says "Connecting…" within about ten seconds of the server going silent, and live again when it
/// answers (P10: the status never changed while the server was frozen).
public enum WebSocketKeepAlive {
    public struct Timing: Sendable, Equatable {
        public var interval: Duration
        public var timeout: Duration
        public init(interval: Duration, timeout: Duration) { self.interval = interval; self.timeout = timeout }

        public static let events = Timing(interval: .seconds(25), timeout: .seconds(25))
        public static let liveDocument = Timing(interval: .seconds(5), timeout: .seconds(5))
    }

    /// Pings `ws` every `timing.interval` until cancelled or a ping goes unanswered (the socket
    /// is then cancelled).
    static func run(_ ws: URLSessionWebSocketTask, _ timing: Timing) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: timing.interval)
            guard !Task.isCancelled else { return }
            guard await answers(ws, within: timing.timeout) else {
                if !Task.isCancelled { ws.cancel(with: .goingAway, reason: nil) }
                return
            }
        }
    }

    /// One ping: true when the pong comes in time.
    static func answers(_ ws: URLSessionWebSocketTask, within timeout: Duration) async -> Bool {
        let outcome = PingOutcome()
        ws.sendPing { error in outcome.resolve(error == nil) }
        let timer = Task {
            guard (try? await Task.sleep(for: timeout)) != nil else { return }
            outcome.resolve(false)
        }
        defer { timer.cancel() }
        return await outcome.wait()
    }

    /// The outcome of one ping: resolved once, by the pong handler or by the timeout,
    /// whichever comes first (URLSession may call the pong handler more than once).
    final class PingOutcome: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Bool?
        private var waiter: CheckedContinuation<Bool, Never>?

        func resolve(_ value: Bool) {
            let waiting = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
                guard result == nil else { return nil }
                result = value
                defer { waiter = nil }
                return waiter
            }
            waiting?.resume(returning: value)
        }

        func wait() async -> Bool {
            await withCheckedContinuation { continuation in
                let known = lock.withLock { () -> Bool? in
                    if result == nil { waiter = continuation }
                    return result
                }
                if let known { continuation.resume(returning: known) }
            }
        }
    }
}
