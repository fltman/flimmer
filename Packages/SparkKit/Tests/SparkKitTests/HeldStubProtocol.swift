import Foundation
@testable import SparkKit

/// A stub server whose answers can be HELD until the test lets them go: the
/// request is seen at once (`calls`, `requests`), and an answer with a `hold` name comes only
/// when `release(_:)` is called with that name. Meanwhile the client can send other requests
/// (a DELETE while a POST waits for its answer), which is what the Stop rule's tests need:
/// StubProtocol answers inside `startLoading`, so a held answer there would hold the loading
/// thread too.
///
/// A held answer is delivered on the run loop of the thread that started loading, as
/// URLProtocol wants. A request the client cancels meanwhile (`stopLoading`) gets no answer and
/// is listed in `stopped`.
final class HeldStubProtocol: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status: Int
        var body: String
        /// The gate this answer waits for (nil: at once).
        var hold: String?
        /// Fails the request instead (a timeout, a lost connection), after the hold if any.
        var fail: URLError.Code?
        /// Sent at once, with the status, before the hold (a stream's first events); `body` is
        /// the rest, sent when the hold is released.
        var prefix: String?
        var contentType = "application/json"
        init(_ status: Int, _ body: String, hold: String? = nil, fail: URLError.Code? = nil, prefix: String? = nil,
             contentType: String = "application/json") {
            self.status = status; self.body = body; self.hold = hold; self.fail = fail; self.prefix = prefix; self.contentType = contentType
        }
    }
    typealias Handler = @Sendable (URLRequest, _ body: Data?) -> Reply

    /// One host's stub server.
    final class Server: @unchecked Sendable {
        let host: String
        private let lock = NSLock()
        private let handler: Handler
        private var log: [String] = []
        private var seen: [(URLRequest, Data?)] = []
        private var released: Set<String> = []
        private var waiting: [String: [@Sendable () -> Void]] = [:]
        private var stoppedLog: [String] = []

        init(host: String, handler: @escaping Handler) { self.host = host; self.handler = handler }

        /// "METHOD /path" of every request, in the order they came.
        var calls: [String] { lock.withLock { log } }
        /// The requests with their bodies, in the order they came.
        var requests: [(request: URLRequest, body: Data?)] { lock.withLock { seen.map { ($0.0, $0.1) } } }
        /// "METHOD /path" of the requests the client cancelled before their answer.
        var stopped: [String] { lock.withLock { stoppedLog } }

        /// The JSON bodies of the requests to `path` (method and path, "POST /api/…").
        func bodies(_ call: String) -> [[String: Any]] {
            requests.filter { "\($0.request.httpMethod ?? "GET") \($0.request.url?.path() ?? "")" == call }
                .map { ($0.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:] }
        }

        /// Lets every answer held on `gate` go (and any that is held on it later).
        func release(_ gate: String) {
            let go = lock.withLock { () -> [@Sendable () -> Void] in
                released.insert(gate)
                return waiting.removeValue(forKey: gate) ?? []
            }
            for answer in go { answer() }
        }

        var api: APIClient {
            APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                      session: HeldStubProtocol.session)
        }

        fileprivate func take(_ request: URLRequest) -> Reply {
            let body = FakeShotServer.bodyData(request)
            lock.withLock {
                log.append("\(request.httpMethod ?? "GET") \(request.url?.path() ?? "")")
                seen.append((request, body))
            }
            return handler(request, body)
        }

        /// Runs `answer` when `gate` is released (at once when it already was).
        fileprivate func when(_ gate: String, _ answer: @escaping @Sendable () -> Void) {
            let now = lock.withLock { () -> Bool in
                if released.contains(gate) { return true }
                waiting[gate, default: []].append(answer)
                return false
            }
            if now { answer() }
        }

        fileprivate func noteStopped(_ call: String) { lock.withLock { stoppedLog.append(call) } }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [String: Server] = [:]

    /// A stub server for `host` (one host per test).
    @discardableResult
    static func serve(_ host: String, _ handler: @escaping Handler) -> Server {
        let server = Server(host: host, handler: handler)
        lock.withLock { servers[host] = server }
        return server
    }

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HeldStubProtocol.self]
        return URLSession(configuration: config)
    }()

    private let stateLock = NSLock()
    private var isStopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host() ?? ""
        guard let server = Self.lock.withLock({ Self.servers[host] }) else {
            deliver(Reply(500, ""))
            return
        }
        let reply = server.take(request)
        guard let gate = reply.hold else { deliver(reply); return }
        if let prefix = reply.prefix {
            let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: ["Content-Type": reply.contentType])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(prefix.utf8))
            stateLock.withLock { headersSent = true }
        }
        nonisolated(unsafe) let loop = CFRunLoopGetCurrent()
        let call = "\(request.httpMethod ?? "GET") \(request.url?.path() ?? "")"
        stateLock.withLock { self.call = call; self.server = server }
        server.when(gate) { [weak self] in
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { self?.deliver(reply) }
            CFRunLoopWakeUp(loop)
        }
    }

    private var call: String?
    private var server: Server?
    private var headersSent = false

    override func stopLoading() {
        let (wasStopped, call, server) = stateLock.withLock { () -> (Bool, String?, Server?) in
            let was = isStopped
            isStopped = true
            return (was, self.call, self.server)
        }
        if !wasStopped, let call, let server { server.noteStopped(call) }
    }

    private func deliver(_ reply: Reply) {
        let (stopped, sent) = stateLock.withLock { () -> (Bool, Bool) in
            if isStopped { return (true, headersSent) }
            // Answered: a later stopLoading is not a cancel.
            isStopped = true
            call = nil
            return (false, headersSent)
        }
        guard !stopped else { return }
        if let code = reply.fail {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        if !sent {
            let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: ["Content-Type": reply.contentType])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
