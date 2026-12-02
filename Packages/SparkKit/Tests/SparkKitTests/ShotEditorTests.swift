import Foundation
import Testing
@testable import SparkKit

@MainActor
@Suite(.swedish) struct ShotEditorTests {
    func make(_ host: String, _ server: FakeShotServer) async -> (ShotEditor, ProjectStore) {
        StubProtocol.setHandler({ r in Self.trash(r, server) ?? server.handle(r) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let store = ProjectStore(api: api, projectId: "p1")
        await store.load()
        return (ShotEditor(store: store, api: api), store)
    }

    /// DELETE /api/shots/:id and POST /api/shots/:id/restore (Tracks.swift:268-276), which FakeShotServer lacks.
    nonisolated static func trash(_ r: URLRequest, _ server: FakeShotServer) -> (Int, String)? {
        let path = r.url!.path
        guard path.hasPrefix("/api/shots/") else { return nil }
        server.lock.lock(); defer { server.lock.unlock() }
        if r.httpMethod == "DELETE" {
            let id = String(path.dropFirst("/api/shots/".count))
            server.trashed[id] = server.shots.removeValue(forKey: id)
            return (200, #"{"data":{}}"#)
        }
        if r.httpMethod == "POST", path.hasSuffix("/restore") {
            let id = String(path.dropFirst("/api/shots/".count).dropLast("/restore".count))
            guard let row = server.trashed.removeValue(forKey: id) else { return (404, #"{"error":"not in trash"}"#) }
            server.shots[id] = row
            return (200, String(decoding: try! JSONSerialization.data(withJSONObject: ["data": row]), as: UTF8.self))
        }
        return nil
    }

    func manager() -> UndoManager { let m = UndoManager(); m.groupsByEvent = false; return m }

    // 16
    @Test func statusPåTreMarkeradeRaderÄrEttSteg() async {
        let server = FakeShotServer()
        for (i, id) in ["a", "b", "c"].enumerated() { server.seed(id, scene: "sc1", order: i) }
        let (editor, store) = await make("shot-status", server)
        let m = manager()
        #expect(await editor.update(["a", "b", "c"], ShotPatch(status: .done), undoManager: m))
        #expect(["a", "b", "c"].allSatisfy { store.shot($0)?.status == .done })
        #expect(m.undoActionName == "Ändra status för 3 shots")
        m.undo(); await editor.history.idle()
        #expect(["a", "b", "c"].allSatisfy { store.shot($0)?.status == .inProgress }, "ett ⌘Z tar alla tre")
        #expect(!m.canUndo && m.canRedo)
        m.redo(); await editor.history.idle()
        #expect(store.shot("b")?.status == .done)
    }

    // 17
    @Test func stegensNamnPåBådaSpråken() {
        let cases: [(ShotPatch, Int, String, String)] = [
            (ShotPatch(status: .done), 1, "Ändra status", "Change Status"),
            (ShotPatch(status: .done), 3, "Ändra status för 3 shots", "Change Status of 3 Shots"),
            (ShotPatch(name: "A"), 1, "Byt namn på shot", "Rename Shot"),
            (ShotPatch(shotType: .wide), 1, "Ändra shottyp", "Change Shot Type"),
            (ShotPatch(priority: 2), 1, "Ändra prioritet", "Change Priority"),
            (ShotPatch(description: "x"), 1, "Ändra beskrivning", "Change Description"),
            (ShotPatch(dialogue: "x"), 1, "Ändra dialog", "Change Dialogue"),
            (ShotPatch(name: "A", status: .done), 1, "Ändra shot", "Change Shot"),
        ]
        for (patch, count, sv, en) in cases {
            let names = bothLanguages { ShotEditor.stepName(for: patch, count: count) }
            #expect(names.sv == sv && names.en == en)
        }
    }

    // 18
    @Test func enÄndringSomServernVägrarLämnarIngetSteg() async {
        let server = FakeShotServer()
        server.seed("a", scene: "sc1", order: 0)
        server.failPatches = true
        let (editor, store) = await make("shot-refused", server)
        let m = manager()
        #expect(await !editor.update(["a"], ShotPatch(status: .done), undoManager: m))
        #expect(store.shot("a")?.status == .inProgress && store.lastError != nil)
        #expect(!m.canUndo, "inget tomt steg")
    }

    // 19
    @Test func nyShotÄrEttStegOchÅngraLäggerDenIPapperskorgen() async throws {
        let server = FakeShotServer()
        let (editor, store) = await make("shot-new", server)
        let m = manager()
        let id = try #require(await editor.create(in: "sc1", undoManager: m)?.id)
        #expect(m.undoActionName == "Ny shot")
        m.undo(); await editor.history.idle()
        #expect(store.shot(id) == nil && server.trashed[id] != nil, "i serverns papperskorg, inte borta")
        m.redo(); await editor.history.idle()
        #expect(store.shot(id) != nil)
    }

    // 20
    @Test func duplicerarÄrEttStegIVarjeVy() async throws {
        let server = FakeShotServer()
        server.seed("a", scene: "sc1", order: 0)
        let (editor, store) = await make("shot-dup", server)
        let m = manager()
        let copy = try #require(await editor.duplicate("a", undoManager: m))
        #expect(m.undoActionName == "Duplicera shot")
        m.undo(); await editor.history.idle()
        #expect(store.shot(copy.id) == nil && store.shots(in: "sc1").map(\.id) == ["a"])
        for file in ["App/Sources/Shots/ShotViews.swift", "App/Sources/Shots/ShotBoardView.swift", "App/Sources/Timeline/TimelineScreen.swift"] {
            #expect(try await !AppSource.load(file).contains("store.duplicateShot("), "\(file): samma väg överallt")
        }
    }

    // 21 (risk 5.1)
    @Test func ångraHopparÖverEnShotSomNågonAnnanHarÄndratSedan() async throws {
        let server = FakeShotServer()
        server.seed("a", scene: "sc1", order: 0)
        let (editor, store) = await make("shot-stale", server)
        let m = manager()
        _ = await editor.update(["a"], ShotPatch(status: .done), undoManager: m)
        var theirs = try #require(store.shot("a"))
        theirs.status = .approved
        store.apply(.shotUpdated(theirs))                 // Anna godkände den under tiden
        m.undo(); await editor.history.idle()
        #expect(store.shot("a")?.status == .approved, "Annas ändring står kvar")
        #expect(!m.canRedo, "steget lämnar historiken")
        #expect(editor.notice != nil, "och det sägs där det hände")
    }
}
