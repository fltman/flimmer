import Foundation
import Testing
@testable import SparkKit

/// A library server with one character (Anna, c) and its reference images; answers lookups.
final class FakeLibraryServer: @unchecked Sendable {
    let lock = NSLock()
    var name = "Anna"
    var refs = ["a1"]
    var failPatches = false
    var patches = 0

    /// `data`: the request's body, when the stub has read it already (HeldStubProtocol reads it
    /// before the handler is called; a body stream can be read once).
    func handle(_ r: URLRequest, body data: Data? = nil) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        let body = (data ?? FakeShotServer.bodyData(r)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func json(_ o: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: ["data": o]), as: UTF8.self) }
        let row: [String: Any] = ["id": "c", "projectId": "p", "name": name, "referenceAssetIds": refs, "states": [Any]()]
        switch (r.httpMethod!, r.url!.path) {
        case ("GET", "/api/projects/p/characters"):
            return (200, json([row]))
        case ("GET", "/api/assets/lookup"):
            return (200, #"{"data":{"id":"a9","type":"image","url":"/uploads/anna-9.png"}}"#)
        case ("GET", _): return (200, #"{"data":[]}"#)
        case ("PATCH", "/api/characters/c"):
            if failPatches { return (500, #"{"error":"boom"}"#) }
            patches += 1
            if let n = body["name"] as? String { name = n }
            if let r = body["referenceAssetIds"] as? [String] { refs = r }
            return (200, json(["id": "c", "projectId": "p", "name": name, "referenceAssetIds": refs, "states": [Any]()]))
        default: return (404, #"{"error":"not found"}"#)
        }
    }
}

/// The library's changes say what they did ("Lagd till som referens för
/// Anna", "Fanns redan"), take no second press while on their way, and are named undo steps on
/// the project's queue, in Produktion's history (`ProjectUndoScopes.production`; the library has
/// no mode of its own, see LibraryEditor).
@MainActor
@Suite(.swedish) struct LibraryEditorTests {
    func make(_ host: String, _ server: FakeLibraryServer) async -> (LibraryStore, LibraryEditor) {
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let store = LibraryStore(api: api, projectId: "p")
        await store.load()
        return (store, LibraryEditor(store: store, history: EditHistory(queue: EditQueue())))
    }
    /// The same library on a stub whose answer to `held` ("METHOD /path") waits until the test
    /// releases the gate `"answer"` (HeldStubProtocol): the request is seen at once.
    func make(_ host: String, _ server: FakeLibraryServer, holding held: String) async -> (LibraryStore, LibraryEditor, HeldStubProtocol.Server) {
        let stub = HeldStubProtocol.serve(host) { request, body in
            let (status, text) = server.handle(request, body: body)
            let call = "\(request.httpMethod ?? "GET") \(request.url?.path() ?? "")"
            return .init(status, text, hold: call == held ? "answer" : nil)
        }
        let store = LibraryStore(api: stub.api, projectId: "p")
        await store.load()
        return (store, LibraryEditor(store: store, history: EditHistory(queue: EditQueue())), stub)
    }
    func manager() -> UndoManager { let m = UndoManager(); m.groupsByEvent = false; return m }

    // L1
    @Test func läggTillSomReferensSägerVadDenGjordeOchÄrEttSteg() async throws {
        let server = FakeLibraryServer()
        let (store, editor) = await make("k1c-lib-ref", server)
        let m = manager()
        #expect(await editor.addReference(url: "/uploads/anna-9.png", to: "c", undoManager: m) == .added)
        #expect(store.entities.first?.referenceAssetIds == ["a1", "a9"])
        #expect(editor.notice?.text == "Lagd till som referens för Anna" && editor.notice?.entityId == "c")
        #expect(m.undoActionName == "Lägg till referens för ”Anna”")
        // The same picture again: said, and no second step.
        #expect(await editor.addReference(url: "/uploads/anna-9.png", to: "c", undoManager: m) == .alreadyThere)
        #expect(editor.notice?.text == "Fanns redan som referens för Anna")
        m.undo(); await editor.history.idle()
        #expect(server.refs == ["a1"] && store.entities.first?.referenceAssetIds == ["a1"], "⌘Z tar bort referensen på servern")
        #expect(!m.canUndo)
        m.redo(); await editor.history.idle()
        #expect(server.refs == ["a1", "a9"])
        // Refused: said, no step.
        server.failPatches = true
        #expect(await editor.addReference(url: "/uploads/anna-9.png", to: "c", undoManager: manager()) != .added)
    }

    // L2. The first press is on its way when its request has REACHED the server, and the server
    // holds the answer until the second press has been made: a gate, not a yield. After one
    // `Task.yield()` the first press had not always begun on a loaded Mac, and the fake server
    // answered at once, so the press could also be over (1 of 50 under load, flake2).
    @Test func ettAndraTryckMedanDetSkickasGörIngenting() async throws {
        let server = FakeLibraryServer()
        let lookup = "GET /api/assets/lookup"
        let (_, editor, stub) = await make("k1c-lib-busy", server, holding: lookup)
        #expect(!editor.isWorking("c"))
        async let first = editor.addReference(url: "/uploads/anna-9.png", to: "c", undoManager: nil)
        let reached = await TestWait.until { stub.calls.contains(lookup) }
        if !reached { stub.release("answer") }
        try #require(reached, "the first press's request reached the server")
        #expect(editor.isWorking("c"), "knappen är avstängd under anropet")
        let sent = stub.calls
        #expect(await editor.addReference(url: "/uploads/anna-9.png", to: "c", undoManager: nil) == .busy)
        #expect(stub.calls == sent, "the second press sent nothing: \(stub.calls)")
        stub.release("answer")
        #expect(await first == .added && !editor.isWorking("c"))
        #expect(server.patches == 1)
        #expect(stub.calls.filter { $0 == lookup }.count == 1)
    }

    // L3
    @Test func bytNamnOchTaBortReferensGårAttÅngra() async throws {
        let server = FakeLibraryServer()
        let (store, editor) = await make("k1c-lib-rename", server)
        let m = manager()
        #expect(await editor.update("c", name: "Anna B", description: nil, undoManager: m))
        #expect(m.undoActionName == "Byt namn på ”Anna”" && store.entities.first?.name == "Anna B")
        m.undo(); await editor.history.idle()
        #expect(server.name == "Anna" && store.entities.first?.name == "Anna")
        #expect(await editor.removeReference(assetId: "a1", from: "c", undoManager: m))
        #expect(m.undoActionName == "Ta bort referens från ”Anna”" && server.refs.isEmpty)
        m.undo(); await editor.history.idle()
        #expect(server.refs == ["a1"])
        server.failPatches = true
        let before = m.undoActionName
        #expect(!(await editor.update("c", name: "Anna C", description: nil, undoManager: m)), "en vägrad ändring ger inget steg")
        #expect(m.undoActionName == before && editor.notice?.isError == true)
    }

    // L4
    @Test @concurrent nonisolated func biblioteketsVägarGårGenomRedigeraren() async throws {
        let menu = try AppSource.read("App/Sources/Canvas/CanvasMenu.swift")
        #expect(!menu.contains("await library.addReference(url: url, to: e.id)"), "Lägg till som referens utan besked (CanvasMenu.swift:276)")
        #expect(menu.contains("session.libraryEditor.addReference("))
        #expect(menu.contains("!session.libraryEditor.isWorking(e.id)"), "kan tryckas igen medan anropet pågår")
        let detail = try AppSource.read("App/Sources/Library/EntityDetailView.swift")
        for direct in ["session.library.addReference(", "session.library.removeReference(", "session.library.updateState(",
                       "session.library.removeStateReference(", "session.library.addStateReference("] {
            #expect(!detail.contains(direct), "\(direct) utan steg och besked")
        }
        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        #expect(session.contains("LibraryEditor(store: library, history: EditHistory(queue: editQueue))"), "samma kö som shotsen")
        let views = try AppSource.read("App/Sources/Library/LibraryViews.swift")
        #expect(views.contains("libraryEditor.notice"), "beskedet syns i biblioteket")
        let scopes = try AppSource.read("Packages/SparkKit/Sources/SparkKit/Support/ProjectUndoScopes.swift")
        #expect(scopes.contains("library"), "Produktions historik säger att den bär bibliotekets steg")
    }
}
