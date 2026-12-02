import Foundation
import Testing
@testable import SparkKit

/// Linked audio when shots move (locked tracks, the unlock offer, undo restoring tracks),
/// empty scenes as drop targets, and the scene row's placeholders.
@Suite(.swedish) struct LinkedAudioTests {
    private func shot(_ id: String, _ scene: String, _ d: Double, _ order: Int) -> Shot {
        Shot(id: id, sceneId: scene, name: id, duration: d, sortOrder: order)
    }

    @Test func lockedTracksHoldingAMovingShotsAudio() {
        let lanes = [TimelineTrack(id: "T2", name: "Musik", position: 1, locked: true),
                     TimelineTrack(id: "T1", name: "Dialog", position: 0, locked: true),
                     TimelineTrack(id: "T3", name: "Ljud 3", position: 2)]
        let clips = [AudioTrack(id: "a", duration: 1, linkedShotId: "s1", trackId: "T2"),
                     AudioTrack(id: "b", duration: 1, linkedShotId: "s1", trackId: "T3"),
                     AudioTrack(id: "c", duration: 1, linkedShotId: "s2", trackId: "T1"),
                     AudioTrack(id: "d", duration: 1, timelineOffset: 0, trackId: "T1")]
        #expect(LinkedAudio.lockedTracks(for: ["s1"], clips: clips, tracks: lanes).map(\.id) == ["T2"])
        #expect(LinkedAudio.lockedTracks(for: ["s1", "s2"], clips: clips, tracks: lanes).map(\.id) == ["T1", "T2"])
        #expect(LinkedAudio.lockedTracks(for: ["s3"], clips: clips, tracks: lanes).isEmpty, "free clips never block")
        #expect(LinkedAudio.unlockOfferButton([lanes[0]]) == "Lås upp spåret och flytta")
        #expect(LinkedAudio.unlockOfferTitle([lanes[0]]).contains("”Musik”"))
        #expect(LinkedAudio.unlockOfferButton(lanes) == "Lås upp spåren och flytta")
    }

    @Test func aSceneReorderMovesTheShotsOfScenesThatChangedPlace() {
        let shots = ["A": [shot("a1", "A", 1, 0)], "B": [shot("b1", "B", 1, 0), shot("b2", "B", 1, 1)], "C": [shot("c1", "C", 1, 0)]]
        let moving = LinkedAudio.movingShots(from: ["A", "B", "C"], to: ["B", "A", "C"], shots: { shots[$0] ?? [] })
        #expect(moving == ["a1", "b1", "b2"])
        #expect(LinkedAudio.movingShots(from: ["A", "B"], to: ["A", "B"], shots: { shots[$0] ?? [] }).isEmpty)
    }

    @Test func theUndoPutsClipsBackAndRemovesTheTracksTheMoveMade() {
        let moves = LinkedAudioMoves(retracked: [.init(clipId: "c1", fromTrackId: "T1", toTrackId: "N")],
                                     createdTracks: [TimelineTrack(id: "N", name: "Ljud 3", position: 2)])
        #expect(moves.undo() == TrackRestore(clipTracks: ["c1": "T1"], removeTracks: ["N"]))
        // Ids that changed since (a clip uploaded again, a track made again) are followed.
        #expect(moves.undo(liveClip: { $0 == "c1" ? "c1b" : $0 }, liveTrack: { $0 == "N" ? "N2" : $0 })
                == TrackRestore(clipTracks: ["c1b": "T1"], removeTracks: ["N2"]))
        // Decoded from the server's reply to a move (the shot with `linkedAudio`).
        let json = #"{"id":"s","sceneId":"A","name":"s","sortOrder":0,"linkedAudio":{"retracked":[{"clipId":"c1","fromTrackId":"T1","toTrackId":"N"}],"createdTracks":[{"id":"N","projectId":"p","name":"Ljud 3","position":2}],"removedTracks":[]}}"#
        let result = try? JSONDecoder().decode(ShotMoveResult.self, from: Data(json.utf8))
        #expect(result?.shot.id == "s" && result?.linkedAudio == moves)
        // An older server sends only the shot.
        let old = try? JSONDecoder().decode(ShotMoveResult.self, from: Data(#"{"id":"s","sceneId":"A","name":"s"}"#.utf8))
        #expect(old?.shot.id == "s" && old?.linkedAudio == nil)
    }

    @Test func emptyScenesSitAfterTheLastShotAndTakeADroppedShot() {
        // A: a1 0–2, a2 2–4; B: b1 4–7. E and F have no shots (E between A and B in the story).
        let layout = TimelineLayout(shots: [shot("a1", "A", 2, 0), shot("a2", "A", 2, 1), shot("b1", "B", 3, 0)], tracks: [])
        let empty = layout.emptyScenes(["A", "E", "B", "F"], width: 2, gap: 0.5)
        #expect(empty == [EmptySceneSlot(sceneId: "E", start: 7.5, end: 9.5), EmptySceneSlot(sceneId: "F", start: 10, end: 12)])
        // Dropped on E: its only shot.
        #expect(layout.dropPlace(for: "a1", center: 8, emptyScenes: empty) == .init(sceneId: "E", index: 0))
        #expect(layout.dropPlace(for: "a1", center: 11.9, emptyScenes: empty) == .init(sceneId: "F", index: 0))
        // Between two placeholders, past the end: the last scene, last.
        #expect(layout.dropPlace(for: "a1", center: 9.7, emptyScenes: empty) == .init(sceneId: "B", index: 1))
        // As before inside the scenes.
        #expect(layout.dropPlace(for: "a1", center: 3.5, emptyScenes: empty) == .init(sceneId: "A", index: 1))
        #expect(layout.dropPlace(for: "b1", center: 0.2, emptyScenes: empty) == .init(sceneId: "A", index: 0))
        #expect(layout.dropPlace(for: "a2", center: 5, emptyScenes: empty) == .init(sceneId: "B", index: 0))
        // A story whose scenes are all empty: placeholders from 0, nothing to drop.
        let none = TimelineLayout(shots: [], tracks: [])
        #expect(none.emptyScenes(["X"], width: 1, gap: 0.25) == [EmptySceneSlot(sceneId: "X", start: 0.25, end: 1.25)])
        #expect(none.dropPlace(for: "z", center: 3) == nil)
    }
}

/// A fake server with shots, tracks and clips that does what the real one does with linked
/// audio: a move puts the moving shot's clip in a new track (it would overlap), a restore puts
/// clips back and removes tracks, a locked track refuses (423).
final class FakeMoveServer: @unchecked Sendable {
    let lock = NSLock()
    var shots: [String: (scene: String, order: Int)] = ["a1": ("A", 0), "a2": ("A", 1), "b1": ("B", 0)]
    var sceneOrder = ["A", "E", "B"]
    var tracks: [(id: String, name: String, locked: Bool)] = [("T1", "Ljud 1", false), ("T2", "Musik", true)]
    /// clip → (linked shot, track)
    var clips: [String: (shot: String, track: String)] = ["L": ("a1", "T1"), "M": ("b1", "T2")]
    var made = 0
    var durations: [String: Double] = [:]
    var requests: [(String, String, [String: Any])] = []

    struct State: Equatable {
        var shots: [String: [String]]
        var sceneOrder: [String]
        var tracks: [String]
        var locked: [String]
        var clips: [String: String]
        var durations: [String: Double] = [:]
        func with(durations: [String: Double]) -> State { var s = self; s.durations = durations; return s }
    }

    var state: State {
        lock.lock(); defer { lock.unlock() }
        var byScene: [String: [String]] = [:]
        for (id, s) in shots.sorted(by: { $0.value.order < $1.value.order }) { byScene[s.scene, default: []].append(id) }
        return State(shots: byScene, sceneOrder: sceneOrder, tracks: tracks.map(\.id), locked: tracks.filter(\.locked).map(\.id),
                     clips: clips.mapValues(\.track), durations: durations)
    }

    private func json(_ o: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: ["data": o]), as: UTF8.self) }

    /// `refuseLocked`: refused for a moving shot's clip in a locked track (a move), or for a
    /// later shot's clip in one (a length change, whose "moving" shots are the ones after it).
    private func linkedAudio(moving: Set<String>, body: [String: Any], refuseLocked: Bool = true) -> Any? {
        // Refused when a moving shot's clip is in a locked track.
        let locked = Set(tracks.filter(\.locked).map(\.id))
        if refuseLocked, clips.values.contains(where: { moving.contains($0.shot) && locked.contains($0.track) }) { return nil }
        var retracked: [[String: Any]] = []
        var created: [[String: Any]] = []
        var removed: [String] = []
        if let restore = body["restoreTracks"] as? [String: Any] {
            for (clip, track) in restore["clipTracks"] as? [String: String] ?? [:] {
                retracked.append(["clipId": clip, "fromTrackId": clips[clip]!.track, "toTrackId": track])
                clips[clip]!.track = track
            }
            for id in restore["removeTracks"] as? [String] ?? [] where !clips.values.contains(where: { $0.track == id }) {
                tracks.removeAll { $0.id == id }
                removed.append(id)
            }
        } else {
            for (clip, c) in clips.sorted(by: { $0.key < $1.key }) where moving.contains(c.shot) && !locked.contains(c.track) {
                made += 1
                let id = "N\(made)"
                tracks.append((id, "Ljud \(tracks.count + 1)", false))
                created.append(["id": id, "projectId": "p1", "name": "Ljud \(tracks.count)", "position": tracks.count - 1])
                retracked.append(["clipId": clip, "fromTrackId": c.track, "toTrackId": id])
                clips[clip]!.track = id
            }
        }
        return ["retracked": retracked, "createdTracks": created, "removedTracks": removed]
    }

    func handle(_ r: URLRequest) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        let path = r.url!.path
        let body = FakeShotServer.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        requests.append((r.httpMethod!, path, body))
        switch (r.httpMethod!, path) {
        case ("GET", "/api/projects/p1"):
            return (200, json(["id": "p1", "workspaceId": "w", "name": "P", "myRole": "owner", "stories": [
                ["id": "st", "projectId": "p1", "name": "Story", "sortOrder": 0,
                 "scenes": sceneOrder.enumerated().map { i, id in ["id": id, "storyId": "st", "name": id, "sortOrder": i] }]]]))
        case ("GET", let p) where p.hasPrefix("/api/scenes/"):
            let scene = String(p.dropFirst("/api/scenes/".count))
            let rows = shots.filter { $0.value.scene == scene }.map { ["id": $0.key, "sceneId": scene, "name": $0.key, "sortOrder": $0.value.order, "duration": durations[$0.key] ?? 2] as [String: Any] }
            return (200, json(["id": scene, "shots": rows]))
        case ("PATCH", let p) where p.hasPrefix("/api/shots/") && body["duration"] != nil && body["position"] == nil:
            // A new length: the shots after it (in the story's order) shift with their audio.
            let id = String(p.dropFirst("/api/shots/".count))
            let order = sceneOrder.flatMap { scene in shots.filter { $0.value.scene == scene }.sorted { $0.value.order < $1.value.order }.map(\.key) }
            let later = Set(order.drop { $0 != id }.dropFirst())
            guard let audio = linkedAudio(moving: later, body: body) else {
                return (423, #"{"error":"track_locked","message":"Audio linked to the shots after this one is in a locked track"}"#)
            }
            durations[id] = body["duration"] as? Double
            return (200, json(["id": id, "sceneId": shots[id]!.scene, "name": id, "sortOrder": shots[id]!.order, "duration": durations[id]!, "linkedAudio": audio]))
        case ("PATCH", let p) where p.hasPrefix("/api/shots/"):
            let id = String(p.dropFirst("/api/shots/".count))
            let saved = shots
            let from = shots[id]!.scene
            let to = body["sceneId"] as? String ?? from
            var target = shots.filter { $0.value.scene == to && $0.key != id }.sorted { $0.value.order < $1.value.order }.map(\.key)
            target.insert(id, at: min(body["position"] as? Int ?? target.count, target.count))
            for (i, s) in target.enumerated() { shots[s] = (to, i) }
            // The scene it left (a move within one scene is numbered above, once).
            if from != to {
                for (i, s) in shots.filter({ $0.value.scene == from && $0.key != id }).sorted(by: { $0.value.order < $1.value.order }).map(\.key).enumerated() { shots[s] = (from, i) }
            }
            guard let audio = linkedAudio(moving: [id], body: body) else {
                shots = saved
                return (423, #"{"error":"track_locked","message":"locked"}"#)
            }
            return (200, json(["id": id, "sceneId": to, "name": id, "sortOrder": shots[id]!.order, "linkedAudio": audio]))
        case ("PUT", "/api/stories/st/scene-order"):
            let next = body["sceneIds"] as! [String]
            let moving = Set(next.enumerated().filter { i, s in sceneOrder[i] != s }.flatMap { _, s in shots.filter { $0.value.scene == s }.map(\.key) })
            guard let audio = linkedAudio(moving: moving, body: body) else { return (423, #"{"error":"track_locked","message":"locked"}"#) }
            sceneOrder = next
            return (200, json(["storyId": "st", "sceneIds": next, "linkedAudio": audio]))
        case ("GET", "/api/projects/p1/audio"):
            return (200, json(clips.sorted { $0.key < $1.key }.map { id, c in
                ["id": id, "projectId": "p1", "url": "/uploads/audio/\(id).wav", "duration": 1, "linkedShotId": c.shot, "trackId": c.track] as [String: Any]
            }))
        case ("GET", "/api/projects/p1/timeline-tracks"):
            return (200, json(tracks.enumerated().map { i, t in
                ["id": t.id, "projectId": "p1", "name": t.name, "position": i, "locked": t.locked] as [String: Any]
            }))
        case ("PATCH", let p) where p.hasPrefix("/api/timeline-tracks/"):
            let id = String(p.dropFirst("/api/timeline-tracks/".count))
            guard let i = tracks.firstIndex(where: { $0.id == id }) else { return (404, #"{"error":"Track not found"}"#) }
            if let locked = body["locked"] as? Bool { tracks[i].locked = locked }
            return (200, json(["id": id, "projectId": "p1", "name": tracks[i].name, "position": i, "locked": tracks[i].locked]))
        default:
            return (404, #"{"error":"not found"}"#)
        }
    }
}

@MainActor
@Suite(.swedish) struct LinkedAudioMoveEditTests {
    private func make(_ host: String, _ server: FakeMoveServer) async -> (ProjectStore, APIClient) {
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let store = ProjectStore(api: api, projectId: "p1")
        await store.load()
        for scene in ["A", "E", "B"] { await store.refreshScene(scene) }
        return (store, api)
    }

    private func manager() -> UndoManager {
        let m = UndoManager()
        m.groupsByEvent = false
        return m
    }

    @Test func aMoveThatMakesATrackIsOneStepAndUndoRestoresEverything() async throws {
        let server = FakeMoveServer()
        let (store, api) = await make("linked-move", server)
        let initial = server.state
        let edit = LinkedAudioMoveEdit(.shot(id: "a1", from: .init(sceneId: "A", index: 0), to: .init(sceneId: "B", index: 1)),
                                       store: store, api: api)
        var remade: [(String, String)] = []
        edit.onTrackRemade = { remade.append(($0, $1)) }
        let history = EditHistory()
        let m = manager()
        m.beginUndoGrouping()
        history.perform("Flytta shot till annan scen", undoManager: m, perform: { try? await edit.perform() }, undo: { try? await edit.undo() })
        m.endUndoGrouping()
        await history.idle()
        #expect(server.state.shots == ["A": ["a2"], "B": ["b1", "a1"]])
        #expect(server.state.clips["L"] == "N1" && server.state.tracks == ["T1", "T2", "N1"])
        #expect(store.shots(in: "B").map(\.id) == ["b1", "a1"])
        #expect(edit.result?.createdTracks.map(\.id) == ["N1"])

        m.undo()
        await history.idle()
        #expect(server.state == initial, "shots, clips' tracks and the track list as before")
        #expect(store.shots(in: "A").map(\.id) == ["a1", "a2"] && store.shots(in: "B").map(\.id) == ["b1"])
        // The move back told the server exactly what to restore.
        let back = server.requests.last { $0.0 == "PATCH" && $0.1 == "/api/shots/a1" }?.2
        let restore = back?["restoreTracks"] as? [String: Any]
        #expect(restore?["clipTracks"] as? [String: String] == ["L": "T1"])
        #expect(restore?["removeTracks"] as? [String] == ["N1"])

        // Redo: the move again, with a new track (its new id reported for later steps).
        m.redo()
        await history.idle()
        #expect(server.state.clips["L"] == "N2" && server.state.tracks == ["T1", "T2", "N2"])
        #expect(remade.map(\.0) == ["N1"] && remade.map(\.1) == ["N2"])
        m.undo()
        await history.idle()
        #expect(server.state == initial)
    }

    @Test func unlockAndMoveIsOneStepAndUndoLocksAgain() async throws {
        let server = FakeMoveServer()
        let (store, api) = await make("linked-unlock", server)
        let initial = server.state
        // b1's clip is in the locked Musik: the plain move is refused (423) and nothing changes.
        let refused = LinkedAudioMoveEdit(.shot(id: "b1", from: .init(sceneId: "B", index: 0), to: .init(sceneId: "E", index: 0)),
                                          store: store, api: api)
        do { try await refused.perform(); Issue.record("the move should be refused") }
        catch { #expect((error as? APIError)?.isTrackLocked == true) }
        #expect(server.state == initial)
        #expect(store.shots(in: "B").map(\.id) == ["b1"], "the local lists were read again")
        try await refused.undo()   // nothing to take back
        #expect(server.state == initial)

        // "Lås upp spåret och flytta": unlock + move, into the empty scene E.
        let edit = LinkedAudioMoveEdit(.shot(id: "b1", from: .init(sceneId: "B", index: 0), to: .init(sceneId: "E", index: 0)),
                                       unlock: ["T2"], store: store, api: api)
        try await edit.perform()
        #expect(server.state.locked.isEmpty)
        #expect(server.state.shots["E"] == ["b1"] && server.state.shots["B"] == nil)
        #expect(server.state.clips["M"] == "N1")
        try await edit.undo()
        #expect(server.state == initial, "back in B, the clip back in Musik, the new track gone, Musik locked again")
    }

    @Test func aSceneReorderAndItsUndo() async throws {
        let server = FakeMoveServer()
        let (store, api) = await make("linked-scenes", server)
        server.tracks[1].locked = false
        let initial = server.state
        let edit = LinkedAudioMoveEdit(.scenes(storyId: "st", from: ["A", "E", "B"], to: ["B", "A", "E"]), store: store, api: api)
        try await edit.perform()
        #expect(server.state.sceneOrder == ["B", "A", "E"])
        #expect(Set(edit.result?.retracked.map(\.clipId) ?? []) == ["L", "M"])
        #expect(store.sceneOrder(in: "st") == ["B", "A", "E"])
        try await edit.undo()
        #expect(server.state == initial)
        #expect(store.sceneOrder(in: "st") == ["A", "E", "B"])
    }

    @Test func aFailedUnlockAndMoveLeavesTheTrackLocked() async throws {
        let server = FakeMoveServer()
        let (store, api) = await make("linked-relock", server)
        server.clips["X"] = ("b1", "T1")
        server.tracks[0].locked = true      // locked by a collaborator meanwhile; we only unlock Musik
        let edit = LinkedAudioMoveEdit(.shot(id: "b1", from: .init(sceneId: "B", index: 0), to: .init(sceneId: "A", index: 0)),
                                       unlock: ["T2"], store: store, api: api)
        await #expect(throws: APIError.self) { try await edit.perform() }
        #expect(server.state.locked == ["T1", "T2"], "Musik is locked again: nothing changed")
        #expect(!edit.done)
    }

    @Test func aLongerShotRetracksTheLaterAudioAsOneStepAndTheUndoRestoresIt() async throws {
        // The timeline's path (dragging the shot's right edge).
        let server = FakeMoveServer()
        server.clips["K"] = ("a2", "T1")     // after a1: shifts and would overlap
        server.clips["M"] = ("b1", "T1")     // Musik's clip elsewhere: Musik stays locked, nothing in it shifts
        let (store, api) = await make("linked-length", server)
        let initial = server.state
        let edit = LinkedAudioMoveEdit(.length(id: "a1", from: 2, to: 3.5), store: store, api: api)
        let history = EditHistory()
        let m = UndoManager()
        history.attempt("Ändra shotens längd", undoManager: m, perform: { (try? await edit.perform()) != nil }, undo: { try? await edit.undo() })
        await history.idle()
        #expect(store.shot("a1")?.duration == 3.5 && server.state.durations["a1"] == 3.5)
        #expect(server.state.clips["K"] == "N1" && server.state.clips["M"] == "N2", "the later shots' clips went to new tracks")
        #expect(server.state.clips["L"] == "T1", "a1's own clip stays")
        #expect(m.canUndo && m.undoActionName == "Ändra shotens längd")

        m.undo()
        await history.idle()
        #expect(store.shot("a1")?.duration == 2)
        #expect(server.state.clips == initial.clips && server.state.tracks == initial.tracks)
        let back = server.requests.last { $0.0 == "PATCH" && $0.1 == "/api/shots/a1" }?.2
        #expect(back?["duration"] as? Double == 2)
        #expect((back?["restoreTracks"] as? [String: Any])?["clipTracks"] as? [String: String] == ["K": "T1", "M": "T1"])
        #expect((back?["restoreTracks"] as? [String: Any])?["removeTracks"] as? [String] == ["N1", "N2"])
        #expect(!m.canUndo && m.canRedo)
    }

    @Test func aLengthThatWouldMoveAudioInALockedTrackIsRefusedAndUnlockAndChangeIsOneStep() async throws {
        // The timeline's path again: b1's clip M is in the locked Musik and a1's new length shifts b1.
        let server = FakeMoveServer()
        let (store, api) = await make("linked-length-lock", server)
        let initial = server.state
        let refused = LinkedAudioMoveEdit(.length(id: "a1", from: 2, to: 3), store: store, api: api)
        do { try await refused.perform(); Issue.record("the length change should be refused") }
        catch { #expect((error as? APIError)?.isTrackLocked == true) }
        #expect(server.state == initial && store.shot("a1")?.duration == 2, "nothing changed, the old length is back")
        // The timeline knows beforehand which tracks are in the way.
        let clips = try server.state.clips.map { AudioTrack(id: $0.key, duration: 1, linkedShotId: try #require(server.clips[$0.key]).shot, trackId: $0.value) }
        let lanes = [TimelineTrack(id: "T1", name: "Ljud 1", position: 0), TimelineTrack(id: "T2", name: "Musik", position: 1, locked: true)]
        let locked = LinkedAudio.lockedTracks(forLengthOf: "a1", in: store.timelineShots(ofStoryWith: "a1"), clips: clips, tracks: lanes)
        #expect(locked.map(\.id) == ["T2"])
        #expect(LinkedAudio.lockedTracks(forLengthOf: "b1", in: store.timelineShots(ofStoryWith: "b1"), clips: clips, tracks: lanes).isEmpty,
                "the last shot's length moves nothing")
        #expect(LinkedAudio.unlockOfferButton(locked, for: .length) == "Lås upp spåret och ändra")
        #expect(LinkedAudio.unlockOfferButton(lanes, for: .length) == "Lås upp spåren och ändra")
        #expect(LinkedAudio.unlockOfferButton(locked, for: .move) == "Lås upp spåret och flytta")
        #expect(LinkedAudio.unlockOfferTitle(locked, for: .length).contains("”Musik”"))
        #expect(LinkedAudioMoveEdit.Move.length(id: "a1", from: 2, to: 3).change == .length)

        // "Lås upp spåret och ändra": unlock + change as one step; ⌘Z changes back and locks again.
        let edit = LinkedAudioMoveEdit(.length(id: "a1", from: 2, to: 3), unlock: ["T2"], store: store, api: api)
        let history = EditHistory()
        let m = manager()
        history.attempt(ShotLengthEditor.actionName, undoManager: m, perform: { (try? await edit.perform()) != nil },
                        undo: { try? await edit.undo() })
        await history.idle()
        #expect(server.state.locked.isEmpty && server.state.durations["a1"] == 3 && server.state.clips["M"] == "N1")
        #expect(m.canUndo && m.undoActionName == ShotLengthEditor.actionName)
        m.undo()
        await history.idle()
        #expect(server.state == initial.with(durations: ["a1": 2]), "the length back, M back in Musik, the new track gone, Musik locked")
        let back = server.requests.last { $0.0 == "PATCH" && $0.1 == "/api/shots/a1" }?.2
        #expect((back?["restoreTracks"] as? [String: Any])?["clipTracks"] as? [String: String] == ["M": "T2"])
        #expect(!m.canUndo && m.canRedo, "one step")
    }

    @Test func aRefusedMoveOrDeleteLeavesNoUndoStep() async throws {
        let server = FakeMoveServer()
        let (store, api) = await make("linked-noempty", server)
        let history = EditHistory()
        let m = UndoManager()
        // b1's clip is in the locked Musik: the server refuses the move.
        let refused = LinkedAudioMoveEdit(.shot(id: "b1", from: .init(sceneId: "B", index: 0), to: .init(sceneId: "A", index: 0)),
                                          store: store, api: api)
        history.attempt("Flytta shot till annan scen", undoManager: m, perform: {
            try? await refused.perform()
            return refused.done
        }, undo: { try? await refused.undo() })
        // A delete the server refused (the closure says so).
        history.attempt("Ta bort shot", undoManager: m, perform: { false }, undo: {})
        await history.idle()
        #expect(!m.canUndo, "nothing to undo: no empty steps")

        // One that goes through is a step; its refused neighbours added none.
        let edit = LinkedAudioMoveEdit(.shot(id: "a1", from: .init(sceneId: "A", index: 0), to: .init(sceneId: "A", index: 1)),
                                       store: store, api: api)
        history.attempt("Flytta shot", undoManager: m, perform: { try? await edit.perform(); return edit.done },
                        undo: { try? await edit.undo() })
        await history.idle()
        #expect(m.canUndo && m.undoActionName == "Flytta shot")
        m.undo()
        await history.idle()
        #expect(!m.canUndo && store.shots(in: "A").map(\.id) == ["a1", "a2"])
        m.redo()
        await history.idle()
        #expect(store.shots(in: "A").map(\.id) == ["a2", "a1"] && m.canUndo)
    }
}
