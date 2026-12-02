import Foundation
import CoreGraphics
import Testing
@testable import SparkKit

// MARK: - Reconnect backoff

@Suite struct ReconnectBackoffTests {
    @Test func growsExponentiallyUpToTheCap() {
        #expect(ReconnectBackoff.delay(attempt: 1, jitter: 1) == 1)
        #expect(ReconnectBackoff.delay(attempt: 2, jitter: 1) == 2)
        #expect(ReconnectBackoff.delay(attempt: 3, jitter: 1) == 4)
        #expect(ReconnectBackoff.delay(attempt: 6, jitter: 1) == 30)
        #expect(ReconnectBackoff.delay(attempt: 1000, jitter: 1) == 30)
    }

    @Test func jitterSpreadsTheUpperHalf() {
        #expect(ReconnectBackoff.delay(attempt: 3, jitter: 0) == 2)
        #expect(ReconnectBackoff.delay(attempt: 3, jitter: 0.5) == 3)
        // Out-of-range jitter is clamped; random delays stay inside [d/2, d].
        #expect(ReconnectBackoff.delay(attempt: 3, jitter: 7) == 4)
        var seen = Set<Double>()
        for _ in 0..<50 {
            let d = ReconnectBackoff.delay(attempt: 4)
            #expect(d >= 4 && d <= 8)
            seen.insert(d)
        }
        #expect(seen.count > 1)
    }
}

// MARK: - Comment events

private func comment(_ id: String, target: CommentTarget = .scene("s1"), parent: String? = nil, pin: CGPoint? = CGPoint(x: 1, y: 2),
                     resolved: Bool = false, at seconds: TimeInterval = 0, user: String? = "Alice", content: String = "Hej") -> CommentEntry {
    CommentEntry(id: id, targetType: target.type, targetId: target.id, userId: "u1", content: content,
                 pinX: parent == nil ? pin.map { Double($0.x) } : nil, pinY: parent == nil ? pin.map { Double($0.y) } : nil,
                 parentId: parent, resolved: resolved, createdAt: Date(timeIntervalSince1970: 1_700_000_000 + seconds),
                 user: user.map { .init(name: $0, email: nil, avatarUrl: nil) })
}

@Suite struct CommentEventTests {
    @Test func decodesTheServerFrames() throws {
        let created = Data(#"""
        {"type":"comment:created","payload":{"comment":{"id":"c1","targetType":"scene","targetId":"s1","userId":"u1","content":"Hej",
        "pinX":12.5,"pinY":-3,"parentId":null,"resolved":false,"resolvedById":null,"resolvedAt":null,
        "createdAt":"2026-01-02T03:04:05.000Z","updatedAt":"2026-01-02T03:04:05.000Z","user":{"name":"Alice","avatarUrl":null}},
        "projectId":"p1","workspaceId":"w1"},"timestamp":"2026-01-02T03:04:06.000Z"}
        """#.utf8)
        guard case .comment(.created(let c))? = EventSocket.decode(created) else { Issue.record("not decoded"); return }
        #expect(c.id == "c1" && c.pinX == 12.5 && c.pinY == -3 && c.user?.name == "Alice" && !c.resolved)

        let resolved = Data(#"""
        {"type":"comment:resolved","payload":{"comment":{"id":"c1","targetType":"asset","targetId":"a1","userId":"u1","content":"Hej",
        "pinX":null,"pinY":null,"parentId":"c0","resolved":true,"createdAt":"2026-01-02T03:04:05.000Z","user":null}}}
        """#.utf8)
        guard case .comment(let event)? = EventSocket.decode(resolved), case .resolved(let r) = event else { Issue.record("not decoded"); return }
        #expect(r.resolved && r.parentId == "c0" && r.user == nil)
        #expect(event.target == .asset("a1"))

        let deleted = Data(#"{"type":"comment:deleted","payload":{"id":"c1","targetType":"scene","targetId":"s1","parentId":null,"deletedIds":["c1","c2"]}}"#.utf8)
        guard case .comment(.deleted(let ids, let target))? = EventSocket.decode(deleted) else { Issue.record("not decoded"); return }
        #expect(ids == ["c1", "c2"] && target == .scene("s1"))

        // A malformed comment frame is reported as unknown instead of dropping the socket.
        guard case .other(let type)? = EventSocket.decode(Data(#"{"type":"comment:created","payload":{}}"#.utf8)) else { Issue.record("expected .other"); return }
        #expect(type == "comment:created")
    }

    @Test func createdPinsAndRepliesAreAddedOnce() {
        let targets: Set<CommentTarget> = [.scene("s1"), .asset("a1")]
        var pins = CommentPin.applying(.created(comment("old", at: 0)), to: [], targets: targets)
        pins = CommentPin.applying(.created(comment("new", target: .asset("a1"), at: 10)), to: pins, targets: targets)
        #expect(pins.map(\.id) == ["new", "old"])                       // newest first
        #expect(pins[0].target == .asset("a1"))
        pins = CommentPin.applying(.created(comment("new", target: .asset("a1"), at: 10)), to: pins, targets: targets)
        #expect(pins.count == 2)                                        // our own POST + the event

        pins = CommentPin.applying(.created(comment("r2", parent: "old", at: 30)), to: pins, targets: targets)
        pins = CommentPin.applying(.created(comment("r1", parent: "old", at: 20)), to: pins, targets: targets)
        pins = CommentPin.applying(.created(comment("r1", parent: "old", at: 20)), to: pins, targets: targets)
        #expect(pins[1].thread.replies.map(\.id) == ["r1", "r2"])       // oldest first, no duplicate
        #expect(pins[1].count == 3)
    }

    @Test func ignoresOtherTargetsUnpinnedCommentsAndUnknownThreads() {
        let targets: Set<CommentTarget> = [.scene("s1")]
        var pins = CommentPin.applying(.created(comment("elsewhere", target: .scene("s2"))), to: [], targets: targets)
        pins = CommentPin.applying(.created(comment("nopin", pin: nil)), to: pins, targets: targets)
        pins = CommentPin.applying(.created(comment("orphan", parent: "missing")), to: pins, targets: targets)
        #expect(pins.isEmpty)
    }

    @Test func updatesResolvesAndDeletes() {
        let targets: Set<CommentTarget> = [.scene("s1")]
        var pins = [CommentPin(target: .scene("s1"), thread: CommentThread(root: comment("c1"), replies: [comment("r1", parent: "c1", at: 5)])),
                    CommentPin(target: .scene("s1"), thread: CommentThread(root: comment("c2", at: -5), replies: []))]

        // Events without the author keep the one we already show.
        pins = CommentPin.applying(.resolved(comment("c1", resolved: true, user: nil)), to: pins, targets: targets)
        #expect(pins[0].resolved && pins[0].thread.root.user?.name == "Alice")
        pins = CommentPin.applying(.resolved(comment("c1", resolved: false, user: nil)), to: pins, targets: targets)
        #expect(!pins[0].resolved)

        pins = CommentPin.applying(.updated(comment("r1", parent: "c1", at: 5, content: "Ändrad")), to: pins, targets: targets)
        #expect(pins[0].thread.replies[0].content == "Ändrad")

        pins = CommentPin.applying(.deleted(ids: ["r1"], target: .scene("s1")), to: pins, targets: targets)
        #expect(pins[0].thread.replies.isEmpty && pins.count == 2)
        pins = CommentPin.applying(.deleted(ids: ["c1", "r1"], target: .scene("s1")), to: pins, targets: targets)
        #expect(pins.map(\.id) == ["c2"])
    }
}

// MARK: - Offline cache

private func temporaryDirectory() -> URL {
    TestTemp.root.appendingPathComponent("spark-offline-\(UUID().uuidString)", isDirectory: true)
}

private func project(_ id: String, workspace: String = "w1") -> Project {
    Project(id: id, workspaceId: workspace, name: "Projekt \(id)", description: nil, thumbnailUrl: nil, createdById: "u1",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000), updatedAt: Date(timeIntervalSince1970: 1_700_000_100), myRole: .editor)
}

@Suite struct OfflineCacheTests {
    @Test func roundTripsProjectsStructureAndCanvas() async throws {
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = OfflineCache(directory: dir)
        let saved = Date(timeIntervalSince1970: 1_800_000_000)

        #expect(await cache.load([Project].self, for: .projects(workspaceId: "w1")) == nil)
        #expect(await cache.save([project("p1"), project("p2")], for: .projects(workspaceId: "w1"), now: saved))
        let projects = try #require(await cache.load([Project].self, for: .projects(workspaceId: "w1")))
        #expect(projects.value.map(\.id) == ["p1", "p2"] && projects.value[0].myRole == .editor)
        #expect(projects.savedAt == saved)
        #expect(await cache.load([Project].self, for: .projects(workspaceId: "w2")) == nil)

        let detail = ProjectDetail(id: "p1", workspaceId: "w1", name: "P", description: nil, myRole: .owner,
                                   stories: [Story(id: "st", projectId: "p1", name: "Story", description: nil, sortOrder: 0,
                                                   scenes: [ProjectScene(id: "sc", storyId: "st", name: "Scen 1", description: nil, sortOrder: 0)])])
        let structure = CachedProjectStructure(project: detail, shotsByScene: ["sc": [Shot(id: "sh", sceneId: "sc", name: "1A", sortOrder: 2)]])
        #expect(await cache.save(structure, for: .structure(projectId: "p1")))
        #expect(await cache.load(CachedProjectStructure.self, for: .structure(projectId: "p1"))?.value == structure)

        let nodes = [CanvasNode(id: "n1", type: .image, x: 1, y: 2, width: 300, height: 200, data: ["url": "/uploads/a.png", "custom": .object(["k": 1])])]
        #expect(await cache.save(nodes, for: .canvas(projectId: "p1")))
        #expect(await cache.load([CanvasNode].self, for: .canvas(projectId: "p1"))?.value == nodes)
        // Structure and canvas of the same project are separate entries.
        #expect(await cache.load([CanvasNode].self, for: .structure(projectId: "p1")) == nil)

        await cache.remove(.canvas(projectId: "p1"))
        #expect(await cache.load([CanvasNode].self, for: .canvas(projectId: "p1")) == nil)
        await cache.removeAll()
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func eachServerAndUserHasItsOwnFolder() async {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let server = URL(string: "https://spark.example.com:3001")!
        let alice = OfflineCache(server: server, userId: "alice", root: root)
        let bob = OfflineCache(server: server, userId: "bob", root: root)
        let other = OfflineCache(server: URL(string: "https://other.example.com:3001")!, userId: "alice", root: root)
        #expect(Set([alice.directory, bob.directory, other.directory]).count == 3)
        // Same server written differently is the same cache; the path reveals neither host nor user.
        #expect(OfflineCache(server: URL(string: "HTTPS://Spark.Example.com:3001/api")!, userId: "alice", root: root).directory == alice.directory)
        #expect(!alice.directory.path.contains("alice") && !alice.directory.path.contains("example"))

        await alice.save([project("p1")], for: .projects(workspaceId: "w1"))
        #expect(await bob.load([Project].self, for: .projects(workspaceId: "w1")) == nil)
        #expect(await other.load([Project].self, for: .projects(workspaceId: "w1")) == nil)
        #expect(await alice.load([Project].self, for: .projects(workspaceId: "w1"))?.value.count == 1)
    }

    @Test func sizeIsCappedAndOversizedEntriesAreSkipped() async throws {
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = OfflineCache(directory: dir, limits: .init(maxEntryBytes: 4_000, maxTotalBytes: 9_000))
        let big = [CanvasNode(id: "n", type: .stickyNote, x: 0, y: 0, width: 1, height: 1, data: ["text": .string(String(repeating: "x", count: 3_000))])]

        let huge = [CanvasNode(id: "n", type: .stickyNote, x: 0, y: 0, width: 1, height: 1, data: ["text": .string(String(repeating: "x", count: 5_000))])]
        #expect(await cache.save(huge, for: .canvas(projectId: "huge")) == false)
        #expect(await cache.load([CanvasNode].self, for: .canvas(projectId: "huge")) == nil)

        for (i, id) in ["a", "b", "c", "d"].enumerated() {
            #expect(await cache.save(big, for: .canvas(projectId: id)))
            // Distinct modification dates so "oldest" is well defined.
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 + Double(i))],
                                                  ofItemAtPath: dir.appendingPathComponent("canvas-\(id).json").path)
        }
        #expect(await cache.save(big, for: .canvas(projectId: "e")))
        #expect(await cache.totalBytes() <= 9_000)
        #expect(await cache.load([CanvasNode].self, for: .canvas(projectId: "a")) == nil)      // oldest evicted
        #expect(await cache.load([CanvasNode].self, for: .canvas(projectId: "e")) != nil)      // the new one stays
        #expect(await cache.load([CanvasNode].self, for: .canvas(projectId: "d")) != nil)
    }

    @Test func unreadableFilesAndOddIdsAreHandled() async throws {
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = OfflineCache(directory: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("projects-w1.json")
        try Data("not json".utf8).write(to: file)
        #expect(await cache.load([Project].self, for: .projects(workspaceId: "w1")) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))                             // dropped

        // Ids never escape the cache folder.
        #expect(await cache.save([project("p")], for: .projects(workspaceId: "../../etc/passwd")))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.count == 1 && names[0].hasPrefix("projects-h") && !names[0].contains("..") && !names[0].contains("/"))
        #expect(await cache.load([Project].self, for: .projects(workspaceId: "../../etc/passwd"))?.value.count == 1)
    }
}

@Suite struct OfflineFallbackTests {
    let tokens = AuthTokens(accessToken: "secret-access-token", refreshToken: "secret-refresh-token")

    @Test func unreachableServerFallsBackToTheLastAnswer() async throws {
        let host = "offline-fallback"
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = OfflineCache(directory: dir)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(tokens), session: StubProtocol.session)
        let key = OfflineCache.Key.projects(workspaceId: "w1")
        let body = #"{"data":[{"id":"p1","workspaceId":"w1","name":"Film","createdById":"u1","createdAt":"2026-01-01T00:00:00.000Z","updatedAt":"2026-01-02T00:00:00.000Z","myRole":"owner"}]}"#

        // Nothing cached yet: the error is passed on.
        StubProtocol.setHandler({ _ in (503, #"{"error":"down"}"#) }, host: host)
        await #expect(throws: APIError.self) { _ = try await api.cached(key, in: cache) { try await api.projects(in: "w1") } }

        StubProtocol.setHandler({ _ in (200, body) }, host: host)
        let fresh = try await api.cached(key, in: cache) { try await api.projects(in: "w1") }
        #expect(!fresh.isOffline && fresh.savedAt == nil && fresh.value.map(\.id) == ["p1"])

        StubProtocol.setHandler({ _ in (503, #"{"error":"down"}"#) }, host: host)
        let offline = try await api.cached(key, in: cache) { try await api.projects(in: "w1") }
        #expect(offline.isOffline && offline.savedAt != nil && offline.value.map(\.name) == ["Film"])

        // "The server said no" is not "unreachable": no stale data after losing access.
        StubProtocol.setHandler({ _ in (403, #"{"error":"Forbidden"}"#) }, host: host)
        await #expect(throws: APIError.server(status: 403, message: "Forbidden")) {
            _ = try await api.cached(key, in: cache) { try await api.projects(in: "w1") }
        }

        // Tokens never reach the cache folder.
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) {
            let text = try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
            #expect(!text.contains("secret-access-token") && !text.contains("secret-refresh-token") && !text.lowercased().contains("apikey"))
        }
    }

    @Test(.swedish) func classifiesErrors() {
        #expect(OfflineState.isUnreachable(APIError.transport("offline")))
        #expect(OfflineState.isUnreachable(APIError.server(status: 502, message: "")))
        #expect(OfflineState.isUnreachable(URLError(.notConnectedToInternet)))
        #expect(!OfflineState.isUnreachable(APIError.server(status: 500, message: "")))
        #expect(!OfflineState.isUnreachable(APIError.server(status: 404, message: "")))
        #expect(!OfflineState.isUnreachable(APIError.unauthorized))
        #expect(!OfflineState.isUnreachable(APIError.decoding("x")))
        #expect(OfflineState.notice == "Offline – visar senast sparade läge")
    }

    @Test func withoutAUserNothingIsCached() async throws {
        let host = "offline-nouser"
        StubProtocol.setHandler({ _ in (200, #"{"data":[]}"#) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(tokens), session: StubProtocol.session)
        #expect(api.offlineCache(userId: nil) == nil && api.offlineCache(userId: "") == nil)
        let result = try await api.projectsOrCached(in: "w1", userId: nil)
        #expect(!result.isOffline && result.value.isEmpty)
    }

    @Test func aRefreshThatCannotReachTheServerKeepsTheSession() async {
        let host = "offline-refresh"
        let store = MemoryTokenStore(tokens)
        StubProtocol.setHandler({ request in
            request.url!.path == "/api/auth/refresh" ? (503, #"{"error":"restarting"}"#) : (401, #"{"error":"expired"}"#)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: store, session: StubProtocol.session)
        await #expect(throws: APIError.server(status: 503, message: "restarting")) { _ = try await api.workspaces() }
        #expect(store.load() == tokens)             // still logged in

        // A refresh the server rejects still ends the session.
        StubProtocol.setHandler({ _ in (401, #"{"error":"nope"}"#) }, host: host)
        await #expect(throws: APIError.unauthorized) { _ = try await api.workspaces() }
        #expect(store.load() == nil)
    }
}

// MARK: - Structure snapshot

@MainActor
@Suite struct ProjectStoreOfflineTests {
    @Test func restoresACachedStructureWhenTheServerIsDown() async {
        let host = "offline-store"
        StubProtocol.setHandler({ _ in (503, #"{"error":"down"}"#) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let store = ProjectStore(api: api, projectId: "p1")
        await store.load()
        #expect(store.lastError != nil && store.lastLoadUnreachable && store.snapshot == nil)

        let detail = ProjectDetail(id: "p1", workspaceId: "w1", name: "P", description: nil, myRole: .owner,
                                   stories: [Story(id: "st", projectId: "p1", name: "Story", description: nil, sortOrder: 0,
                                                   scenes: [ProjectScene(id: "sc", storyId: "st", name: "Scen 1", description: nil, sortOrder: 0)])])
        let snapshot = CachedProjectStructure(project: detail, shotsByScene: [
            "sc": [Shot(id: "b", sceneId: "sc", name: "B", sortOrder: 2), Shot(id: "a", sceneId: "sc", name: "A", sortOrder: 1)],
        ])
        store.restore(snapshot)
        #expect(store.scenes.map(\.id) == ["sc"] && store.selectedSceneId == "sc")
        #expect(store.shots(in: "sc").map(\.id) == ["a", "b"])
        #expect(store.snapshot?.project == detail)

        // A refusal is not "unreachable".
        StubProtocol.setHandler({ _ in (403, #"{"error":"Forbidden"}"#) }, host: host)
        await store.load()
        #expect(store.lastError != nil && !store.lastLoadUnreachable)
    }
}

// MARK: - Light script list

@Suite struct ScriptSummaryTests {
    @Test func theScriptListAsksForSummaries() async throws {
        let host = "script-summary"
        StubProtocol.setHandler({ request in
            guard request.url!.path == "/api/projects/p1/scripts", request.url!.query() == "fields=summary" else { return (400, #"{"error":"full list requested"}"#) }
            return (200, #"{"data":[{"id":"s1","projectId":"p1","storyId":null,"name":"Manus","format":"fountain","contentSize":120034,"screenplayJsonSize":88000,"createdAt":"2026-01-01T00:00:00.000Z","updatedAt":"2026-01-02T00:00:00.000Z"}]}"#)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let scripts = try await api.scripts(projectId: "p1")
        #expect(scripts.map(\.name) == ["Manus"])
        #expect(scripts[0].format == "fountain" && scripts[0].contentSize == 120_034 && scripts[0].storyId == nil)
    }
}

// MARK: - Jobs that survive a restart

@MainActor
@Suite struct JobReattachTests {
    func make(host: String, nodes: [CanvasNode] = [], handler: @escaping StubProtocol.Handler = { _ in (404, #"{"error":"nope"}"#) })
        -> (GenerationCoordinator, CanvasModel) {
        StubProtocol.setHandler(handler, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let canvas = CanvasModel(nodes: nodes)
        return (GenerationCoordinator(api: api, canvas: canvas, events: nil, projectId: "p1"), canvas)
    }

    func image(_ id: String, url: String) -> CanvasNode {
        CanvasNode(id: id, type: .image, x: 0, y: 0, width: 300, height: 200, data: ["url": .string(url), "thumbnailUrl": "/t.webp"])
    }

    @Test func decodesTheJobList() throws {
        let json = #"""
        {"data":[{"id":"upscale-1","kind":"upscale","workspaceId":"w","projectId":"p1","userId":"u","status":"processing","progress":40,
        "resultUrl":null,"error":null,"metadata":{"imageUrl":"http://h/uploads/a.png","scale":4,"nodeId":"n1"},
        "createdAt":"2026-01-02T03:04:05.000Z","updatedAt":"2026-01-02T03:04:05.000Z","completedAt":null},
        {"id":"g1","kind":"video","status":"processing","progress":null,"metadata":{"prompt":"en katt","width":1280,"height":720},"createdAt":"2026-01-02T03:04:05.000Z"}]}
        """#
        struct Envelope: Decodable { let data: [ServerJob] }
        let jobs = try APIClient.decoder.decode(Envelope.self, from: Data(json.utf8)).data
        #expect(jobs[0].isRunning && jobs[0].nodeId == "n1" && jobs[0].scale == 4 && jobs[0].sourceImageUrl == "http://h/uploads/a.png")
        #expect(jobs[1].kind == "video" && jobs[1].prompt == "en katt" && jobs[1].requestedSize?.width == 1280)
    }

    @Test(.swedish) func runningJobsGetARowAndAreNotDuplicated() {
        let (coordinator, canvas) = make(host: "reattach-running", nodes: [image("n1", url: "/uploads/a.png")])
        let started = Date(timeIntervalSinceNow: -120)
        let remote = [
            ServerJob(id: "upscale-1", kind: "upscale", status: "processing", progress: 40,
                      metadata: .object(["imageUrl": "http://h/uploads/a.png", "scale": 4, "nodeId": "n1"]), createdAt: started),
            ServerJob(id: "g1", kind: "image", status: "processing", metadata: .object(["prompt": "en katt", "width": 1024, "height": 512]), createdAt: started),
            ServerJob(id: "w1", kind: "world3d", status: "processing"),
        ]
        coordinator.apply(serverJobs: remote)
        coordinator.apply(serverJobs: remote)                           // a second reconnect
        #expect(coordinator.jobs.count == 2 && coordinator.activeCount == 2)
        let upscale = coordinator.jobs.first { $0.generationId == "upscale-1" }
        #expect(upscale?.kind == .upscale && upscale?.targetNodeId == "n1" && upscale?.prompt == "Skala upp 4×")
        #expect(upscale?.status == .processing(progress: 0.4, message: nil) && upscale?.startedAt == started)
        let generation = coordinator.jobs.first { $0.generationId == "g1" }
        #expect(generation?.kind == .image && generation?.prompt == "en katt" && generation?.requestedSize == CGSize(width: 1024, height: 512))

        // The re-attached upscale completes through the normal event.
        coordinator.handle(.upscaleCompleted(jobId: "upscale-1", url: "/uploads/generated/upscale-x.png", width: 4, height: 4, originalUrl: nil))
        #expect(canvas.nodesByID["n1"]?.url == "/uploads/generated/upscale-x.png")
        #expect(canvas.nodesByID["n1"]?.data["upscaledFrom"] == "/uploads/a.png" && canvas.nodesByID["n1"]?.thumbnailUrl == nil)
        #expect(coordinator.activeCount == 1)

        // …and the re-attached generation places its result like one started here.
        coordinator.handle(.generationCompleted(.init(generationId: "g1", images: [.init(url: "/uploads/generated/g1.png", width: 1024, height: 512, seed: nil)])))
        #expect(canvas.nodesByID["gen-g1-0"]?.url == "/uploads/generated/g1.png")
        #expect(coordinator.activeCount == 0)
    }

    @Test func outcomesMissedWhileDisconnectedAreApplied() {
        let (coordinator, canvas) = make(host: "reattach-missed", nodes: [image("n1", url: "/uploads/a.png"), image("n2", url: "/uploads/b.png")])
        coordinator.apply(serverJobs: [
            ServerJob(id: "u1", kind: "upscale", status: "processing", metadata: .object(["nodeId": "n1", "scale": 2])),
            ServerJob(id: "u2", kind: "upscale", status: "processing", metadata: .object(["nodeId": "n2", "scale": 2])),
        ])
        // The server restarted: u1 was resumed and finished, u2 could not be recovered.
        coordinator.apply(serverJobs: [
            ServerJob(id: "u1", kind: "upscale", status: "completed", resultUrl: "/uploads/generated/u1.png", metadata: .object(["nodeId": "n1"])),
            ServerJob(id: "u2", kind: "upscale", status: "failed", error: "The server restarted before the job reached the provider. Please start it again."),
        ])
        #expect(canvas.nodesByID["n1"]?.url == "/uploads/generated/u1.png")
        #expect(canvas.nodesByID["n2"]?.url == "/uploads/b.png")
        #expect(coordinator.jobs.first { $0.generationId == "u1" }?.status == .completed)
        #expect(coordinator.jobs.first { $0.generationId == "u2" }?.status == .failed("The server restarted before the job reached the provider. Please start it again."))
        #expect(coordinator.activeCount == 0)
    }

    @Test func anUpscaleThatFinishedWhileTheAppWasClosedIsAppliedOnce() {
        let (coordinator, canvas) = make(host: "reattach-closed", nodes: [image("n1", url: "/uploads/a.png"), image("n2", url: "/uploads/edited.png")])
        let finished = [
            ServerJob(id: "u1", kind: "upscale", status: "completed", resultUrl: "/uploads/generated/u1.png",
                      metadata: .object(["nodeId": "n1", "imageUrl": "http://reattach-closed/uploads/a.png"])),
            // The node shows something else now: leave it alone.
            ServerJob(id: "u2", kind: "upscale", status: "completed", resultUrl: "/uploads/generated/u2.png",
                      metadata: .object(["nodeId": "n2", "imageUrl": "http://reattach-closed/uploads/b.png"])),
            ServerJob(id: "u3", kind: "upscale", status: "failed", error: "x", metadata: .object(["nodeId": "n1"])),
        ]
        coordinator.apply(serverJobs: finished)
        #expect(canvas.nodesByID["n1"]?.url == "/uploads/generated/u1.png")
        #expect(canvas.nodesByID["n1"]?.data["upscaledFrom"] == "/uploads/a.png")
        #expect(canvas.nodesByID["n2"]?.url == "/uploads/edited.png")
        #expect(coordinator.jobs.isEmpty)                               // nothing to show in the strip

        coordinator.apply(serverJobs: finished)                         // next reconnect: no second swap
        #expect(canvas.nodesByID["n1"]?.data["upscaledFrom"] == "/uploads/a.png")
    }

    @Test func reattachAsksTheServerForRecentJobsOfTheProject() async {
        let (coordinator, _) = make(host: "reattach-fetch") { request in
            guard request.url!.path == "/api/projects/p1/jobs", request.url!.query() == "recent=900" else { return (404, #"{"error":"nope"}"#) }
            return (200, #"{"data":[{"id":"upscale-9","kind":"upscale","status":"processing","progress":null,"metadata":{"nodeId":"n1","scale":2},"createdAt":"2026-01-02T03:04:05.000Z"}]}"#)
        }
        await coordinator.reattachJobs()
        #expect(coordinator.jobs.map(\.generationId) == ["upscale-9"])
    }
}

// MARK: - Live (free endpoints only)

/// Runs against a real server when SPARK_LIVE_URL (and SPARK_LIVE_EMAIL/PASSWORD) are set.
/// Only creates a project, a scene, a script and comments — nothing that costs money.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveRobustnessTests {
    @Test func commentEventsScriptSummariesJobsAndTheOfflineCache() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        let user = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Robustness live \(Int(Date.now.timeIntervalSince1970))")
        let story = try await api.createStory(projectId: project.id, name: "S")
        let scene = try await api.createScene(storyId: story.id, name: "Sc")

        // Comment events arrive over the real socket and update pins.
        let socket = EventSocket(api: api, workspaceId: workspace.id)
        let stream = socket.subscribe()
        socket.start()
        defer { socket.stop() }
        let collector = Task { () -> [CommentEvent] in
            var seen: [CommentEvent] = []
            for await event in stream {
                if case .comment(let c) = event { seen.append(c) }
                if case .comment(.deleted) = event { break }
            }
            return seen
        }
        try await Task.sleep(for: .milliseconds(800))       // connect + subscribe
        let target = CommentTarget.scene(scene.id)
        let root = try await api.addPinnedComment(target: target, content: "Live pin", pinX: 10, pinY: 20, workspaceId: workspace.id)
        _ = try await api.addPinnedComment(target: target, content: "Svar", pinX: nil, pinY: nil, parentId: root.id, workspaceId: workspace.id)
        try await api.resolveComment(root.id)
        try await api.deleteComment(root.id)
        let timeout = Task { try await Task.sleep(for: .seconds(8)); socket.stop() }
        let events = await collector.value
        timeout.cancel()

        var pins: [CommentPin] = []
        var afterResolve: [CommentPin] = []
        for event in events {
            pins = CommentPin.applying(event, to: pins, targets: [target])
            if case .resolved = event { afterResolve = pins }
        }
        #expect(events.count == 4)
        #expect(afterResolve.count == 1 && afterResolve.first?.count == 2 && afterResolve.first?.resolved == true)
        #expect(afterResolve.first?.position == CGPoint(x: 10, y: 20))
        #expect(pins.isEmpty)                                 // the delete removed the thread

        // The script list is the light one; the full rows are still available.
        let script = try await api.createScript(projectId: project.id, name: "Manus")
        let summaries = try await api.scripts(projectId: project.id)
        #expect(summaries.map(\.id) == [script.id] && summaries[0].contentSize == 0 && summaries[0].format == "plain")
        #expect(try await api.scriptDocuments(projectId: project.id).map(\.id) == [script.id])

        // No jobs are running for a fresh project (and the route exists).
        #expect(try await api.jobs(projectId: project.id, recentSeconds: 900).isEmpty)

        // The project list is remembered for this server + user.
        let cacheRoot = TestTemp.root.appendingPathComponent("spark-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cacheRoot) }
        let cache = OfflineCache(server: api.baseURL, userId: user.id, root: cacheRoot)
        let listed = try await api.cached(.projects(workspaceId: workspace.id), in: cache) { try await api.projects(in: workspace.id) }
        #expect(!listed.isOffline && listed.value.contains { $0.id == project.id })
        #expect(await cache.load([Project].self, for: .projects(workspaceId: workspace.id))?.value.contains { $0.id == project.id } == true)
    }
}

/// Slow (about a minute): a healthy, silent socket must survive its keep-alive pings.
/// Runs when SPARK_LIVE_SOAK is set together with the SPARK_LIVE_* variables.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil
                && ProcessInfo.processInfo.environment["SPARK_LIVE_SOAK"] != nil))
struct LiveSocketSoakTests {
    @Test func aQuietSocketStaysConnectedAcrossPings() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let socket = EventSocket(api: api, workspaceId: workspace.id)
        let stream = socket.subscribe()
        socket.start()
        let collector = Task { () -> [Bool] in
            var states: [Bool] = []
            for await event in stream { if case .connectionChanged(let c) = event { states.append(c) } }
            return states
        }
        try await Task.sleep(for: .seconds(EventSocket.pingInterval * 2 + 8))    // two pings
        socket.stop()
        let states = await collector.value
        #expect(states.filter { $0 }.count == 1)                 // connected once…
        #expect(states.last == true)                             // …and never dropped
    }
}

// MARK: - Canvas edits made while disconnected

private final class RecordingSync: CanvasSync, @unchecked Sendable {
    let events: AsyncStream<CanvasSyncEvent>
    private let continuation: AsyncStream<CanvasSyncEvent>.Continuation
    private let lock = NSLock()
    private var _upserts: [[CanvasNode]] = []
    private var _removals: [[String]] = []
    var upserts: [[CanvasNode]] { lock.withLock { _upserts } }
    var removals: [[String]] { lock.withLock { _removals } }

    init() { (events, continuation) = AsyncStream.makeStream() }
    func connect() async throws {}
    func disconnect() async { continuation.finish() }
    func upsert(_ nodes: [CanvasNode]) async { lock.withLock { _upserts.append(nodes) } }
    func remove(_ ids: [String]) async { lock.withLock { _removals.append(ids) } }
    func updatePresence(cursor: CGPoint?, selection: [String], canvasId: String?) async {}
}

@MainActor
@Suite struct CanvasReconnectTests {
    func note(_ id: String, _ text: String) -> CanvasNode {
        CanvasNode(id: id, type: .stickyNote, x: 0, y: 0, width: 100, height: 100, zIndex: 1, data: ["text": .string(text)])
    }

    @Test func editsMadeWhileDisconnectedSurviveTheReconnectSnapshot() async throws {
        let sync = RecordingSync()
        let canvas = CanvasModel(nodes: [], sync: sync)
        canvas.apply(.connectionChanged(isConnected: true))
        canvas.apply(.snapshot([note("a", "A"), note("b", "B"), note("c", "C")]))

        canvas.apply(.connectionChanged(isConnected: false))
        canvas.update("a") { $0.data["text"] = "A (offline)" }
        canvas.remove(["b"])
        canvas.add(note("d", "D"))

        // Someone else changed "c" and still has the old "a" and "b".
        canvas.apply(.snapshot([note("a", "A"), note("b", "B"), note("c", "C (remote)")]))
        canvas.apply(.connectionChanged(isConnected: true))
        #expect(canvas.nodesByID["a"]?.text == "A (offline)")
        #expect(canvas.nodesByID["b"] == nil)
        #expect(canvas.nodesByID["c"]?.text == "C (remote)")
        #expect(canvas.nodesByID["d"]?.text == "D")

        // The kept edits are sent again now that the connection is back.
        for _ in 0..<100 where !(sync.upserts.contains { Set($0.map(\.id)) == ["a", "d"] } && sync.removals.contains(["b"])) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(sync.upserts.contains { Set($0.map(\.id)) == ["a", "d"] })
        #expect(sync.removals.contains(["b"]))

        // Once delivered they are ordinary state: a later snapshot wins as usual.
        canvas.apply(.snapshot([note("a", "A (newer remote)"), note("c", "C (remote)"), note("d", "D")]))
        #expect(canvas.nodesByID["a"]?.text == "A (newer remote)")
    }

    @Test func editsWhileConnectedAreNotReplayed() {
        let sync = RecordingSync()
        let canvas = CanvasModel(nodes: [], sync: sync)
        canvas.apply(.connectionChanged(isConnected: true))
        canvas.apply(.snapshot([note("a", "A")]))
        canvas.update("a") { $0.data["text"] = "A (sent live)" }
        canvas.apply(.connectionChanged(isConnected: false))
        // The doc moved on while we were away; our delivered edit must not come back.
        canvas.apply(.snapshot([note("a", "A (remote)")]))
        #expect(canvas.nodesByID["a"]?.text == "A (remote)")
    }
}
