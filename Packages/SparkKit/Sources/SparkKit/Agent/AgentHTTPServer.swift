import Foundation
import Network

/// Which port the agent server takes: the first free one of a range, in order.
public enum AgentPortPlan {
    /// 9002, then 9201–9219. Each app of the family has its own range so they never take each
    /// other's ports: Glimmer 9001 + 9101–9119, Flimmer 9002 + 9201–9219, Jämmer 9003 + 9301–9319.
    public static let defaultPorts: [UInt16] = [9002] + Array(9201...9219)

    /// "9002, 9201–9219": the ports as a short list of runs.
    public static func describe(_ ports: [UInt16]) -> String {
        var runs: [(UInt16, UInt16)] = []
        for p in ports {
            if let last = runs.last, p == last.1 + 1 { runs[runs.count - 1].1 = p } else { runs.append((p, p)) }
        }
        return runs.map { $0.0 == $0.1 ? "\($0.0)" : "\($0.0)–\($0.1)" }.joined(separator: ", ")
    }

    public enum Attempt: Sendable, Equatable {
        case bound
        /// Another process has the port; try the next one.
        case busy
        /// Binding failed for another reason; trying further ports will not help.
        case failed(String)
    }

    public enum Outcome: Sendable, Equatable {
        case bound(UInt16)
        case allBusy
        case failed(UInt16, String)
    }

    /// Tries `ports` in order until one binds; stops at the first failure that isn't "busy".
    public static func choose<S: Sequence<UInt16>>(_ ports: S, attempt: (UInt16) async -> Attempt) async -> Outcome {
        for port in ports {
            switch await attempt(port) {
            case .bound: return .bound(port)
            case .busy: continue
            case .failed(let why): return .failed(port, why)
            }
        }
        return .allBusy
    }
}

/// A tiny HTTP/1.1 server for the agent API on Network.framework. It listens on 127.0.0.1
/// only (never on another interface), answers one request per connection and closes it.
///
/// A body is read into memory (at most `AgentHTTPParser.maxBodyBytes`), except where
/// `streamer` says otherwise once the request's head has arrived: an upload's body is written
/// to a file as it arrives, never held in memory, and the request reaches the handler with
/// `bodyFile`. While such a body arrives the connection's deadline moves with every piece.
public final class AgentHTTPServer: @unchecked Sendable {
    public typealias Handler = @Sendable (AgentHTTPRequest, _ port: UInt16) async -> AgentHTTPResponse
    /// What to do with a request's body, decided from its head (nil: read it as usual).
    public typealias Streamer = @Sendable (AgentHTTPRequest, _ port: UInt16) async -> AgentStreamPlan

    public enum StartError: Error, Sendable, Equatable, LocalizedError {
        case allPortsBusy([UInt16])
        case failed(UInt16, String)

        public var errorDescription: String? {
            switch self {
            case .allPortsBusy(let ports): L("error.agentServer.allPortsBusy", AgentPortPlan.describe(ports))
            case .failed(let port, let why): L("error.agentServer.failed", String(port), why)
            }
        }
    }

    /// Requests that haven't arrived in full after this long are dropped; a streamed body gets
    /// this long again after every piece that arrives.
    public static let requestTimeout: TimeInterval = 15
    public static let maxConnections = 32

    private let handler: Handler
    private let streamer: Streamer?
    private let queue = DispatchQueue(label: "com.brattoo.flimmer.agent-server")
    // Guarded by `queue`.
    private var listener: NWListener?
    private var openConnections = 0
    private var boundPort: UInt16?

    public init(streamer: Streamer? = nil, handler: @escaping Handler) {
        self.handler = handler
        self.streamer = streamer
    }

    public var port: UInt16? { queue.sync { boundPort } }

    /// Binds the first free port of `ports` on 127.0.0.1 and starts serving.
    @discardableResult
    public func start<S: Sequence<UInt16>>(ports: S) async throws -> UInt16 {
        try await start(portList: Array(ports))
    }

    @discardableResult
    public func start(portList ports: [UInt16] = AgentPortPlan.defaultPorts) async throws -> UInt16 {
        let outcome = await AgentPortPlan.choose(ports) { await self.bind($0) }
        switch outcome {
        case .bound(let port): return port
        case .allBusy: throw StartError.allPortsBusy(ports)
        case .failed(let port, let why): throw StartError.failed(port, why)
        }
    }

    public func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            boundPort = nil
        }
    }

    private func bind(_ port: UInt16) async -> AgentPortPlan.Attempt {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return .failed("invalid port") }
        let parameters = NWParameters.tcp
        // Loopback only: the listener's local endpoint is 127.0.0.1, so it is not reachable
        // from the network, whatever the firewall says.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
        parameters.acceptLocalOnly = true
        parameters.allowLocalEndpointReuse = false
        let listener: NWListener
        do { listener = try NWListener(using: parameters) } catch {
            return Self.isAddressInUse(error) ? .busy : .failed(error.localizedDescription)
        }
        return await withCheckedContinuation { continuation in
            let once = OnceFlag()
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard once.claim() else { return }
                    self?.listener = listener
                    self?.boundPort = port
                    continuation.resume(returning: .bound)
                case .failed(let error), .waiting(let error):
                    listener.cancel()
                    guard once.claim() else {
                        // A listener that was running stopped.
                        if self?.listener === listener { self?.listener = nil; self?.boundPort = nil }
                        return
                    }
                    continuation.resume(returning: Self.isAddressInUse(error) ? .busy : .failed(error.localizedDescription))
                case .cancelled:
                    if once.claim() { continuation.resume(returning: .failed("canceled")) }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection, port: port) }
            listener.start(queue: queue)
        }
    }

    static func isAddressInUse(_ error: Error) -> Bool {
        if let nw = error as? NWError, case .posix(let code) = nw { return code == .EADDRINUSE }
        if let posix = error as? POSIXError { return posix.code == .EADDRINUSE }
        return false
    }

    // MARK: Connections (on `queue`)

    /// When a connection that has not sent its whole request is dropped. Only read and changed on `queue`.
    private final class Deadline: @unchecked Sendable {
        var at: DispatchTime
        /// The request has arrived (or been answered): no deadline any more.
        var done = false
        init(_ at: DispatchTime) { self.at = at }
    }

    /// One connection in the count: it leaves it once, whatever states follow. A connection that
    /// fails and is then cancelled (every send cancels when it is done, and a receive that fails
    /// cancels) reports `.failed` and then `.cancelled`; counting both took two off for one, the
    /// count went below the connections that were open, and `maxConnections` no longer held.
    /// Only read and changed on `queue`.
    final class ConnectionSlot: @unchecked Sendable {
        private var ended = false
        /// True the first time only.
        func end() -> Bool {
            if ended { return false }
            ended = true
            return true
        }
    }

    /// How many connections are open now (for tests).
    var connectionCount: Int { queue.sync { openConnections } }

    /// The state handler's part in the count: `.failed` or `.cancelled` ends the slot, once.
    static func leaves(_ state: NWConnection.State, _ slot: ConnectionSlot) -> Bool {
        switch state {
        case .cancelled, .failed: slot.end()
        default: false
        }
    }

    private func accept(_ connection: NWConnection, port: UInt16) {
        guard openConnections < Self.maxConnections else { connection.cancel(); return }
        openConnections += 1
        let slot = ConnectionSlot()
        connection.stateUpdateHandler = { [weak self] state in
            if Self.leaves(state, slot) { self?.openConnections -= 1 }
        }
        connection.start(queue: queue)
        let deadline = Deadline(.now() + Self.requestTimeout)
        watch(connection, deadline)
        receive(connection, buffer: Data(), port: port, deadline: deadline)
    }

    private func watch(_ connection: NWConnection, _ deadline: Deadline) {
        queue.asyncAfter(deadline: deadline.at) { [weak self, weak connection] in
            guard let connection, !deadline.done else { return }
            if DispatchTime.now() < deadline.at { self?.watch(connection, deadline); return }
            // Still waiting for the rest of the request: give up.
            if connection.state == .ready || connection.state == .preparing { connection.cancel() }
        }
    }

    private func receive(_ connection: NWConnection, buffer: Data, port: UInt16, deadline: Deadline) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch AgentHTTPParser.parseHead(buffer) {
            case .complete(let head, let bodyStart, let length):
                if let streamer = self.streamer, length > Int64(AgentHTTPParser.maxBodyBytes) || Self.mayStream(head) {
                    // Decided from the head alone, before the body is read.
                    let leftover = Data(buffer[(buffer.startIndex + bodyStart)...])
                    Task {
                        let plan = await streamer(head, port)
                        self.queue.async { self.follow(plan, head: head, leftover: leftover, buffer: buffer, connection: connection, port: port, deadline: deadline, isComplete: isComplete) }
                    }
                    return
                }
                self.readWhole(buffer, connection: connection, port: port, deadline: deadline, isComplete: isComplete || error != nil)
            case .failure(let failure):
                deadline.done = true
                self.send(.error(failure.apiError), on: connection)
            case .incomplete:
                if isComplete || error != nil { connection.cancel() } else { self.receive(connection, buffer: buffer, port: port, deadline: deadline) }
            }
        }
    }

    /// Whether the streamer is asked about this request's body: a body over 1 MB, or any body
    /// sent to the upload routes (`POST /api/v1/uploads`, `PUT /api/v1/uploads/…`).
    static func mayStream(_ head: AgentHTTPRequest) -> Bool {
        guard head.contentLength > 0 else { return false }
        return (head.method == "POST" || head.method == "PUT") && head.path.hasPrefix("/api/v1/uploads")
    }

    /// The whole request is read into memory, as before.
    private func readWhole(_ buffer: Data, connection: NWConnection, port: UInt16, deadline: Deadline, isComplete: Bool) {
        switch AgentHTTPParser.parse(buffer) {
        case .complete(let request, _):
            deadline.done = true
            let handler = handler
            Task {
                let response = await handler(request, port)
                self.send(response, on: connection)
            }
        case .failure(let failure):
            deadline.done = true
            send(.error(failure.apiError), on: connection)
        case .incomplete:
            if isComplete { connection.cancel(); return }
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
                guard let self else { connection.cancel(); return }
                var more = buffer
                if let data { more.append(data) }
                self.readWhole(more, connection: connection, port: port, deadline: deadline, isComplete: isComplete || error != nil)
            }
        }
    }

    private func follow(_ plan: AgentStreamPlan, head: AgentHTTPRequest, leftover: Data, buffer: Data, connection: NWConnection,
                        port: UInt16, deadline: Deadline, isComplete: Bool) {
        switch plan {
        case .refuse(let response):
            // The body is read and thrown away first: a sender that is still sending would
            // otherwise lose the connection before it reads why (a broken pipe, not a 413).
            drain(head.contentLength - Int64(leftover.count), connection: connection, deadline: deadline) { [weak self] in
                deadline.done = true
                self?.send(response, on: connection)
            }
        case .buffer:
            if head.contentLength > Int64(AgentHTTPParser.maxBodyBytes) {
                deadline.done = true
                send(.error(AgentHTTPParseError.bodyTooLarge.apiError), on: connection)
            } else {
                readWhole(buffer, connection: connection, port: port, deadline: deadline, isComplete: isComplete)
            }
        case .file(let url):
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]),
                  let out = try? FileHandle(forWritingTo: url) else {
                deadline.done = true
                send(.error(AgentAPIError(.internal, "The upload could not be written to disk.")), on: connection)
                return
            }
            let sink = StreamSink(file: url, handle: out, expected: head.contentLength)
            do { try sink.write(leftover) } catch { fail(sink, connection, deadline); return }
            stream(sink, head: head, connection: connection, port: port, deadline: deadline)
        }
    }

    /// A body on its way to a file.
    private final class StreamSink: @unchecked Sendable {
        let file: URL
        let handle: FileHandle
        let expected: Int64
        var written: Int64 = 0
        init(file: URL, handle: FileHandle, expected: Int64) { self.file = file; self.handle = handle; self.expected = expected }
        func write(_ data: Data) throws {
            let room = Int(max(0, expected - written))
            let piece = data.count > room ? data.prefix(room) : data
            guard !piece.isEmpty else { return }
            try handle.write(contentsOf: piece)
            written += Int64(piece.count)
        }
        var finished: Bool { written >= expected }
    }

    private func stream(_ sink: StreamSink, head: AgentHTTPRequest, connection: NWConnection, port: UInt16, deadline: Deadline) {
        if sink.finished {
            deadline.done = true
            try? sink.handle.close()
            var request = head
            request.bodyFile = sink.file
            let handler = handler
            Task {
                let response = await handler(request, port)
                // What the handler did not move away is not kept.
                try? FileManager.default.removeItem(at: sink.file)
                self.send(response, on: connection)
            }
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            if let data, !data.isEmpty {
                deadline.at = .now() + Self.requestTimeout
                do { try sink.write(data) } catch { self.fail(sink, connection, deadline); return }
            }
            if sink.finished { self.stream(sink, head: head, connection: connection, port: port, deadline: deadline); return }
            if isComplete || error != nil {
                // The sender stopped before the whole body: nothing is kept.
                deadline.done = true
                try? sink.handle.close()
                try? FileManager.default.removeItem(at: sink.file)
                connection.cancel()
                return
            }
            self.stream(sink, head: head, connection: connection, port: port, deadline: deadline)
        }
    }

    /// Reads `remaining` bytes and keeps none of them, then `then` (also when the sender stops).
    private func drain(_ remaining: Int64, connection: NWConnection, deadline: Deadline, then: @escaping @Sendable () -> Void) {
        guard remaining > 0 else { then(); return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            let left = remaining - Int64(data?.count ?? 0)
            if data?.isEmpty == false { deadline.at = .now() + Self.requestTimeout }
            if left <= 0 || isComplete || error != nil || self == nil { then(); return }
            self?.drain(left, connection: connection, deadline: deadline, then: then)
        }
    }

    private func fail(_ sink: StreamSink, _ connection: NWConnection, _ deadline: Deadline) {
        deadline.done = true
        try? sink.handle.close()
        try? FileManager.default.removeItem(at: sink.file)
        send(.error(AgentAPIError(.noSpace, "The upload could not be written to disk; it may be full.")), on: connection)
    }

    private func send(_ response: AgentHTTPResponse, on connection: NWConnection) {
        connection.send(content: response.serialized(), contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// True once, for the first caller.
private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool { lock.withLock { if claimed { return false }; claimed = true; return true } }
}
