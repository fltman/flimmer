import Foundation
import Testing
@testable import SparkKit

/// A shot's length changed from outside the timeline: the shot inspector ("Längd", "Anpassa
/// till videon"), the shot list's length column and the agent API's `shots.update`. Each one
/// re-tracks linked audio on the server; the app's paths are one undo step whose ⌘Z sends
/// `restoreTracks`, the agent's is not undoable and answers with `linkedAudio`.
@MainActor
@Suite(.swedish) struct ShotLengthTests {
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

    private func lastRestore(_ server: FakeMoveServer, _ shot: String) -> [String: Any]? {
        server.requests.last { $0.0 == "PATCH" && $0.1 == "/api/shots/\(shot)" }?.2["restoreTracks"] as? [String: Any]
    }

    @Test func theInspectorsLengthIsOneUndoStepAndItsUndoRestoresTheTracks() async throws {
        let server = FakeMoveServer()
        server.clips["K"] = ("a2", "T1")
        server.tracks[1].locked = false
        let (store, api) = await make("length-inspector", server)
        let initial = server.state
        // The inspector saves name and length together: the length goes through the editor.
        let (rest, duration) = ShotPatch(name: "Öppning", duration: 4).splittingDuration()
        #expect(rest?.name == "Öppning" && rest?.duration == nil && duration == 4)
        #expect(ShotPatch(duration: 4).splittingDuration().rest == nil, "a length alone is no plain update")

        let editor = ShotLengthEditor(store: store, api: api)
        var changes = 0
        editor.onChange = { changes += 1 }
        let m = manager()
        let outcome = await editor.change("a1", to: 4, undoManager: m)
        guard case .changed(let audio) = outcome else { Issue.record("expected a change, got \(outcome)"); return }
        #expect(Set(audio.retracked.map(\.clipId)) == ["K", "M"])
        #expect(server.state.durations["a1"] == 4 && store.shot("a1")?.duration == 4)
        #expect(m.canUndo && m.undoActionName == "Ändra shotens längd" && changes == 1)

        m.undo()
        await editor.history.idle()
        #expect(server.state.clips == initial.clips && server.state.tracks == initial.tracks, "every clip back in its track")
        #expect(store.shot("a1")?.duration == 2)
        #expect(lastRestore(server, "a1")?["clipTracks"] as? [String: String] == ["K": "T1", "M": "T2"])
        #expect(Set(lastRestore(server, "a1")?["removeTracks"] as? [String] ?? []) == Set(audio.createdTracks.map(\.id)))
        #expect(m.canRedo && !m.canUndo && changes == 2)

        // Redo makes the change again (new tracks); the next undo still restores exactly.
        m.redo()
        await editor.history.idle()
        #expect(server.state.durations["a1"] == 4 && m.canUndo)
        m.undo()
        await editor.history.idle()
        #expect(server.state.clips == initial.clips && server.state.tracks == initial.tracks)

        // The same length is no step.
        #expect(await editor.change("a1", to: 2, undoManager: m) == .unchanged)
        #expect(!m.canUndo)
    }

    @Test func theShotListsLengthRefusedForALockedTrackOffersUnlockAndChangeAsOneStep() async throws {
        // b1's clip M is in the locked Musik: a2's new length shifts b1.
        let server = FakeMoveServer()
        let (store, api) = await make("length-shotlist", server)
        let initial = server.state
        let editor = ShotLengthEditor(store: store, api: api)
        let m = manager()
        let outcome = await editor.change("a2", to: 5, undoManager: m)
        #expect(outcome == .locked([TimelineTrack(id: "T2", projectId: "p1", name: "Musik", position: 1, locked: true)]))
        #expect(editor.offer?.tracks.map(\.id) == ["T2"] && editor.offer?.duration == 5 && editor.offer?.shotId == "a2")
        #expect(server.state == initial && store.shot("a2")?.duration == 2, "nothing changed")
        #expect(!m.canUndo, "a refused change leaves no step")

        // "Lås upp spåret och ändra".
        let offer = try #require(editor.offer)
        guard case .changed = await editor.accept(offer, undoManager: m) else { Issue.record("expected the change"); return }
        #expect(editor.offer == nil)
        #expect(server.state.locked.isEmpty && server.state.durations["a2"] == 5 && server.state.clips["M"] != "T2")
        #expect(m.canUndo && m.undoActionName == ShotLengthEditor.actionName)

        m.undo()
        await editor.history.idle()
        #expect(server.state == initial.with(durations: ["a2": 2]), "length back, M back in Musik, Musik locked again")
        #expect(lastRestore(server, "a2")?["clipTracks"] as? [String: String] == ["M": "T2"])
        #expect(!m.canUndo, "unlock and change were one step")
    }

    @Test func theAgentsLengthAnswersWithTheLinkedAudioAndIsNotAnUndoStep() async throws {
        let server = FakeMoveServer()
        server.clips["K"] = ("a2", "T1")
        let (store, _) = await make("length-agent", server)
        // Musik (locked) holds b1's clip: a1's new length would shift it.
        do { _ = try await store.agentSetDuration("a1", 3); Issue.record("should be refused") } catch let error as AgentAPIError {
            #expect(error.code == .unprocessable && error.reason == "track_locked")
        }
        #expect(server.state.durations["a1"] == nil && store.shot("a1")?.duration == 2 && store.lastError == nil)
        await #expect(throws: AgentAPIError.self) { try await store.agentSetDuration("a1", 0) }

        server.tracks[1].locked = false
        let audio = try await store.agentSetDuration("a1", 3)
        #expect(server.state.durations["a1"] == 3)
        #expect(Set(audio.retracked.map(\.clipId)) == ["K", "M"])
        guard case .object(let json) = audio.agentJSON, case .array(let retracked)? = json["retracked"],
              case .array(let created)? = json["createdTracks"] else { Issue.record("linkedAudio shape"); return }
        #expect(retracked.count == 2 && created.count == 2)
        #expect({ if case .object(let o)? = retracked.first { return o["clipId"]?.stringValue == "K" } else { return false } }())
        // Nothing asked for an undo: the request carries no restore, and no undo manager is involved.
        #expect(lastRestore(server, "a1") == nil)

        // The operation says so.
        let op = try #require(AgentOperations.all.first { $0.name == "shots.update" })
        #expect(op.params.contains { $0.name == "duration" })
        #expect(op.summary.contains("linkedAudio") && op.summary.contains("Not undoable"))
        #expect(op.errors.contains { $0.contains("track_locked") })
    }
}
