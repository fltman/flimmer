import Foundation

/// `ScreenplayTransport` over `/native/screenplay/<scriptId>`, reconnecting with backoff.
public final class WebSocketScreenplayTransport: ScreenplayTransport, @unchecked Sendable {
    public let incoming: AsyncStream<Data?>
    private let continuation: AsyncStream<Data?>.Continuation
    private let api: APIClient
    private let scriptId: String
    private let session: URLSession
    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?
    private var loop: Task<Void, Never>?
    private let keepAlive: WebSocketKeepAlive.Timing

    /// `keepAlive`: how often the connection is pinged once it is up (`WebSocketKeepAlive`): a
    /// server that stops answering is noticed within seconds, and the editor says "Connecting…"
    /// until it answers again.
    public init(api: APIClient, scriptId: String, session: URLSession? = nil, keepAlive: WebSocketKeepAlive.Timing = .liveDocument) {
        (incoming, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
        self.api = api
        self.scriptId = scriptId
        self.session = session ?? api.secretSession
        self.keepAlive = keepAlive
    }

    public func start() async {
        lock.withLock {
            guard loop == nil else { return }
            loop = Task { [weak self] in await self?.run() }
        }
    }

    public func stop() async {
        let current = lock.withLock { () -> URLSessionWebSocketTask? in
            loop?.cancel()
            loop = nil
            defer { task = nil }
            return task
        }
        current?.cancel(with: .goingAway, reason: nil)
        continuation.finish()
    }

    public func send(_ data: Data) async {
        guard let ws = lock.withLock({ task }) else { return }
        try? await ws.send(.string(String(decoding: data, as: UTF8.self)))
    }

    /// How many connections were opened (the tests count that nothing tries again).
    public var connectionAttempts: Int { lock.withLock { attempts } }
    private var attempts = 0

    /// The frames after which the server closes and nothing is to be tried again.
    static func endsTheConnection(_ frame: Data) -> Bool {
        struct Frame: Decodable { let type: String }
        let type = (try? JSONDecoder().decode(Frame.self, from: frame))?.type
        // `gone`, `deleted`: the screenplay was deleted (block S).
        return type == "removed" || type == "trashed" || type == "gone" || type == "deleted"
    }

    private func run() async {
        var attempt = 0
        var forceRefresh = false
        while !Task.isCancelled {
            var ws: URLSessionWebSocketTask?
            var pinging: Task<Void, Never>?
            defer { pinging?.cancel() }
            do {
                let token = try await api.freshAccessToken(forceRefresh: forceRefresh)
                forceRefresh = false
                guard let url = api.webSocketURL(path: "/native/screenplay/\(scriptId)") else { return }
                var request = URLRequest(url: url)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                api.prepare(&request)
                let t = session.webSocketTask(with: request)
                lock.withLock { attempts += 1 }
                t.maximumMessageSize = 8 << 20
                ws = t
                lock.withLock { task = t }
                t.resume()
                continuation.yield(nil)        // (re)connected: a snapshot follows
                while !Task.isCancelled {
                    let frame: Data
                    switch try await t.receive() {
                    case .string(let s): frame = Data(s.utf8)
                    case .data(let d): frame = d
                    @unknown default: continue
                    }
                    continuation.yield(frame)
                    attempt = 0
                    // Up: pinged from its first frame on; an unanswered ping cancels `t`, and `receive()` throws.
                    if pinging == nil {
                        let timing = keepAlive
                        pinging = Task { await WebSocketKeepAlive.run(t, timing) }
                    }
                    // Taken out of the project (block 403→404), or it went to the trash: the
                    // server closes next, and the connection is never opened again.
                    if Self.endsTheConnection(frame) {
                        lock.withLock { task = nil }
                        t.cancel(with: .goingAway, reason: nil)
                        return
                    }
                }
            } catch let error as APIError where error == .unauthorized {
                return
            } catch {
                let status = (ws?.response as? HTTPURLResponse)?.statusCode
                if status == 401 { forceRefresh = true }
                // 404 (403 from an older server): the server will not have this user here (block
                // 403→404). Never tried again; the session hears it as the frame `refused`.
                if status == 404 || status == 403 {
                    lock.withLock { task = nil }
                    continuation.yield(Data(#"{"type":"refused"}"#.utf8))
                    return
                }
            }
            pinging?.cancel()
            lock.withLock { task = nil }
            guard !Task.isCancelled else { return }
            attempt += 1
            await ReconnectBackoff.sleep(attempt: attempt)
        }
    }
}
