import Foundation
import Testing
@testable import SparkKit

/// Minimal in-memory fake of the project/shot endpoints.
final class FakeShotServer: @unchecked Sendable {
    let lock = NSLock()
    var shots: [String: [String: Any]] = [:]   // id -> row
    var patches: [(String, [String: Any])] = []
    var takes: [(String, [String: Any])] = []
    var failPatches = false
    var nextId = 0
    /// Shots in the server's trash (`ShotEditorTests.trash` answers DELETE and restore).
    var trashed: [String: [String: Any]] = [:]

    func handle(_ r: URLRequest) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        let path = r.url!.path
        let body = Self.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func json(_ o: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: ["data": o]), as: UTF8.self) }
        switch (r.httpMethod!, path) {
        case ("GET", "/api/projects/p1"):
            return (200, json(["id": "p1", "workspaceId": "w", "name": "P", "myRole": "owner", "stories": [
                ["id": "st1", "projectId": "p1", "name": "Story", "sortOrder": 0, "scenes": [
                    ["id": "sc2", "storyId": "st1", "name": "Två", "sortOrder": 1],
                    ["id": "sc1", "storyId": "st1", "name": "Ett", "sortOrder": 0]]]]]))
        case ("GET", let p) where p.hasPrefix("/api/scenes/"):
            let scene = String(p.dropFirst("/api/scenes/".count))
            let rows = shots.values.filter { $0["sceneId"] as? String == scene }
            return (200, json(["id": scene, "shots": rows]))
        case ("POST", let p) where p.hasPrefix("/api/scenes/") && p.hasSuffix("/shots"):
            nextId += 1
            let scene = p.split(separator: "/")[2]
            var row: [String: Any] = ["id": "new\(nextId)", "sceneId": String(scene), "name": body["name"]!, "status": "none",
                                      "sortOrder": body["sortOrder"] ?? 0, "clips": []]
            if let t = body["thumbnailUrl"] { row["thumbnailUrl"] = t }
            if let d = body["description"] { row["description"] = d }
            shots[row["id"] as! String] = row
            return (201, json(row))
        case ("POST", let p) where p.hasSuffix("/takes"):
            let shotId = String(p.split(separator: "/")[2])
            takes.append((shotId, body))
            return (201, json(["id": "t\(takes.count)", "shotId": shotId, "assetId": "a", "version": 1, "isSelected": true,
                               "asset": ["id": "a", "type": "image", "url": body["url"]!]]))
        case ("PATCH", let p) where p.hasPrefix("/api/shots/"):
            if failPatches { return (500, #"{"error":"boom"}"#) }
            let id = String(p.dropFirst("/api/shots/".count))
            patches.append((id, body))
            var row = shots[id]!
            for (k, v) in body { row[k] = v }
            shots[id] = row
            var bare = row; bare["takes"] = nil; bare["clips"] = nil
            return (200, json(bare))
        default:
            return (404, #"{"error":"not found"}"#)
        }
    }

    /// URLSession hands URLProtocol the body as a stream, not `httpBody`.
    static func bodyData(_ r: URLRequest) -> Data? {
        if let d = r.httpBody { return d }
        guard let stream = r.httpBodyStream else { return nil }
        stream.open(); defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    func seed(_ id: String, scene: String, order: Int, name: String? = nil, takes: [[String: Any]]? = nil) {
        var row: [String: Any] = ["id": id, "sceneId": scene, "name": name ?? id, "status": "in_progress", "sortOrder": order, "shotType": "wide"]
        if let takes { row["takes"] = takes }
        shots[id] = row
    }
}

@MainActor
@Suite struct ProjectStoreTests {
    func make(_ host: String, _ server: FakeShotServer) -> ProjectStore {
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        return ProjectStore(api: api, projectId: "p1")
    }

    @Test func loadsScenesInOrderWithSortedShots() async {
        let server = FakeShotServer()
        server.seed("b", scene: "sc1", order: 1); server.seed("a", scene: "sc1", order: 0); server.seed("c", scene: "sc2", order: 0)
        let store = make("ps-load", server)
        await store.load()
        #expect(store.lastError == nil)
        #expect(store.scenes.map(\.scene.name) == ["Ett", "Två"])
        #expect(store.selectedSceneId == "sc1")
        #expect(store.shots(in: "sc1").map(\.id) == ["a", "b"])
        #expect(store.shots(in: "sc1").first?.status == .inProgress && store.shots(in: "sc1").first?.shotType == .wide)
    }

    @Test func shotUpdatedEventKeepsTakes() async {
        let server = FakeShotServer()
        server.seed("a", scene: "sc1", order: 0, takes: [["id": "t", "shotId": "a", "assetId": "x", "version": 1, "isSelected": true]])
        let store = make("ps-event", server)
        await store.load()
        store.apply(.shotUpdated(Shot(id: "a", sceneId: "sc1", name: "Renamed")))
        #expect(store.shot("a")?.name == "Renamed")
        #expect(store.shot("a")?.takes?.count == 1)
        store.apply(.shotCreated(Shot(id: "z", sceneId: "other-project-scene", name: "x")))
        #expect(store.shot("z") == nil, "events for other projects are ignored")
    }

    @Test func failedUpdateReverts() async {
        let server = FakeShotServer()
        server.seed("a", scene: "sc1", order: 0)
        let store = make("ps-revert", server)
        await store.load()
        server.failPatches = true
        await store.update("a", ShotPatch(status: .approved))
        #expect(store.shot("a")?.status == .inProgress)
        #expect(store.lastError == "boom")
        server.failPatches = false
        await store.update("a", ShotPatch(status: .approved, duration: 4.5))
        #expect(store.shot("a")?.status == .approved && store.shot("a")?.duration == 4.5)
    }

    @Test func createsShotsFromCanvasNodesLeftToRight() async {
        let server = FakeShotServer()
        server.seed("a", scene: "sc1", order: 0)
        let store = make("ps-create", server)
        await store.load()
        let right = CanvasNode(id: "r", type: .image, x: 500, y: 0, width: 10, height: 10, data: ["url": "/uploads/r.png", "prompt": "höger"])
        let left = CanvasNode(id: "l", type: .image, x: 0, y: 0, width: 10, height: 10, data: ["url": "/uploads/l.mp4"])
        await store.createShots(from: [right, left], in: "sc1")
        let shots = store.shots(in: "sc1")
        #expect(shots.map(\.name) == ["a", "Shot 2", "Shot 3"])
        #expect(shots[2].description == "höger")
        #expect(server.takes.map { $0.1["url"] as? String } == ["/uploads/l.mp4", "/uploads/r.png"])
        #expect(server.takes[0].1["mimeType"] as? String == "video/mp4")
        #expect(shots[1].takes?.count == 1)
    }

    @Test func decodesShotEventFromServer() throws {
        let json = ##"{"type":"shot:updated","payload":{"shot":{"id":"s","sceneId":"sc","name":"N","description":null,"dialogue":null,"status":"needs_review","shotType":"close_up","cameraMovement":null,"thumbnailUrl":null,"duration":2.5,"sortOrder":3,"assigneeId":null,"dueDate":null,"priority":0,"createdAt":"2026-11-13T10:00:00.000Z","updatedAt":"2026-11-13T10:00:00.000Z"}},"timestamp":"2026-11-13T10:00:00.000Z"}"##
        guard case .shotUpdated(let shot)? = EventSocket.decode(Data(json.utf8)) else { Issue.record("not decoded"); return }
        #expect(shot.status == .needsReview && shot.shotType == .closeUp && shot.duration == 2.5)
        let unknown = ##"{"type":"shot:created","payload":{"shot":{"id":"s","sceneId":"sc","name":"N","status":"future_status","sortOrder":0}}}"##
        guard case .shotCreated(let s2)? = EventSocket.decode(Data(unknown.utf8)) else { Issue.record("unknown status should degrade"); return }
        #expect(s2.status == .none)
    }
}
