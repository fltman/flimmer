import Foundation
import Testing
@testable import SparkKit

/// What the screenplay tools have made, and the text written for them, is
/// there again when the project window opens, also after Flimmer was started again. A paid run
/// that was on its way when the window closed lands in the file, or, when Flimmer ended before
/// it came, says so in the tool.
@MainActor
@Suite(.swedish, .temporaryFolders) struct ToolMemoryPersistenceTests {
    static let owner = DraftOwner(userId: "user-anna", workspaceId: "ws-1", projectId: "p-1")

    /// A server from before turn and run ids: its /auth/me says nothing of tool runs.
    static func olderServer() -> APIClient {
        StubProtocol.setHandler({ r in
            r.url?.path() == "/api/auth/me" ? (200, #"{"data":{"id":"u1","email":"a@b.test","name":"Anna","avatarUrl":null}}"#) : (404, #"{"error":"Not found"}"#)
        }, host: "k1e-tool-memory-older")
        return APIClient(baseURL: URL(string: "http://k1e-tool-memory-older")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                         session: StubProtocol.session)
    }

    static func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }

    @Test func enDramaturgAnalysOchOmskrivningensFörslagFinnsKvarEfterAttFönstretÖppnatsIgen() async throws {
        let root = TestTemp.folder("tools")
        let store = DraftPersistenceTests.store(root)
        let memory = store.drafts(for: Self.owner).tools.memory(for: "manus-1")
        let arcs = try Self.json(#"{"arcs":[{"name":"Anna","points":[{"scene":"1","emotion":"rädd","intensity":"7"}]}]}"#)
        try await memory.run("arcs") { EmotionalArcsAnalysis(loose: arcs) }
        // The space lens joins fields when it reads the answer: what is kept is the server's own JSON.
        let space = try Self.json(#"{"scenes":[{"sceneName":"Bron","verticality":{"description":"Högt","highGround":"Anna"},"spatialEnergy":8}]}"#)
        try await memory.run("space") { SpaceLensAnalysis(loose: space) }
        memory.rewritten = "INT. KÖK – NATT"
        memory.rewrittenSelection = ScreenplaySelection(start: .init(block: 2, offset: 0), end: .init(block: 3, offset: 4))
        memory.rewriteSceneId = 4
        memory.rewriteUsesSelection = true
        memory.rewriteTurns = [RewriteChatTurn(role: .user, content: "Kortare"),
                               RewriteChatTurn(role: .assistant, content: "Så här", checked: AnswerChecked(claims: 1))]
        memory.whatIfScenario = "Om Anna aldrig kom hem"
        memory.genre = "noir"
        // The window closes (the session's teardown flushes the project's drafts).
        store.drafts(for: Self.owner).flush()

        let again = DraftPersistenceTests.store(root).drafts(for: Self.owner).tools.memory(for: "manus-1")
        #expect(again.result("arcs", as: EmotionalArcsAnalysis.self)?.arcs.first?.points.first?.intensity == 7)
        #expect(again.result("space", as: SpaceLensAnalysis.self)?.scenes.first?.verticality
                == SpaceLensAnalysis(loose: space).scenes.first?.verticality)
        #expect(again.rewritten == "INT. KÖK – NATT" && again.rewriteSceneId == 4 && again.rewriteUsesSelection)
        #expect(again.rewrittenSelection == ScreenplaySelection(start: .init(block: 2, offset: 0), end: .init(block: 3, offset: 4)))
        #expect(again.rewriteTurns.map(\.content) == ["Kortare", "Så här"] && again.rewriteTurns.last?.checked?.claims == 1)
        #expect(again.whatIfScenario == "Om Anna aldrig kom hem" && again.genre == "noir")
        #expect(again.result("arcs", as: String.self) == nil, "fel typ: inget")
    }

    @Test func enKörningSomPågårNärFönstretStängsLandarIFilenEllerSägsAvbruten() async throws {
        // Flimmer goes on: the answer lands after the window closed, and is in the file.
        let root = TestTemp.folder("tools")
        let store = DraftPersistenceTests.store(root)
        let server = SlowServer<String>()
        let memory = store.drafts(for: Self.owner).tools.memory(for: "manus-1")
        let running = Task { try await memory.run("rewrite") { try await server.receive("rewrite"); return "INT. BRON – DAG" } }
        await server.waitFor(1)
        store.flushAll()                                   // the window closes mid-run
        server.answer()
        try await running.value
        store.flushAll()
        let landed = DraftPersistenceTests.store(root).drafts(for: Self.owner).tools.memory(for: "manus-1")
        #expect(landed.result("rewrite", as: String.self) == "INT. BRON – DAG")
        #expect(landed.errors["rewrite"] == nil && !landed.isRunning("rewrite"))

        // Flimmer ended before the answer came: the run's id is in the file, so the server
        // is asked first; one that does not know it (here an older server) gives the line, and
        // the tool runs again.
        let quitRoot = TestTemp.folder("tools")
        let quitting = DraftPersistenceTests.store(quitRoot)
        let slow = SlowServer<String>()
        let first = quitting.drafts(for: Self.owner).tools.memory(for: "manus-1")
        let lost = Task { try await first.run("arcs") { try await slow.receive("arcs"); return "aldrig" } }
        await slow.waitFor(1)
        quitting.flushAll()                                // the quit's flush; the process ends here
        let started = DraftPersistenceTests.store(quitRoot)
        let reopened = started.drafts(for: Self.owner).tools.memory(for: "manus-1")
        #expect(reopened.isRunning("arcs") && reopened.errors["dramaturg"] == nil, "på väg tills servern har svarat")
        await started.drafts(for: Self.owner).tools.recoverRuns(api: Self.olderServer(), projectId: "p-1", schedule: [])
        #expect(reopened.errors["dramaturg"] == "Avbröts när fönstret stängdes, innan svaret kom.")
        #expect(!reopened.isRunning("arcs") && reopened.result("arcs", as: String.self) == nil)
        try await reopened.run("arcs") { "Annas båge" }
        #expect(reopened.errors["dramaturg"] == nil, "en ny körning tar bort beskedet")
        started.flushAll()
        let third = DraftPersistenceTests.store(quitRoot).drafts(for: Self.owner).tools.memory(for: "manus-1")
        #expect(third.errors["dramaturg"] == nil && third.result("arcs", as: String.self) == "Annas båge", "och det kommer inte tillbaka")
        slow.answer()
        _ = try? await lost.value
    }
}
