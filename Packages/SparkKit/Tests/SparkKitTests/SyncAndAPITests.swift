import Foundation
import Testing
@testable import SparkKit

@MainActor
@Suite struct PendingChangesTests {
    @Test func tracksUpsertsAndRemovalsSeparately() {
        let a = CanvasNode(id: "a", type: .stickyNote, x: 0, y: 0, width: 1, height: 1)
        let b = CanvasNode(id: "b", type: .stickyNote, x: 0, y: 0, width: 1, height: 1)
        let model = CanvasModel(nodes: [a, b])
        model.move(["a"], by: CGSize(width: 1, height: 0))
        model.remove(["b"])
        let changes = model.takePendingChanges()
        #expect(changes.upserts.map(\.id) == ["a"])
        #expect(changes.removals == ["b"])
        #expect(!model.isDirty)
        #expect(model.takePendingChanges().upserts.isEmpty)
    }

    @Test func removingAnEditedNodeOnlyRemoves() {
        let model = CanvasModel()
        model.add(CanvasNode(id: "n", type: .textLabel, x: 0, y: 0, width: 1, height: 1))
        model.remove(["n"])
        let changes = model.takePendingChanges()
        #expect(changes.upserts.isEmpty)
        #expect(changes.removals == ["n"])
    }

    @Test func requeueRetriesFailedSave() {
        let model = CanvasModel()
        model.add(CanvasNode(id: "n", type: .textLabel, x: 0, y: 0, width: 1, height: 1))
        let changes = model.takePendingChanges()
        model.requeue(upserts: changes.upserts, removals: changes.removals)
        #expect(model.isDirty)
        #expect(model.takePendingChanges().upserts.map(\.id) == ["n"])
    }
}

@Suite struct BridgeWireFormatTests {
    @Test func decodesFramesAndSkipsMalformedNodes() throws {
        let json = ##"{"type":"upsert","nodes":[{"id":"ok","type":"image","x":1,"y":2,"width":3,"height":4,"data":{"url":"/uploads/a.png"}},{"id":"bad","type":"not-a-type"}]}"##
        let frame = try JSONDecoder().decode(ServerFrame.self, from: Data(json.utf8))
        #expect(frame.decodedNodes.map(\.id) == ["ok"])
    }

    @Test func collaboratorFromWebAwarenessState() throws {
        let json = ##"{"type":"presence","updated":[{"clientId":42,"state":{"user":{"name":"Sara","color":"#4ECDC4","avatar":null},"cursor":{"x":10.5,"y":-3},"selection":["n1"],"canvasId":null}},{"clientId":7,"state":null}],"removed":[9]}"##
        let frame = try JSONDecoder().decode(ServerFrame.self, from: Data(json.utf8))
        let entries = frame.updated ?? []
        let sara = try #require(Collaborator(clientId: entries[0].clientId, state: entries[0].state))
        #expect(sara.name == "Sara" && sara.cursor == CGPoint(x: 10.5, y: -3) && sara.selection == ["n1"])
        #expect(sara.canvasId == nil)
        #expect(Collaborator(clientId: 7, state: entries[1].state) == nil)
        #expect(frame.removed == [9])
    }

    @Test func presenceEncodesExplicitNulls() throws {
        let data = try JSONEncoder().encode(PresenceState(user: .init(name: "A", color: "#fff", avatar: nil)))
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["cursor"] is NSNull)
        #expect(obj["canvasId"] is NSNull)
    }

    @Test func canvasNodeOmitsNilGroupId() throws {
        // The server's zod schema accepts a missing groupId but rejects null.
        let data = try JSONEncoder().encode(CanvasNode(id: "x", type: .group, x: 0, y: 0, width: 1, height: 1))
        #expect(!String(decoding: data, as: UTF8.self).contains("groupId"))
    }
}

@Suite struct APIDecodingTests {
    @Test func decodesServerDates() throws {
        let json = ##"{"id":"p","workspaceId":"w","name":"Demo","description":null,"thumbnailUrl":null,"createdById":"u","createdAt":"2026-11-13T10:00:00.123Z","updatedAt":"2026-11-13T10:00:00Z","myRole":"editor"}"##
        let p = try APIClient.decoder.decode(Project.self, from: Data(json.utf8))
        #expect(p.myRole == .editor)
        #expect(abs(p.createdAt.timeIntervalSince(p.updatedAt) - 0.123) < 0.001)
    }

    @Test func resolvesMediaURLs() {
        let api = APIClient(baseURL: URL(string: "http://localhost:3001")!, tokenStore: MemoryTokenStore())
        #expect(api.resolveMediaURL("/uploads/a.png")?.absoluteString == "http://localhost:3001/uploads/a.png")
        #expect(api.resolveMediaURL("https://cdn.example/x.png")?.absoluteString == "https://cdn.example/x.png")
        #expect(api.webSocketURL(path: "/native/canvas/p1")?.absoluteString == "ws://localhost:3001/native/canvas/p1")
    }
}

/// Refresh flow against a stubbed server: 401 → refresh → retry with the new token.
@Suite(.serialized) struct APIRefreshTests {
    @Test func refreshesOnceAndRetries() async throws {
        let store = MemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "r1"))
        StubProtocol.handler = { request in
            switch (request.url!.path, request.value(forHTTPHeaderField: "Authorization")) {
            case ("/api/auth/refresh", _):
                return (200, ##"{"tokens":{"accessToken":"new","refreshToken":"r2"}}"##)
            case ("/api/workspaces", "Bearer new"):
                return (200, ##"{"data":[{"id":"w","name":"WS","slug":"ws","ownerId":"u","role":"owner"}]}"##)
            default:
                return (401, ##"{"error":"Invalid or expired token"}"##)
            }
        }
        let api = APIClient(baseURL: URL(string: "http://test")!, tokenStore: store, session: StubProtocol.session)
        let workspaces = try await api.workspaces()
        #expect(workspaces.map(\.id) == ["w"])
        #expect(store.load() == AuthTokens(accessToken: "new", refreshToken: "r2"))
    }

    @Test func failedRefreshClearsSession() async {
        let store = MemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "bad"))
        StubProtocol.handler = { _ in (401, ##"{"error":"nope"}"##) }
        let api = APIClient(baseURL: URL(string: "http://test")!, tokenStore: store, session: StubProtocol.session)
        await #expect(throws: APIError.unauthorized) { _ = try await api.workspaces() }
        #expect(store.load() == nil)
    }
}

final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: AuthTokens?
    init(_ tokens: AuthTokens? = nil) { self.tokens = tokens }
    func load() -> AuthTokens? { lock.withLock { tokens } }
    func save(_ tokens: AuthTokens?) { lock.withLock { self.tokens = tokens } }
}

/// URLProtocol stub with handlers keyed by host, so parallel suites don't interfere.
///
/// It also counts, per host, the requests URLSession has handed to it and those it has finished
/// (answered, or stopped by a cancel): `inFlight(host:)`. A request handed over just before its
/// task was cancelled can still reach the handler after the caller has seen the cancellation,
/// because URLSession starts the stub on a thread of its own (2026-11-30:
/// RadioPlayResumeTests counted one read more than it had read back, under load). A test that
/// reads a handler's count after a cancel waits for `inFlight` to be 0 first.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) -> (Int, String)
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    nonisolated(unsafe) private static var handedOver: [String: Int] = [:]
    nonisolated(unsafe) private static var finished: [String: Int] = [:]
    private var done = false                 // under `lock`: this request is counted as finished

    override init(request: URLRequest, cachedResponse: CachedURLResponse?, client: (any URLProtocolClient)?) {
        super.init(request: request, cachedResponse: cachedResponse, client: client)
        let host = request.url?.host() ?? ""
        Self.lock.withLock { Self.handedOver[host, default: 0] += 1 }
    }
    /// Requests for `host` handed to the stub and not yet answered or stopped.
    static func inFlight(host: String) -> Int {
        lock.withLock { handedOver[host, default: 0] - finished[host, default: 0] }
    }
    private func finish() {
        let host = request.url?.host() ?? ""
        Self.lock.withLock {
            guard !done else { return }
            done = true
            Self.finished[host, default: 0] += 1
        }
    }
    static var handler: Handler {
        get { lock.withLock { handlers["test"] ?? { _ in (500, "") } } }
        set { setHandler(newValue, host: "test") }
    }
    static func setHandler(_ handler: @escaping Handler, host: String) { lock.withLock { handlers[host] = handler } }
    /// Headers the stub's answers for `host` carry besides Content-Type (`SkippedMediaTests`).
    nonisolated(unsafe) private static var extraHeaders: [String: [String: String]] = [:]
    static func setHeaders(_ headers: [String: String], host: String) { lock.withLock { extraHeaders[host] = headers } }
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let host = request.url?.host() ?? ""
        let handler = Self.lock.withLock { Self.handlers[host] } ?? { _ in (500, "") }
        let (status, body) = handler(request)
        finish()
        let extra = Self.lock.withLock { Self.extraHeaders[host] } ?? [:]
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: extra.merging(["Content-Type": "application/json"]) { $1 })!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { finish() }
}

@Suite struct CancelledRequestTests {
    /// A cancelled request (the panel that asked went away) is a `CancellationError`, not a
    /// transport error, so it is never shown as "Kunde inte nå servern" (the script versions panel).
    @Test func cancelledRequestIsCancellationNotUnreachable() async throws {
        AudioStubProtocol.setHandler({ r in
            r.url?.path() == "/api/scripts/s-cancel/versions" ? .fail(.cancelled) : .fail(.cannotConnectToHost)
        }, host: "cancelled-request")
        let api = AudioStubProtocol.api("cancelled-request")
        await #expect(throws: CancellationError.self) { _ = try await api.scriptVersions(scriptId: "s-cancel") }
        do {
            _ = try await api.scriptVersions(scriptId: "s-down")
            Issue.record("expected a transport error")
        } catch APIError.transport {
        } catch {
            Issue.record("unexpected \(error)")
        }
        #expect(APIClient.transportError(URLError(.cancelled)) is CancellationError)
        #expect(APIClient.transportError(CancellationError()) is CancellationError)
        #expect(APIClient.transportError(URLError(.timedOut)) is APIError)
    }

    /// A script without versions decodes to an empty list (the "Inga versioner" state).
    @Test func scriptWithoutVersionsIsAnEmptyList() async throws {
        AudioStubProtocol.setHandler({ _ in .json(200, #"{"data":[]}"#) }, host: "no-versions")
        #expect(try await AudioStubProtocol.api("no-versions").scriptVersions(scriptId: "s-empty").isEmpty)
    }
}
