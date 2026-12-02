import Foundation
import Testing
@testable import SparkKit

/// A paid screenplay tool run that was on its way when Flimmer ended is fetched from the
/// server when the project opens again. Every run has an id (`clientRunId`), kept in the project's
/// file while it is on its way and sent only to a server that keeps runs (`server.toolRunIds`; an
/// older server refuses the field). Done lands in the tool's memory as if it had come, failed says
/// the server's error, and "Avbröts när fönstret stängdes, innan svaret kom." only when the server
/// does not know the run: an older server, or a run that never reached it. The server's side is
/// videoproducer test/tool-runs-db.test.ts.
@MainActor
@Suite(.swedish) struct ToolRunRecoveryTests {
    /// A server with the screenplay tools: `old` says nothing in /auth/me and refuses the field.
    final class RunServer: @unchecked Sendable {
        private let lock = NSLock()
        let host: String
        let old: Bool
        /// What the server has kept, by clientRunId: the status and the JSON of `result`/`error`.
        var runs: [String: (status: String, json: String)] = [:]
        /// Statuses to answer before the kept one (a run still on its way on the server).
        var runningReads = 0
        var analyses = 0
        var sentRunIds: [String?] = []
        var runQueries: [String] = []

        init(_ host: String, old: Bool = false) {
            self.host = host
            self.old = old
            StubProtocol.setHandler({ [unowned self] request in self.handle(request) }, host: host)
        }

        func call<T>(_ body: () -> T) -> T { lock.withLock(body) }

        private func handle(_ request: URLRequest) -> (Int, String) {
            let path = request.url?.path() ?? ""
            return lock.withLock {
                if path == "/api/auth/me" {
                    let user = #"{"id":"u1","email":"a@b.test","name":"Anna","avatarUrl":null}"#
                    return (200, old ? #"{"data":\#(user)}"# : #"{"data":\#(user),"server":{"toolRunIds":true}}"#)
                }
                if path.hasSuffix("/screenplay/tool-runs") {
                    if old { return (404, #"{"error":"Not found","code":"not_found"}"#) }
                    let query = request.url?.query() ?? ""
                    runQueries.append(query)
                    let ids = URLComponents(string: "x?" + query)?.queryItems?.first { $0.name == "ids" }?.value?.split(separator: ",").map(String.init) ?? []
                    let known = ids.filter { runs[$0] != nil }
                    guard !known.isEmpty else { return (404, #"{"error":"Not found","code":"not_found","what":"run"}"#) }
                    let items = known.map { id -> String in
                        let run = runs[id]!
                        if runningReads > 0 { return #"{"clientRunId":"\#(id)","kind":"analyze-arcs","status":"running","result":null,"error":null,"errorStatus":null}"# }
                        return run.status == "done"
                            ? #"{"clientRunId":"\#(id)","kind":"analyze-arcs","status":"done","result":\#(run.json),"error":null,"errorStatus":null}"#
                            : #"{"clientRunId":"\#(id)","kind":"analyze-arcs","status":"failed","result":null,"error":\#(run.json),"errorStatus":500}"#
                    }
                    if runningReads > 0 { runningReads -= 1 }
                    return (200, #"{"data":{"runs":["# + items.joined(separator: ",") + #"],"unknown":[]}}"#)
                }
                if path.contains("/screenplay/") {
                    let body = (try? JSONSerialization.jsonObject(with: FakeShotServer.bodyData(request) ?? Data())) as? [String: Any] ?? [:]
                    let runId = body["clientRunId"] as? String
                    if old, runId != nil { return (400, #"{"error":"Unknown field: clientRunId.","code":"unknown_field","fields":["clientRunId"]}"#) }
                    sentRunIds.append(runId)
                    analyses += 1
                    let answer = path.hasSuffix("/rewrite-chat")
                        ? #"{"data":{"message":"Så här","withheld":{"numbers":0,"claims":0}}}"#
                        : #"{"data":{"arcs":[{"name":"Anna","points":[]}]}}"#
                    if let runId, !old { runs[runId] = (status: "done", json: answer) }
                    return (200, answer)
                }
                return (404, #"{"error":"not found"}"#)
            }
        }

        var api: APIClient {
            APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                      session: StubProtocol.session)
        }
    }

    /// The tool's memory as the file had it when Flimmer ended: the run sent, its answer on the
    /// way back, and the marker with its id written.
    private func quitDuringRun(_ server: RunServer, key: String = "arcs", message: String? = nil) async throws -> (ToolMemorySnapshot, String) {
        let memory = ScreenplayToolMemory()
        let api = server.api
        var inFlight: ToolMemorySnapshot?
        var sent = ""
        _ = try await memory.run(key, message: message) { runId in
            sent = runId
            if key == "rewriteChat" {
                _ = try await api.rewriteChatTurn(projectId: "p1", scriptContent: "INT. KÖK", userMessage: message ?? "", history: [], clientRunId: runId)
            } else {
                _ = try await api.analyzeArcs(projectId: "p1", content: "INT. KÖK – NATT", clientRunId: runId)
            }
            inFlight = memory.snapshot            // what the file has at this moment: Flimmer ends here
            return "never kept"
        }
        let snapshot = try #require(inFlight)
        #expect(snapshot.running == [key] && snapshot.runs[key]?.clientRunId == sent, "markeringen sparar körningens id")
        // Through the file's own coding, as after a restart.
        let file = try JSONDecoder().decode(DraftFile.self, from: JSONEncoder().encode(DraftFile(tools: ["s1": snapshot])))
        return (try #require(file.tools["s1"]), sent)
    }

    @Test func enKörningSomVarPåVägNärFlimmerAvslutadesHämtasNärProjektetÖppnas() async throws {
        let server = RunServer("k1e-runs-done")
        let (snapshot, runId) = try await quitDuringRun(server)
        #expect(server.call { server.sentRunIds } == [runId], "idet skickades till en server som sparar körningar")

        let shelf = ScreenplayToolShelf()
        shelf.restore(["s1": snapshot])
        let memory = shelf.memory(for: "s1")
        #expect(memory.isRunning("arcs"), "räknas som på väg medan servern tillfrågas: ett andra tryck kör inget")
        #expect(memory.errors["dramaturg"] == nil, "inget Avbröts innan servern har svarat")
        await shelf.recoverRuns(api: server.api, projectId: "p1", schedule: [])
        #expect(memory.result("arcs", as: EmotionalArcsAnalysis.self)?.arcs.first?.name == "Anna", "resultatet landar i verktygets minne")
        #expect(!memory.isRunning("arcs") && memory.errors["dramaturg"] == nil)
        #expect(memory.snapshot.results["arcs"] != nil && memory.snapshot.runs.isEmpty, "och sparas i filen, utan markering")
        #expect(server.call { server.analyses } == 1, "modellen kördes inte igen")
        #expect(server.call { server.runQueries }.first?.contains(runId) == true)
    }

    @Test func enKörningSomMisslyckadesPåServernVisarFelet() async throws {
        let server = RunServer("k1e-runs-failed")
        let (snapshot, runId) = try await quitDuringRun(server)
        server.call { server.runs[runId] = (status: "failed", json: #"{"error":"Failed to parse AI analysis","code":"ai_response_unreadable"}"#) }
        let shelf = ScreenplayToolShelf()
        shelf.restore(["s1": snapshot])
        await shelf.recoverRuns(api: server.api, projectId: "p1", schedule: [])
        let memory = shelf.memory(for: "s1")
        #expect(memory.errors["dramaturg"] == "Modellens svar gick inte att tolka. Försök igen.")
        #expect(memory.result("arcs", as: EmotionalArcsAnalysis.self) == nil && !memory.isRunning("arcs"))
    }

    @Test func avbrötsBaraNärServernInteKännerKörningen() async throws {
        // A run that never reached the server (it does not know the id).
        let server = RunServer("k1e-runs-unknown")
        let (snapshot, runId) = try await quitDuringRun(server)
        server.call { server.runs[runId] = nil }
        let shelf = ScreenplayToolShelf()
        shelf.restore(["s1": snapshot])
        await shelf.recoverRuns(api: server.api, projectId: "p1", schedule: [])
        #expect(shelf.memory(for: "s1").errors["dramaturg"] == "Avbröts när fönstret stängdes, innan svaret kom.")

        // Still on its way on the server: asked again, and then it lands.
        let slow = RunServer("k1e-runs-running")
        let (slowSnapshot, _) = try await quitDuringRun(slow)
        slow.call { slow.runningReads = 2 }
        let again = ScreenplayToolShelf()
        again.restore(["s1": slowSnapshot])
        await again.recoverRuns(api: slow.api, projectId: "p1", schedule: [.milliseconds(5), .milliseconds(5), .milliseconds(5)])
        #expect(again.memory(for: "s1").result("arcs", as: EmotionalArcsAnalysis.self) != nil)
        #expect(slow.call { slow.runQueries }.count == 3)
    }

    @Test func enGammalServerFårIngetIdOchGerAvbröts() async throws {
        let server = RunServer("k1e-runs-old-server", old: true)
        let (snapshot, _) = try await quitDuringRun(server)
        #expect(server.call { server.sentRunIds } == [nil], "fältet en gammal server inte känner skickas inte")
        #expect(server.call { server.analyses } == 1)
        let shelf = ScreenplayToolShelf()
        shelf.restore(["s1": snapshot])
        await shelf.recoverRuns(api: server.api, projectId: "p1", schedule: [])
        #expect(shelf.memory(for: "s1").errors["dramaturg"] == "Avbröts när fönstret stängdes, innan svaret kom.")
        #expect(server.call { server.runQueries }.isEmpty, "en server utan körningar tillfrågas inte")

        // A file from before run ids (a running run without an id) never came, as before.
        let older = ScreenplayToolShelf()
        older.restore(["s1": ToolMemorySnapshot(running: ["overview"])])
        #expect(older.memory(for: "s1").errors["dramaturg"] == "Avbröts när fönstret stängdes, innan svaret kom.")
        #expect(older.awaitingServer.isEmpty)
    }

    @Test func dramaturgchattensSvarLandarMedSinFrågaOchFältetTöms() async throws {
        let server = RunServer("k1e-runs-chat")
        let (snapshot, _) = try await quitDuringRun(server, key: "rewriteChat", message: "Kortare, tack")
        #expect(snapshot.runs["rewriteChat"]?.message == "Kortare, tack")
        let drafts = DraftBook()
        drafts[.rewriteChat(scriptId: "s1")] = "Kortare, tack"
        let shelf = ScreenplayToolShelf()
        shelf.restore(["s1": snapshot])
        await shelf.recoverRuns(api: server.api, projectId: "p1", drafts: drafts, schedule: [])
        let memory = shelf.memory(for: "s1")
        #expect(memory.rewriteTurns.map(\.content) == ["Kortare, tack", "Så här"])
        #expect(memory.rewriteTurns.map(\.role) == [.user, .assistant])
        #expect(drafts[.rewriteChat(scriptId: "s1")] == "", "fältet töms som efter ett svar som kom")
        #expect(memory.errors["rewrite"] == nil)
    }

    @Test @concurrent nonisolated func projektfönstretFrågarServernNärDetÖppnas() async throws {
        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        #expect(session.contains("shelf.recoverRuns(api: api, projectId: projectId, drafts: drafts)"))
        let dramaturg = try AppSource.read("App/Sources/ScreenplayTools/DramaturgPanel.swift")
        #expect(dramaturg.components(separatedBy: "clientRunId: $0").count - 1 == 8, "alla åtta analyser skickar körningens id")
        let rewrite = try AppSource.read("App/Sources/ScreenplayTools/ScriptRewritePanel.swift")
        #expect(rewrite.components(separatedBy: "clientRunId: $0").count - 1 == 2)
        #expect(rewrite.contains(#"memory.run("rewriteChat", message: send.text)"#))
    }
}
