import Foundation
import Testing
@testable import SparkKit

@MainActor
@Suite(.swedish) struct ShotMoveTests {
    private func make(_ host: String, _ server: FakeMoveServer) async -> (ShotEditor, ProjectStore) {
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let store = ProjectStore(api: api, projectId: "p1")
        await store.load()
        for scene in ["A", "E", "B"] { await store.refreshScene(scene) }
        return (ShotEditor(store: store, api: api), store)
    }

    private func manager() -> UndoManager { let m = UndoManager(); m.groupsByEvent = false; return m }

    // 22 (post 3)
    @Test func filmremsansFlyttFöreEnSenareShotHamnarFöreDen() async {
        let server = FakeMoveServer()
        server.shots = ["s1": ("A", 0), "s2": ("A", 1), "s3": ("A", 2)]
        server.clips = ["L": ("s1", "T1")]
        let (editor, store) = await make("strip-move", server)
        let m = manager()
        // Släppt på markören före s3 (cell 2): s1 ska hamna mellan s2 och s3.
        guard case .moved = await editor.move("s1", dropBefore: 2, in: "A", undoManager: m) else {
            Issue.record("ingen flytt"); return
        }
        #expect(server.state.shots["A"] == ["s2", "s1", "s3"], "\(server.state.shots)")
        #expect(store.shots(in: "A").map(\.id) == ["s2", "s1", "s3"])
        #expect(server.state.clips["L"] != "T1", "det länkade ljudet följde med")
        #expect(m.undoActionName == "Flytta shot")
        m.undo(); await editor.history.idle()
        #expect(server.state.shots["A"] == ["s1", "s2", "s3"] && server.state.clips["L"] == "T1")
        #expect(await editor.move("s2", dropBefore: 1, in: "A", undoManager: m) == .unchanged, "på sin egen plats: inget steg")
    }

    // 23 (post 3)
    @Test func enFlyttMedLjudIEttLåstSpårErbjuderUpplåsningOchLämnarIngetSteg() async {
        let server = FakeMoveServer()
        server.shots = ["b1": ("B", 0), "b2": ("B", 1)]          // b1:s klipp M ligger i den låsta Musik (T2)
        let initial = server.state
        let (editor, _) = await make("strip-locked", server)
        let m = manager()
        guard case .locked(let tracks) = await editor.move("b1", dropBefore: 2, in: "B", undoManager: m) else {
            Issue.record("inte vägrad"); return
        }
        #expect(tracks.map(\.id) == ["T2"] && editor.offer != nil)
        #expect(server.state == initial && !m.canUndo)
    }

    // 22b (post 3): one path for every view
    @Test @concurrent nonisolated func filmremsanOchTidslinjenFlyttarSammaVäg() async throws {
        let views = try AppSource.read("App/Sources/Shots/ShotViews.swift")
        #expect(views.contains("session.moveShot(id, dropBefore: index, in: ref.id)"), "markören före cellen")
        #expect(views.contains("session.moveShot(id, dropBefore: shots.count, in: ref.id)"), "släppytan sist")
        #expect(!views.contains("store.move("))
        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        #expect(AppSource.body(of: "func moveShot(", in: session)?.contains("shotEditor.move(") == true)
        let ts = try AppSource.read("App/Sources/Timeline/TimelineScreen.swift")
        #expect(ts.contains("let outcome = await session.shotEditor.perform(move, name: name, unlock: unlock, undoManager: undoManager)"),
                "tidslinjen flyttar genom samma ShotEditor")
        #expect(!ts.contains("LinkedAudioMoveEdit(move"), "ingen egen flyttväg kvar i tidslinjen")
    }
}
