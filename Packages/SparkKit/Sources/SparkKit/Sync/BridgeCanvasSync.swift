import Foundation
import CoreGraphics

/// `CanvasSync` over the server's JSON bridge (`/native/canvas/<projectId>`), which reads
/// and writes the same Yjs document web clients use. See
/// `server/src/yjs/native-bridge.ts` in the videoproducer repo for the protocol.
public final class BridgeCanvasSync: CanvasSync, @unchecked Sendable {
    public struct LocalUser: Sendable {
        public var name: String
        public var colorHex: String
        public var avatarURL: String?
        public init(name: String, colorHex: String, avatarURL: String?) {
            self.name = name
            self.colorHex = colorHex
            self.avatarURL = avatarURL
        }
    }

    public let events: AsyncStream<CanvasSyncEvent>
    private let continuation: AsyncStream<CanvasSyncEvent>.Continuation
    private let state: State

    /// `keepAlive`: how often the connection is pinged once it is up, and how long a pong may take
    /// (`WebSocketKeepAlive`): a server that stops answering is noticed within seconds, and the
    /// canvas says "Connecting…" until it answers again.
    public init(api: APIClient, projectId: String, user: LocalUser, session: URLSession? = nil,
                keepAlive: WebSocketKeepAlive.Timing = .liveDocument) {
        let session = session ?? api.secretSession
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
        state = State(api: api, projectId: projectId, user: user, session: session, keepAlive: keepAlive, emit: continuation)
    }

    public func connect() async throws { await state.start() }

    public func disconnect() async {
        await state.stop()
        continuation.finish()
    }

    public func upsert(_ nodes: [CanvasNode]) async { await state.upsert(nodes) }
    public func remove(_ ids: [String]) async { await state.remove(ids) }

    public func updatePresence(cursor: CGPoint?, selection: [String], canvasId: String?) async {
        await state.updatePresence(cursor: cursor, selection: selection, canvasId: canvasId)
    }

    /// How many connections were opened (for the tests: none after `removed` or a refusal).
    public var connectionAttempts: Int { get async { await state.attempts } }
    /// The connection loop has returned (after `removed`, `trashed`, a refusal or `disconnect`):
    /// no connection is tried again.
    public var connectionLoopEnded: Bool { get async { await state.loopEnded } }

    // MARK: - Connection state

    private actor State {
        let api: APIClient
        let projectId: String
        let user: LocalUser
        let session: URLSession
        let keepAlive: WebSocketKeepAlive.Timing
        let emit: AsyncStream<CanvasSyncEvent>.Continuation

        var task: URLSessionWebSocketTask?
        /// Pings the connection that is up (from its first snapshot until it ends).
        var pinging: Task<Void, Never>?
        var runLoop: Task<Void, Never>?
        var heartbeat: Task<Void, Never>?
        var stopped = false
        var collaborators: [Int: Collaborator] = [:]
        var presence = PresenceState()
        /// Upserts coalesced per node id and flushed at most every `flushInterval`
        /// (dragging produces one change per mouse event).
        var pendingUpserts: [String: CanvasNode] = [:]
        var flushScheduled = false
        static let flushInterval: Duration = .milliseconds(33)

        init(api: APIClient, projectId: String, user: LocalUser, session: URLSession, keepAlive: WebSocketKeepAlive.Timing,
             emit: AsyncStream<CanvasSyncEvent>.Continuation) {
            self.api = api
            self.projectId = projectId
            self.user = user
            self.session = session
            self.keepAlive = keepAlive
            self.emit = emit
        }

        func start() {
            guard runLoop == nil else { return }
            stopped = false
            runLoop = Task { await self.connectLoop() }
            heartbeat = Task {
                // The server's Awareness drops states not renewed within 30 s.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(15))
                    await self.sendPresence()
                }
            }
        }

        func stop() {
            stopped = true
            runLoop?.cancel()
            heartbeat?.cancel()
            runLoop = nil
            heartbeat = nil
            pinging?.cancel()
            pinging = nil
            task?.cancel(with: .goingAway, reason: nil)
            task = nil
        }

        /// After a refused handshake: the loop is over and may be started again (`connect`), if
        /// the project turns out to be there after all.
        private func refused() {
            runLoop = nil
            heartbeat?.cancel()
            heartbeat = nil
        }

        /// How many times a connection was opened (the tests count that nothing tries again).
        private(set) var attempts = 0
        /// The connection loop has returned: nothing will connect again until `start`.
        private(set) var loopEnded = false

        private func connectLoop() async {
            loopEnded = false
            defer { loopEnded = true }
            var attempt = 0
            var forceRefresh = false
            while !stopped, !Task.isCancelled {
                do {
                    let token = try await api.freshAccessToken(forceRefresh: forceRefresh)
                    forceRefresh = false
                    guard let url = api.webSocketURL(path: "/native/canvas/\(projectId)") else { return }
                    var request = URLRequest(url: url)
                    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    api.prepare(&request)
                    let ws = session.webSocketTask(with: request)
                    attempts += 1
                    ws.maximumMessageSize = 16 << 20
                    task = ws
                    ws.resume()
                    try await receiveLoop(ws) { attempt = 0 }
                } catch let error as APIError where error == .unauthorized {
                    pinging?.cancel(); pinging = nil
                    return // session expired; APIClient has notified the app
                } catch {
                    // A 401 during the handshake surfaces as a failed response; refresh once.
                    let status = (task?.response as? HTTPURLResponse)?.statusCode
                    if status == 401 { forceRefresh = true }
                    // 404 (403 from an older server): the server will not have this user here. Never
                    // tried again (block 403→404); `ProjectAccess` asks whether the project is gone.
                    if !stopped, status == 404 || status == 403 {
                        stopped = true
                        task = nil
                        emit.yield(.connectionChanged(isConnected: false))
                        emit.yield(.connectionRefused)
                        refused()
                        return
                    }
                }
                pinging?.cancel()
                pinging = nil
                task = nil
                emit.yield(.connectionChanged(isConnected: false))
                if !collaborators.isEmpty {
                    collaborators = [:]
                    emit.yield(.collaborators([]))
                }
                // `trashed` or `removed` came, or the window stopped it: never opened again.
                guard !stopped else { return }
                attempt += 1
                await ReconnectBackoff.sleep(attempt: attempt)
            }
        }

        private func receiveLoop(_ ws: URLSessionWebSocketTask, onConnected: () -> Void) async throws {
            while true {
                let message = try await ws.receive()
                let data: Data
                switch message {
                case .string(let s): data = Data(s.utf8)
                case .data(let d): data = d
                @unknown default: continue
                }
                guard let frame = try? JSONDecoder().decode(ServerFrame.self, from: data) else { continue }
                if frame.type == "snapshot" {
                    onConnected()
                    emit.yield(.connectionChanged(isConnected: true))
                    // Pinged from now on: an unanswered ping cancels `ws`, and `receive()` throws.
                    if pinging == nil {
                        let timing = keepAlive
                        pinging = Task { await WebSocketKeepAlive.run(ws, timing) }
                    }
                    await sendPresence()
                }
                handle(frame)
            }
        }

        private func handle(_ frame: ServerFrame) {
            switch frame.type {
            case "snapshot":
                emit.yield(.snapshot(frame.decodedNodes))
            case "upsert":
                let nodes = frame.decodedNodes
                if !nodes.isEmpty { emit.yield(.upserted(nodes)) }
            case "remove":
                if let ids = frame.ids, !ids.isEmpty { emit.yield(.removed(ids)) }
            case "presence":
                for entry in frame.updated ?? [] {
                    if let c = Collaborator(clientId: entry.clientId, state: entry.state) {
                        collaborators[entry.clientId] = c
                    } else {
                        collaborators[entry.clientId] = nil // state cleared (null)
                    }
                }
                for id in frame.removed ?? [] { collaborators[id] = nil }
                emit.yield(.collaborators(collaborators.values.sorted { $0.id < $1.id }))
            case "trashed":
                // The project is in the trash: nothing more is sent, and the connection is not
                // opened again (the server would refuse it; the app closes the project).
                stopped = true
                emit.yield(.projectTrashed)
            case "removed":
                // The user was taken out of the project (block 403→404): the same, the server closes
                // with 4403 next.
                stopped = true
                emit.yield(.accessRemoved)
            default:
                break
            }
        }

        // MARK: Outgoing

        func upsert(_ nodes: [CanvasNode]) {
            for node in nodes { pendingUpserts[node.id] = node }
            guard !flushScheduled else { return }
            flushScheduled = true
            Task {
                try? await Task.sleep(for: Self.flushInterval)
                await self.flushUpserts()
            }
        }

        private func flushUpserts() async {
            flushScheduled = false
            guard !pendingUpserts.isEmpty else { return }
            let nodes = Array(pendingUpserts.values)
            pendingUpserts = [:]
            await send(OutgoingNodes(type: "upsert", nodes: nodes))
        }

        func remove(_ ids: [String]) async {
            for id in ids { pendingUpserts[id] = nil }
            await send(OutgoingIDs(type: "remove", ids: ids))
        }

        func updatePresence(cursor: CGPoint?, selection: [String], canvasId: String?) async {
            presence.cursor = cursor.map { PresenceState.Point(x: $0.x, y: $0.y) }
            presence.selection = selection
            presence.canvasId = canvasId
            await sendPresence()
        }

        func sendPresence() async {
            presence.user = .init(name: user.name, color: user.colorHex, avatar: user.avatarURL)
            await send(OutgoingPresence(type: "presence", state: presence))
        }

        private func send<T: Encodable>(_ value: T) async {
            guard let task, let data = try? JSONEncoder().encode(value) else { return }
            try? await task.send(.string(String(decoding: data, as: UTF8.self)))
        }
    }
}

// MARK: - Wire format

/// Awareness state as web clients set it (`client/src/hooks/useYjs.ts`).
struct PresenceState: Codable, Sendable {
    struct User: Codable, Sendable { var name: String; var color: String; var avatar: String? }
    struct Point: Codable, Sendable { var x: Double; var y: Double }
    var user: User?
    var cursor: Point?
    var selection: [String] = []
    var canvasId: String?

    func encode(to encoder: Encoder) throws {
        // Explicit nulls: web clients distinguish "no cursor" from a missing key.
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(user, forKey: .user)
        try c.encode(cursor, forKey: .cursor)
        try c.encode(selection, forKey: .selection)
        try c.encode(canvasId, forKey: .canvasId)
    }
}

private struct OutgoingNodes: Encodable { let type: String; let nodes: [CanvasNode] }
private struct OutgoingIDs: Encodable { let type: String; let ids: [String] }
private struct OutgoingPresence: Encodable { let type: String; let state: PresenceState }

struct ServerFrame: Decodable {
    struct PresenceEntry: Decodable { let clientId: Int; let state: JSONValue? }
    let type: String
    let nodes: [JSONValue]?
    let ids: [String]?
    let updated: [PresenceEntry]?
    let removed: [Int]?

    /// Decodes nodes one by one so a single malformed node (written by any client)
    /// doesn't drop the whole frame.
    var decodedNodes: [CanvasNode] {
        (nodes ?? []).compactMap { value in
            guard let data = try? JSONEncoder().encode(value) else { return nil }
            return try? JSONDecoder().decode(CanvasNode.self, from: data)
        }
    }
}

extension Collaborator {
    /// Builds a collaborator from an awareness state; nil for cleared/invalid states.
    init?(clientId: Int, state: JSONValue?) {
        guard let state, case .object = state, let user = state["user"], case .object = user else { return nil }
        let cursor: CGPoint? = {
            guard let c = state["cursor"], let x = c["x"]?.doubleValue, let y = c["y"]?.doubleValue else { return nil }
            return CGPoint(x: x, y: y)
        }()
        let selection: [String] = {
            if case .array(let items)? = state["selection"] { return items.compactMap(\.stringValue) }
            return []
        }()
        self.init(id: clientId,
                  name: user["name"]?.stringValue ?? L("presence.anonymous"),
                  colorHex: user["color"]?.stringValue ?? "#FF6B6B",
                  avatarURL: user["avatar"]?.stringValue,
                  cursor: cursor,
                  selection: selection,
                  canvasId: state["canvasId"]?.stringValue)
    }
}
