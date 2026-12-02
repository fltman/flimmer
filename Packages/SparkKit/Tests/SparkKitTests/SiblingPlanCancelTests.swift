import Foundation
import Testing
@testable import SparkKit

/// Pass 10, error C: Jämmer sent a plan and canceled its job 0.25 s later (`DELETE
/// /api/v1/jobs/{id}`). The job said `canceled` with an empty result, but 4 clips and 3 new
/// tracks (one of them empty) were left on the server, with no undo step. The plan's own
/// take-back ran inside the canceled task, where URLSession cancels every request before it is
/// sent, and the request under way when the cancel came (a track) was done by the server while
/// its answer was never read.
///
/// Here the plan runs through the real `APIClient` and `SiblingPlanServer` against a made-up
/// Flimmer server (`PlanStubServer`, a URLProtocol: the requests a plan sends, nothing else), and
/// a made-up Jämmer cancels it: before the first request, and right after the server has done
/// each request of the plan, before its answer is read. Every time, nothing is left (the same
/// tracks in the same order, the same clips, nothing muted, the track settings as before) and
/// the result says `rolledBack: true`, `nothingLeft: true`. Not a server test: the plan is
/// carried out by the app, the server only sees one ordinary request at a time.
@MainActor @Suite(.serialized) struct SiblingPlanCancelTests {
    let f = PlanFixture()

    /// Two takes (the linked one with its own offset in its shot), a new clip on a new track, a
    /// track setting: 8 requests (upload, offset, upload, track, upload, mute, mute, track).
    func plan() throws -> SiblingPlanResolved {
        try f.resolve(PlanFixture.params(dryRun: false, items: [
            .object(["kind": "take", "clipId": "clip-linked", "uploadId": "up_a", "position": ["clipRelativeOffset": 0.4]]),
            .object(["kind": "take", "clipId": "clip-free", "uploadId": "up_c"]),
            .object(["kind": "new", "uploadId": "up_b", "name": "Ny replik", "position": ["timelineOffset": 12]]),
        ], trackSettings: [["trackId": "t-musik", "volume": 0.7, "muted": true]]))
    }

    static let planRequests = 8

    /// A small file to send as each upload (the test removes it).
    func makeWAV() -> URL {
        let url = TestTemp.root.appendingPathComponent("sibling-plan-cancel-\(UUID().uuidString).wav")
        try? Data(repeating: 0, count: 64).write(to: url)
        return url
    }

    func editing(_ host: String) -> SiblingPlanServer {
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "a", refreshToken: "r")),
                            session: PlanStubServer.session)
        return SiblingPlanServer(api: api, projectId: "proj-1", keepsIds: true)
    }

    /// The plan, canceled as `cancel` says; what it threw.
    func run(_ server: PlanStubServer, host: String, cancelAfter: Int, wav: URL) async throws -> SiblingPlanRun.Stopped? {
        let resolved = try plan()
        let editing = editing(host)
        let file: @Sendable (String) async -> URL? = { _ in wav }
        let task = Task { try await SiblingPlanRun.apply(resolved, editing: editing, file: file) }
        if cancelAfter == 0 { task.cancel() } else { server.cancelAfter(cancelAfter) { task.cancel() } }
        switch await task.result {
        case .success: return nil
        case .failure(let error): return error as? SiblingPlanRun.Stopped
        }
    }

    @Test func aCancelAfterEveryStepOfThePlanLeavesNothing() async throws {
        let wav = makeWAV()
        defer { try? FileManager.default.removeItem(at: wav) }
        for k in 0...Self.planRequests {
            let host = "plan-cancel-\(k)"
            let server = PlanStubServer.install(host: host, fixture: f)
            let stopped = try await run(server, host: host, cancelAfter: k, wav: wav)
            guard let stopped else { Issue.record("cancel after \(k): the plan was not stopped"); continue }
            #expect(stopped.isCancel, "cancel after \(k): a cancel, \(stopped.cause)")
            #expect(server.done >= k, "cancel after \(k): the server had done \(server.done) requests")
            let s = server.state()
            #expect(s.trackOrder == ["t-dialog", "t-locked", "t-musik"], "cancel after \(k): the same tracks in the same order: \(s.trackOrder)")
            #expect(Set(s.clips.keys) == Set(f.clips.map(\.id)), "cancel after \(k): no new clip is left: \(s.clips.keys.sorted())")
            #expect(s.clips.values.allSatisfy { $0 == false }, "cancel after \(k): nothing is muted")
            #expect(s.musik == .init(volume: 0.9, muted: false), "cancel after \(k): the track is as it was")
            #expect(stopped.left.isEmpty, "cancel after \(k): nothing left to take back")
            let result = try plan().stoppedResultJSON(stopped.left, undoStep: false)
            #expect(result["rolledBack"] == true && result["nothingLeft"] == true, "cancel after \(k)")
            #expect(result["left"] == .object(["created": [], "createdTracks": [], "muted": [], "setTracks": []]), "cancel after \(k)")
            #expect(result["leftUndoStep"] == nil && result["mayHaveBeenCharged"] == nil, "cancel after \(k): nothing to undo, nothing paid")
        }
        // And without a cancel, the whole plan is there: 8 requests.
        let server = PlanStubServer.install(host: "plan-cancel-none", fixture: f)
        let applied = try await SiblingPlanRun.apply(try plan(), editing: editing("plan-cancel-none"), file: { _ in wav })
        #expect(server.done == Self.planRequests && applied.created.count == 3 && applied.createdTracks.count == 1)
    }

    /// What the server refuses to take back is left, named in the result, and one undo step
    /// ("Begärt av Jämmer") whose ⌘Z takes it away: never a clip or track without a step.
    @Test func whatCannotBeTakenBackIsNamedAndIsAnUndoStep() async throws {
        let wav = makeWAV()
        defer { try? FileManager.default.removeItem(at: wav) }
        let host = "plan-cancel-left"
        let server = PlanStubServer.install(host: host, fixture: f)
        // The new clip (the 5th request) cannot be deleted for now; the cancel comes right after it.
        server.refuseDeletes(true)
        let stopped = try #require(try await run(server, host: host, cancelAfter: 5, wav: wav))
        #expect(stopped.isCancel)
        let newClip = try #require(stopped.left.created.first?.clip.id)
        let newTrack = try #require(stopped.left.createdTracks.first)
        #expect(stopped.left.created.count == 3, "every clip made is left, the server refused each delete")
        #expect(stopped.left.createdTracks == [newTrack], "and the new track, which still has its clip")
        #expect(stopped.left.muted.isEmpty && stopped.left.previousTracks.isEmpty, "nothing was muted or set yet")
        let result = try plan().stoppedResultJSON(stopped.left, undoStep: true)
        #expect(result["rolledBack"] == true && result["nothingLeft"] == false && result["leftUndoStep"] == true)
        guard case .array(let leftClips)? = result["left"]?["created"] else { Issue.record("no left.created"); return }
        #expect(leftClips.compactMap { $0["clipId"]?.stringValue }.sorted() == stopped.left.created.map(\.clip.id).sorted())
        #expect(result["left"]?["createdTracks"] == .array([.string(newTrack)]))
        #expect(server.state().clips[newClip] != nil)

        let undo = UndoManager()
        let name = SiblingPlanUndoTests.name("Jämmer")
        let step = SiblingPlanLeftovers(left: stopped.left, editing: editing(host), name: name)
        step.register(on: undo)
        #expect(undo.canUndo && undo.undoActionName == name)
        // Still refused: ⌘Z takes nothing away, and the step is there for the next ⌘Z.
        undo.undo(); await step.settled()
        #expect(step.left.created.count == 3 && undo.canUndo && undo.undoActionName == name)
        server.refuseDeletes(false)
        undo.undo(); await step.settled()
        let s = server.state()
        #expect(s.trackOrder == ["t-dialog", "t-locked", "t-musik"] && Set(s.clips.keys) == Set(f.clips.map(\.id)), "⌘Z took the rest away")
        #expect(step.left.isEmpty && !undo.canUndo)
    }

    /// The job as the app runs it: `jobs.cancel` (`cancelWaiting`) waits for the take-back and
    /// answers `canceled` with the result that says nothing is left.
    @Test func theCanceledJobSaysNothingIsLeft() async throws {
        let wav = makeWAV()
        defer { try? FileManager.default.removeItem(at: wav) }
        let host = "plan-cancel-job"
        let server = PlanStubServer.install(host: host, fixture: f)
        let resolved = try plan()
        let editing = editing(host)
        let jobs = AgentJobRegistry()
        var runner: Task<Void, Never>?
        // The stub holds its answer to the plan's third request until the cancel has reached the
        // run, so the plan cannot finish first however the threads are scheduled (the merge
        // check once saw "finished (done) before it could be canceled").
        let held = DispatchSemaphore(value: 0)
        let job = jobs.start(kind: "siblingPlan", cancelAsync: {
            guard let runner else { return .notSupported("ended") }
            runner.cancel()
            held.signal()
            await runner.value
            return .cancelled
        })
        jobs.update(job.id, AgentJobUpdate(.running, progress: 0))
        let reached = AsyncStream<Void>.makeStream()
        server.cancelAfter(3) {
            reached.continuation.yield()
            _ = held.wait(timeout: .now() + 30)
        }
        runner = Task { @MainActor in
            do {
                let applied = try await SiblingPlanRun.apply(resolved, editing: editing, file: { _ in wav })
                jobs.update(job.id, AgentJobUpdate(.done, result: resolved.resultJSON(applied)))
            } catch {
                let left = (error as? SiblingPlanRun.Stopped)?.left ?? SiblingPlanApplied()
                jobs.update(job.id, AgentJobUpdate(.cancelled, result: resolved.stoppedResultJSON(left, undoStep: false)))
            }
        }
        for await _ in reached.stream { break }
        let answer = try await jobs.cancelWaiting(job.id)
        #expect(answer.status == .cancelled)
        #expect(answer.result?["rolledBack"] == true && answer.result?["nothingLeft"] == true)
        #expect(answer.json["result"]?["left"]?["created"] == .array([]))
        #expect(Set(server.state().clips.keys) == Set(f.clips.map(\.id)) && server.state().trackOrder.count == 3)
    }

    /// Collapsed takes: a take of a clip whose line is a take group (an older take its active
    /// one) is uploaded and then the group is written (2 requests). A cancel before the first
    /// and after each leaves the group exactly as it was: the older take active and heard, the
    /// original muted, no new clip.
    @Test func aCanceledPlanPutsTheTakeGroupBackAsItWas() async throws {
        let wav = makeWAV()
        defer { try? FileManager.default.removeItem(at: wav) }
        let g = SiblingPlanTakeGroupTests.groupedFixture()
        let resolved = try g.resolve(PlanFixture.params(dryRun: false, items: SiblingPlanTakeGroupTests.items))
        for k in 0...2 {
            let host = "plan-cancel-group-\(k)"
            let server = PlanStubServer.install(host: host, fixture: g)
            let start = server.groups()
            let editing = editing(host)
            let file: @Sendable (String) async -> URL? = { _ in wav }
            let task = Task { try await SiblingPlanRun.apply(resolved, editing: editing, file: file) }
            if k == 0 { task.cancel() } else { server.cancelAfter(k) { task.cancel() } }
            guard case .failure(let error) = await task.result, let stopped = error as? SiblingPlanRun.Stopped else {
                Issue.record("cancel after \(k): the plan was not stopped"); continue
            }
            #expect(stopped.isCancel && stopped.left.isEmpty, "cancel after \(k): nothing left")
            #expect(server.groups() == start, "cancel after \(k): the group as it was: \(server.groups())")
            let result = resolved.stoppedResultJSON(stopped.left, undoStep: false)
            #expect(result["rolledBack"] == true && result["nothingLeft"] == true, "cancel after \(k)")
        }
        // Without a cancel: the new take is the group's active one, the older one muted.
        let server = PlanStubServer.install(host: "plan-cancel-group-none", fixture: g)
        let applied = try await SiblingPlanRun.apply(resolved, editing: editing("plan-cancel-group-none"), file: { _ in wav })
        let made = try #require(applied.created.first?.clip.id)
        #expect(server.done == 2)
        #expect(server.groups()[made] == .init(id: made, group: "clip-free", active: true, muted: false))
        #expect(server.groups()["take-old"] == .init(id: "take-old", group: "clip-free", active: false, muted: true))
    }
}

/// A made-up Flimmer server for a plan: tracks in order, clips, and the requests a plan and its
/// take-back send. `cancelAfter` runs a closure once the server has done that many requests,
/// before the answer to the last one goes back.
final class PlanStubServer: URLProtocol, @unchecked Sendable {
    struct Track { var id: String; var name: String; var muted: Bool; var volume: Double }
    struct Clip { var id: String; var trackId: String?; var muted: Bool; var sourceTrackId: String?; var offset: Double
                  var group: String? = nil; var active = false }
    struct Musik: Equatable { var volume: Double; var muted: Bool }
    struct State { var trackOrder: [String]; var clips: [String: Bool]; var musik: Musik? }

    final class Server: @unchecked Sendable {
        let lock = NSLock()
        var tracks: [Track] = []
        var clips: [String: Clip] = [:]
        var done = 0
        var refuse = false
        var cancelAt: Int?
        var onCancel: (@Sendable () -> Void)?
        var made = 0
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [String: Server] = [:]

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlanStubServer.self]
        return URLSession(configuration: config)
    }()

    // The test's handle on one host's server (`install`); URLSession's own instances have none.
    private var owner: Server!
    convenience init(owner: Server) {
        self.init(request: URLRequest(url: URL(string: "http://owner")!), cachedResponse: nil, client: nil)
        self.owner = owner
    }

    static func install(host: String, fixture: PlanFixture) -> PlanStubServer {
        let s = Server()
        s.tracks = fixture.tracks.map { Track(id: $0.id, name: $0.name, muted: $0.muted, volume: $0.volume) }
        for c in fixture.clips {
            s.clips[c.id] = Clip(id: c.id, trackId: c.trackId, muted: c.muted == true, sourceTrackId: c.sourceTrackId, offset: c.timelineOffset,
                                 group: c.takeGroupId, active: c.takeActive == true)
        }
        lock.withLock { servers[host] = s }
        return PlanStubServer(owner: s)
    }

    var done: Int { owner.lock.withLock { owner.done } }
    func cancelAfter(_ n: Int, _ cancel: @escaping @Sendable () -> Void) { owner.lock.withLock { owner.cancelAt = n; owner.onCancel = cancel } }
    func refuseDeletes(_ on: Bool) { owner.lock.withLock { owner.refuse = on } }
    /// Each clip's take group, whether it is active, and its mute.
    func groups() -> [String: FakeTakeGroups.Row] {
        owner.lock.withLock { owner.clips.mapValues { FakeTakeGroups.Row(id: $0.id, group: $0.group, active: $0.active, muted: $0.muted) } }
    }
    func state() -> State {
        owner.lock.withLock {
            State(trackOrder: owner.tracks.map(\.id), clips: owner.clips.mapValues(\.muted),
                  musik: owner.tracks.first { $0.id == "t-musik" }.map { Musik(volume: $0.volume, muted: $0.muted) })
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let host = request.url?.host() ?? ""
        guard let s = Self.lock.withLock({ Self.servers[host] }) else { return answer(500, "{}") }
        let (status, body, cancel) = s.lock.withLock { () -> (Int, String, (@Sendable () -> Void)?) in
            let (status, body) = respond(request, s)
            if (200..<300).contains(status), request.httpMethod != "GET" { s.done += 1 }
            var cancel: (@Sendable () -> Void)?
            if let at = s.cancelAt, s.done == at { cancel = s.onCancel; s.cancelAt = nil }
            return (status, body, cancel)
        }
        // The server has done it; the cancel comes before its answer is read (pass 10).
        cancel?()
        answer(status, body)
    }

    private func answer(_ status: Int, _ body: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    static func json(_ object: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)! }
    static func trackJSON(_ t: Track, _ position: Int) -> [String: Any] {
        ["id": t.id, "projectId": "proj-1", "kind": "audio", "name": t.name, "position": position, "muted": t.muted, "locked": false, "volume": t.volume]
    }
    static func clipJSON(_ c: Clip) -> [String: Any] {
        var o: [String: Any] = ["id": c.id, "projectId": "proj-1", "url": "/uploads/audio/\(c.id).wav", "duration": 2, "timelineOffset": c.offset, "muted": c.muted]
        if let t = c.trackId { o["trackId"] = t }
        if let src = c.sourceTrackId { o["sourceTrackId"] = src }
        if let g = c.group { o["takeGroupId"] = g }
        o["takeActive"] = c.active
        return o
    }

    private func respond(_ r: URLRequest, _ s: Server) -> (Int, String) {
        let parts = (r.url?.path() ?? "").split(separator: "/").map(String.init)
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let body = FakeShotServer.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        switch (r.httpMethod ?? "GET", parts.count) {
        case ("POST", 4) where parts[3] == "timeline-tracks":
            s.made += 1
            let id = body["id"] as? String ?? "track-made-\(s.made)"
            if s.tracks.contains(where: { $0.id == id }) { return (409, #"{"error":{"code":"already_exists"}}"#) }
            s.tracks.append(Track(id: id, name: body["name"] as? String ?? "Ljud", muted: false, volume: 1))
            return (201, Self.json(["data": Self.trackJSON(s.tracks.last!, s.tracks.count - 1)]))
        case ("PATCH", 3) where parts[1] == "timeline-tracks":
            guard let i = s.tracks.firstIndex(where: { $0.id == parts[2] }) else { return (404, "{}") }
            if let v = body["volume"] as? Double { s.tracks[i].volume = v }
            if let m = body["muted"] as? Bool { s.tracks[i].muted = m }
            var at = i
            if let p = body["position"] as? Int {
                let t = s.tracks.remove(at: i)
                at = min(p, s.tracks.count)
                s.tracks.insert(t, at: at)
            }
            return (200, Self.json(["data": Self.trackJSON(s.tracks[at], at)]))
        case ("DELETE", 3) where parts[1] == "timeline-tracks":
            guard let i = s.tracks.firstIndex(where: { $0.id == parts[2] }) else { return (404, "{}") }
            if s.clips.values.contains(where: { $0.trackId == parts[2] }) { return (409, #"{"error":{"code":"track_has_clips"}}"#) }
            s.tracks.remove(at: i)
            return (200, "{}")
        case ("POST", 5) where parts[4] == "upload-wav":
            s.made += 1
            let id = query["id"] ?? "clip-made-\(s.made)"
            if s.clips[id] != nil { return (409, "{}") }
            let source = query["sourceTrackId"]
            let offset = query["timelineOffset"].flatMap(Double.init) ?? source.flatMap { s.clips[$0]?.offset } ?? 0
            let clip = Clip(id: id, trackId: query["trackId"], muted: false, sourceTrackId: source, offset: offset)
            s.clips[id] = clip
            return (201, Self.json(["data": Self.clipJSON(clip)]))
        case ("PATCH", 5) where parts[3] == "audio":
            guard s.clips[parts[4]] != nil else { return (404, "{}") }
            if let m = body["muted"] as? Bool { s.clips[parts[4]]?.muted = m }
            return (200, Self.json(["data": Self.clipJSON(s.clips[parts[4]]!)]))
        case ("PUT", 5) where parts[3] == "take-groups":
            guard let data = FakeShotServer.bodyData(r), let put = try? JSONDecoder().decode(TakeGroupBody.self, from: data) else { return (400, "{}") }
            let rows = s.clips.values.sorted { $0.id < $1.id }.map { FakeTakeGroups.Row(id: $0.id, group: $0.group, active: $0.active, muted: $0.muted) }
            do {
                let (answer, written) = try FakeTakeGroups.put(parts[4], put, rows: rows)
                for w in written { s.clips[w.id]?.group = w.group; s.clips[w.id]?.active = w.active; s.clips[w.id]?.muted = w.muted }
                let member = { (m: TakeGroupMember) -> [String: Any] in ["id": m.id, "muted": m.muted] }
                let before: [String: Any] = ["activeId": answer.before.activeId ?? NSNull(), "members": answer.before.members.map(member),
                                             "released": answer.before.released.map(member), "ifActiveId": answer.before.ifActiveId ?? NSNull()]
                return (200, Self.json(["data": ["group": ["id": parts[4], "activeId": put.activeId ?? NSNull(), "members": put.members.map(member)],
                                                 "before": before]]))
            } catch let APIError.server(status, _, answer) {
                return (status, Self.json(["error": "refused", "code": answer?.code ?? "x"]))
            } catch { return (500, "{}") }
        case ("DELETE", 5) where parts[3] == "audio":
            guard s.clips[parts[4]] != nil else { return (404, "{}") }
            if s.refuse { return (500, #"{"error":{"code":"internal_error","message":"refused"}}"#) }
            s.clips[parts[4]] = nil
            return (200, "{}")
        default:
            return (404, #"{"error":{"code":"not_found"}}"#)
        }
    }
}
