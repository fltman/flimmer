import Foundation
import Testing
@testable import SparkKit

/// The Copilot shows a turn once, by the server's id, and a send that failed
/// after the server had kept the turn is not sent a second time: the history is read again, the
/// turn is shown and the field emptied. When the server does not have it, the text stays.
///
/// To a server that keeps turn ids (`server.copilotClientTurnId`) every send carries the
/// draft's `clientTurnId`, the same after a failure; a turn is found again by it; the history is
/// read newest first with a cursor; a 409 `turn_in_progress` waits for the earlier send's reply.
/// An older server (no flag, and a field it does not know is refused) gets no id and the old
/// order, and the match by text. The server's side is videoproducer test/copilot-turns-db.test.ts.
@MainActor
@Suite(.swedish) struct CopilotDedupeTests {
    /// A Copilot server of its own (StubProtocol, one host per test), counting the calls.
    final class FakeCopilot: @unchecked Sendable {
        private let lock = NSLock()
        private var chats = 0
        private var histories = 0
        /// The rows the history answers with, as the server's JSON.
        var rows: [String] = []
        /// What a chat does: answer, or fail after (or before) the server kept the turn.
        var chatFails = false
        var keepsTurnOnFailure = true
        let host: String

        init(_ host: String) {
            self.host = host
            StubProtocol.setHandler({ [unowned self] request in self.handle(request) }, host: host)
        }

        var chatCalls: Int { lock.withLock { chats } }
        var historyCalls: Int { lock.withLock { histories } }

        func row(_ id: String, _ role: String, _ content: String, at: String = "2099-01-01T10:00:00.000Z") -> String {
            #"{"id":"\#(id)","role":"\#(role)","content":"\#(content)","actions":[],"executedActions":[],"timestamp":"\#(at)"}"#
        }

        private func handle(_ request: URLRequest) -> (Int, String) {
            let path = request.url?.path() ?? ""
            if path.hasSuffix("/copilot/history") {
                return lock.withLock {
                    histories += 1
                    return (200, #"{"data":["# + rows.joined(separator: ",") + "]}")
                }
            }
            if path.hasSuffix("/copilot/chat") {
                return lock.withLock {
                    chats += 1
                    let n = rows.count
                    if !chatFails || keepsTurnOnFailure {
                        rows.append(row("u\(n)", "user", "Gör tre varianter"))
                        rows.append(row("a\(n)", "assistant", "Här är tre"))
                    }
                    return chatFails ? (502, #"{"error":"Bad gateway"}"#) : (200, #"{"data":{"message":"Här är tre","actions":[]}}"#)
                }
            }
            return (404, #"{"error":"not found"}"#)
        }

        var api: APIClient {
            APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                      session: StubProtocol.session)
        }
    }

    static let context = CopilotContext(projectId: "p1", projectName: nil, activeSceneId: nil, activeSceneName: nil,
                                        selectedNodeIds: [], viewMode: nil, shotCount: nil, sceneCount: nil)

    @Test func tvåTurerMedSammaIdBlirEn() async {
        let a = CopilotMessage(id: "m1", role: "user", content: "Hej")
        let b = CopilotMessage(id: "m2", role: "assistant", content: "Hej själv")
        let again = CopilotMessage(id: "m1", role: "user", content: "Hej")
        #expect(CopilotTurns.deduplicated([a, b, again, b]).map(\.id) == ["m1", "m2"])
        let same = CopilotMessage(id: "m3", role: "user", content: "Hej")
        #expect(CopilotTurns.deduplicated([a, same]).count == 2, "samma text med ett annat id är en egen tur")

        // A history that has a turn twice is shown with it once.
        let server = FakeCopilot("k1d-copilot-dup")
        server.rows = [server.row("m1", "user", "Hej"), server.row("m2", "assistant", "Hej själv"), server.row("m1", "user", "Hej")]
        let model = CopilotModel(api: server.api, projectId: "p1", drafts: DraftBook())
        await model.loadHistory()
        #expect(model.messages.map(\.id) == ["m1", "m2"])
        #expect(model.messages.first?.timestamp != nil, "historikens tid läses")
    }

    @Test func ettFelDärServernRedanHarTurenGerEnTurOchEttTomtFält() async {
        let server = FakeCopilot("k1d-copilot-kept")
        server.rows = [server.row("m1", "user", "Gör tre varianter", at: "2000-01-01T10:00:00.000Z"),
                       server.row("m2", "assistant", "Förra svaret", at: "2000-01-01T10:00:01.000Z")]
        let drafts = DraftBook()
        let model = CopilotModel(api: server.api, projectId: "p1", drafts: drafts)
        await model.loadHistory()
        server.chatFails = true                                   // the answer is lost after the server kept the turn
        drafts[.copilot] = "Gör tre varianter"
        let reply = await model.send(context: Self.context)
        #expect(server.chatCalls == 1)
        #expect(reply?.content == "Här är tre", "svaret som servern sparade visas")
        #expect(model.messages.filter { $0.content == "Gör tre varianter" }.count == 2, "den gamla frågan och den nya, en gång var")
        #expect(model.messages.map(\.id) == ["m1", "m2", "u2", "a2"])
        #expect(drafts[.copilot] == "" && model.error == nil && drafts.error(for: .copilot) == nil, "fältet töms som efter en lyckad sändning")
        // A new Skicka has nothing to send: the server is not asked twice.
        #expect(await model.send(context: Self.context) == nil)
        #expect(server.chatCalls == 1, "ingen andra sändning")
    }

    @Test func ettFelDärServernInteHarTurenLämnarTextenKvar() async {
        let server = FakeCopilot("k1d-copilot-lost")
        // An old turn with the same text: it is not this send's.
        server.rows = [server.row("m1", "user", "Gör tre varianter", at: "2000-01-01T10:00:00.000Z"),
                       server.row("m2", "assistant", "Förra svaret", at: "2000-01-01T10:00:01.000Z")]
        let drafts = DraftBook()
        let model = CopilotModel(api: server.api, projectId: "p1", drafts: drafts)
        server.chatFails = true
        server.keepsTurnOnFailure = false
        drafts[.copilot] = "Gör tre varianter"
        #expect(await model.send(context: Self.context) == nil)
        #expect(server.chatCalls == 1 && server.historyCalls >= 1, "historiken lästes efter felet")
        #expect(drafts[.copilot] == "Gör tre varianter" && model.error != nil && drafts.error(for: .copilot) != nil)
        #expect(model.messages.isEmpty, "inget visas som skickat")
        // Even without the history read first, an old turn of the same text is not taken for this one.
        let old = CopilotMessage(id: "m1", role: "user", content: "Gör tre varianter")
        #expect(CopilotTurns.landed("Gör tre varianter", in: [old], before: [old], sentAt: Date()) == nil)
        var dated = old
        dated.timestamp = Date(timeIntervalSince1970: 946_720_800)
        #expect(CopilotTurns.landed("Gör tre varianter", in: [dated], before: [], sentAt: Date()) == nil, "äldre än sändningen")
        dated.timestamp = Date()
        #expect(CopilotTurns.landed("Gör tre varianter", in: [dated], before: [], sentAt: Date())?.id == "m1")
        #expect(CopilotTurns.landed("Något annat", in: [dated], before: [], sentAt: Date()) == nil)

        // The model is SparkKit's, so the app's panel cannot keep its own copy of the round.
        let panel = try? await AppSource.load("App/Sources/Creative/CopilotPanel.swift")
        #expect(panel?.contains("final class CopilotModel") == false)
    }

    // MARK: Turn ids

    /// A server with turn ids: it says so in /auth/me, keeps turns by `clientTurnId` (the same id
    /// again runs nothing), gives ids in its answer and the history newest first with a cursor.
    /// `old`: a server from before, which says nothing and refuses the field as unknown.
    final class TurnServer: @unchecked Sendable {
        private let lock = NSLock()
        let host: String
        let old: Bool
        /// The conversation, oldest first: (id, role, content, clientTurnId, timestamp).
        var rows: [(id: String, role: String, content: String, turn: String?, at: String)] = []
        var chats = 0
        /// The `clientTurnId` of every chat request (nil: none in the body).
        var sentIds: [String?] = []
        /// The query of every history request.
        var historyQueries: [String] = []
        /// How the next chats go: answer, fail (502, with or without keeping the turn), or 409 while the turn waits.
        enum Next { case answer, failKeeping, failLosing, inProgress }
        var next: [Next] = []
        /// After this many history reads during a 409 wait, the reply is there (nil: never).
        var replyAfterReads: Int?
        /// The held question is let go (deleted) when the wait times out.
        var releasesTurn = false
        private var readsSince409 = 0
        private var held: String?

        init(_ host: String, old: Bool = false) {
            self.host = host
            self.old = old
            StubProtocol.setHandler({ [unowned self] request in self.handle(request) }, host: host)
        }

        func call<T>(_ body: () -> T) -> T { lock.withLock(body) }

        private func json(_ r: (id: String, role: String, content: String, turn: String?, at: String)) -> String {
            let turn = old ? "" : (r.turn.map { #","clientTurnId":"\#($0)""# } ?? #","clientTurnId":null"#)
            return #"{"id":"\#(r.id)","role":"\#(r.role)","content":"\#(r.content)","actions":[],"executedActions":[],"timestamp":"\#(r.at)"\#(turn)}"#
        }

        private func stamp(_ n: Int) -> String { String(format: "2099-01-01T10:%02d:%02d.000Z", (n / 60) % 60, n % 60) }

        private func handle(_ request: URLRequest) -> (Int, String) {
            let path = request.url?.path() ?? ""
            let query = request.url?.query() ?? ""
            return lock.withLock {
                if path == "/api/auth/me" {
                    let user = #"{"id":"u1","email":"a@b.test","name":"Anna","avatarUrl":null}"#
                    return (200, old ? #"{"data":\#(user)}"# : #"{"data":\#(user),"server":{"copilotClientTurnId":true}}"#)
                }
                if path.hasSuffix("/copilot/history") {
                    historyQueries.append(query)
                    if held != nil {
                        readsSince409 += 1
                        if let after = replyAfterReads, readsSince409 >= after, let turn = held {
                            rows.append((id: "a-\(turn)", role: "assistant", content: "Här är tre", turn: turn, at: stamp(rows.count)))
                            held = nil
                        } else if releasesTurn, readsSince409 >= 1, let turn = held {
                            rows.removeAll { $0.turn == turn }
                            held = nil
                        }
                    }
                    if old || query.isEmpty {
                        return (200, #"{"data":["# + rows.prefix(100).map(json).joined(separator: ",") + "]}")
                    }
                    // Newest first, 100 at a time, older than `before`.
                    var newest = Array(rows.reversed())
                    if let before = URLComponents(string: "x?" + query)?.queryItems?.first(where: { $0.name == "before" })?.value,
                       let at = newest.firstIndex(where: { $0.id == before }) {
                        newest = Array(newest[(at + 1)...])
                    }
                    let page = Array(newest.prefix(100))
                    let cursor = newest.count > 100 ? #""\#(page.last!.id)""# : "null"
                    return (200, #"{"data":["# + page.map(json).joined(separator: ",") + #"],"order":"newest","nextCursor":\#(cursor)}"#)
                }
                if path.hasSuffix("/copilot/chat") {
                    let body = (try? JSONSerialization.jsonObject(with: FakeShotServer.bodyData(request) ?? Data())) as? [String: Any] ?? [:]
                    let turn = body["clientTurnId"] as? String
                    if old, turn != nil { return (400, #"{"error":"Unknown field: clientTurnId.","code":"unknown_field","fields":["clientTurnId"]}"#) }
                    sentIds.append(turn)
                    let text = body["message"] as? String ?? ""
                    // The same id again: the kept turn, nothing run.
                    if let turn, let q = rows.first(where: { $0.turn == turn && $0.role == "user" }), let a = rows.first(where: { $0.turn == turn && $0.role == "assistant" }) {
                        return (200, #"{"data":{"message":"\#(a.content)","actions":[],"turnIds":{"user":"\#(q.id)","assistant":"\#(a.id)"},"clientTurnId":"\#(turn)","replayed":true}}"#)
                    }
                    chats += 1
                    let n = rows.count
                    switch next.isEmpty ? .answer : next.removeFirst() {
                    case .inProgress:
                        rows.append((id: "u\(n)", role: "user", content: text, turn: turn, at: stamp(n)))
                        held = turn
                        readsSince409 = 0
                        return (409, #"{"error":"This turn is still waiting for the model","code":"turn_in_progress","clientTurnId":"\#(turn ?? "")"}"#)
                    case .failLosing:
                        return (502, #"{"error":"Bad gateway"}"#)
                    case .failKeeping:
                        rows.append((id: "u\(n)", role: "user", content: text, turn: turn, at: stamp(n)))
                        rows.append((id: "a\(n)", role: "assistant", content: "Här är tre", turn: turn, at: stamp(n + 1)))
                        return (502, #"{"error":"Bad gateway"}"#)
                    case .answer:
                        rows.append((id: "u\(n)", role: "user", content: text, turn: turn, at: stamp(n)))
                        rows.append((id: "a\(n)", role: "assistant", content: "Här är tre", turn: turn, at: stamp(n + 1)))
                        if old { return (200, #"{"data":{"message":"Här är tre","actions":[]}}"#) }
                        return (200, #"{"data":{"message":"Här är tre","actions":[],"turnIds":{"user":"u\#(n)","assistant":"a\#(n)"}\#(turn.map { #","clientTurnId":"\#($0)""# } ?? "")}}"#)
                    }
                }
                return (404, #"{"error":"not found"}"#)
            }
        }

        var api: APIClient {
            APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                      session: StubProtocol.session)
        }
    }

    @Test func sammaTurIdEfterEttFelOchEttNyttIdFörEnNyText() async {
        let server = TurnServer("k1e-copilot-same-id")
        server.next = [.failLosing, .answer]
        let drafts = DraftBook()
        let model = CopilotModel(api: server.api, projectId: "p1", drafts: drafts)
        drafts[.copilot] = "Gör tre varianter"
        #expect(await model.send(context: Self.context) == nil, "det första försöket kom inte fram")
        #expect(drafts[.copilot] == "Gör tre varianter" && drafts.turn(for: .copilot) != nil, "texten och dess id finns kvar")
        // Saved with the draft: a restart sends the same id.
        let again = DraftBook()
        again.restore(drafts.saved)
        #expect(again.turn(for: .copilot) == drafts.turn(for: .copilot))
        let reply = await model.send(context: Self.context)
        #expect(reply?.content == "Här är tre")
        let ids = server.call { server.sentIds }
        #expect(ids.count == 2 && ids[0] != nil && ids[0] == ids[1], "samma tur, samma id: \(ids)")
        #expect(drafts[.copilot] == "" && drafts.turn(for: .copilot) == nil, "fältet töms och idet går med turen")
        // The turn is shown once, with the server's ids and the client's.
        #expect(model.messages.map(\.id) == ["u0", "a0"])
        #expect(model.messages.allSatisfy { $0.clientTurnId == ids[0] })
        // A new text is a new turn.
        drafts[.copilot] = "Något annat"
        _ = await model.send(context: Self.context)
        let third = server.call { server.sentIds }
        #expect(third.count == 3 && third[2] != nil && third[2] != third[0])
        // The history read again does not show a turn twice (by id or by client turn id).
        let copy = CopilotMessage(id: "lokal", role: "user", content: "Gör tre varianter", clientTurnId: ids[0])
        #expect(CopilotTurns.deduplicated(model.messages + [copy]).count == model.messages.count)
    }

    @Test func ettFelDärServernHarTurenHittasPåSittIdIntePåTexten() async {
        let server = TurnServer("k1e-copilot-found-by-id")
        // An old turn with the same text, and no time: only the id can tell them apart.
        server.rows = [(id: "m1", role: "user", content: "Gör tre varianter", turn: "gammal", at: "2099-01-01T09:00:00.000Z"),
                       (id: "m2", role: "assistant", content: "Förra svaret", turn: "gammal", at: "2099-01-01T09:00:01.000Z")]
        server.next = [.failKeeping]
        let drafts = DraftBook()
        let model = CopilotModel(api: server.api, projectId: "p1", drafts: drafts)
        await model.loadHistory()
        drafts[.copilot] = "Gör tre varianter"
        let reply = await model.send(context: Self.context)
        #expect(reply?.content == "Här är tre" && reply?.id == "a2")
        #expect(drafts[.copilot] == "" && model.error == nil)
        #expect(server.call { server.chats } == 1, "inget skickades en andra gång")
        let ids = server.call { server.sentIds }
        #expect(CopilotTurns.landed("Gör tre varianter", in: model.messages, before: [], sentAt: .distantPast, clientTurnId: ids[0])?.id == "u2")
        #expect(CopilotTurns.landed("Gör tre varianter", in: model.messages, before: [], sentAt: .distantPast, clientTurnId: "okänd") == nil)
    }

    @Test func historikenLäsesNyastFörstMedMarkör() async {
        let server = TurnServer("k1e-copilot-cursor")
        server.rows = (0..<150).map { i in (id: "r\(i)", role: i % 2 == 0 ? "user" : "assistant", content: "rad \(i)", turn: nil,
                                            at: String(format: "2099-01-01T10:%02d:%02d.000Z", i / 60, i % 60)) }
        let model = CopilotModel(api: server.api, projectId: "p1", drafts: DraftBook())
        await model.loadHistory()
        #expect(model.messages.count == 100)
        #expect(model.messages.first?.content == "rad 50" && model.messages.last?.content == "rad 149", "de 100 nyaste, äldst först i fönstret")
        #expect(model.olderCursor == "r50")
        await model.loadOlder()
        #expect(model.messages.count == 150)
        #expect(model.messages.map(\.content) == (0..<150).map { "rad \($0)" })
        #expect(model.olderCursor == nil, "inget äldre")
        let queries = server.call { server.historyQueries }
        #expect(queries.first?.contains("order=newest") == true)
        #expect(queries.last?.contains("before=r50") == true)
    }

    @Test func ett409VisarSnurranSkickarInteIgenOchSvaretLandarEfterEnLäsning() async {
        let server = TurnServer("k1e-copilot-409")
        server.next = [.inProgress]
        server.replyAfterReads = 2
        let drafts = DraftBook()
        let model = CopilotModel(api: server.api, projectId: "p1", drafts: drafts)
        model.waitSchedule = [.milliseconds(30), .milliseconds(30), .milliseconds(30), .milliseconds(30), .milliseconds(30)]
        drafts[.copilot] = "Gör tre varianter"
        let sending = Task { await model.send(context: Self.context) }
        // While it waits: the question with the spinner's line, and Skicka sends nothing.
        var waited = false
        for _ in 0..<200 where !waited {
            if model.pending?.state == .waiting { waited = true } else { try? await Task.sleep(for: .milliseconds(5)) }
        }
        #expect(waited, "väntar på svaret från förra försöket")
        #expect(model.pending?.line == "Svaret är på väg från förra försöket.")
        #expect(await model.send(context: Self.context) == nil, "Skicka gör inget för den turen")
        let reply = await sending.value
        #expect(reply?.content == "Här är tre")
        #expect(model.pending == nil && drafts[.copilot] == "" && model.error == nil)
        #expect(server.call { server.chats } == 1, "ingen ny sändning")
        #expect(model.messages.filter { $0.role == "assistant" }.count == 1)
    }

    @Test func enTimeoutEfter409GerRadenOchEttNyttIdNärServernFortfarandeHållerTuren() async {
        let server = TurnServer("k1e-copilot-409-timeout")
        server.next = [.inProgress]
        let drafts = DraftBook()
        let model = CopilotModel(api: server.api, projectId: "p1", drafts: drafts)
        model.waitSchedule = [.milliseconds(10), .milliseconds(10)]
        drafts[.copilot] = "Gör tre varianter"
        let first = drafts.turnId(for: .copilot, text: "Gör tre varianter")
        #expect(await model.send(context: Self.context) == nil)
        #expect(model.pending?.state == .timedOut(sameId: false))
        #expect(model.pending?.line == "Svaret kom inte fram. Skicka igen?")
        #expect(model.pending?.costNote?.contains("nytt anrop") == true, "ett nytt anrop kan kosta")
        #expect(drafts[.copilot] == "Gör tre varianter" && drafts.error(for: .copilot) == "Svaret kom inte fram. Skicka igen?")
        #expect(drafts.turn(for: .copilot) == nil, "servern håller turen: nästa sändning får ett nytt id")
        #expect(drafts.turnId(for: .copilot, text: "Gör tre varianter") != first)

        // A server that let the turn go: Skicka igen uses the same id.
        let released = TurnServer("k1e-copilot-409-released")
        released.next = [.inProgress]
        released.releasesTurn = true
        let drafts2 = DraftBook()
        let model2 = CopilotModel(api: released.api, projectId: "p1", drafts: drafts2)
        model2.waitSchedule = [.milliseconds(10), .milliseconds(10)]
        drafts2[.copilot] = "Gör tre varianter"
        #expect(await model2.send(context: Self.context) == nil)
        #expect(model2.pending?.state == .timedOut(sameId: true) && model2.pending?.costNote == nil)
        let held = drafts2.turn(for: .copilot)?.id
        #expect(await model2.send(context: Self.context)?.content == "Här är tre")
        let ids = released.call { released.sentIds }
        #expect(ids.count == 2 && ids[0] == held && ids[1] == held, "samma id")
        #expect(model2.pending == nil)
    }

    @Test func enGammalServerFårIngetIdDenGamlaOrdningenOchMatchningPåText() async {
        let server = TurnServer("k1e-copilot-old-server", old: true)
        server.rows = [(id: "m1", role: "user", content: "Hej", turn: nil, at: "2099-01-01T09:00:00.000Z"),
                       (id: "m2", role: "assistant", content: "Hej själv", turn: nil, at: "2099-01-01T09:00:01.000Z")]
        let drafts = DraftBook()
        let model = CopilotModel(api: server.api, projectId: "p1", drafts: drafts)
        await model.loadHistory()
        #expect(model.messages.map(\.id) == ["m1", "m2"] && model.olderCursor == nil)
        drafts[.copilot] = "Gör tre varianter"
        #expect(await model.send(context: Self.context)?.content == "Här är tre", "fältet en gammal server inte känner skickas inte")
        #expect(server.call { server.sentIds } == [nil])
        let queries = server.call { server.historyQueries }
        #expect(queries.allSatisfy { $0.isEmpty }, "historiken utan order och before")
        #expect(drafts.turn(for: .copilot) == nil, "inget id sparas för en gammal server")
        // The match by text is what finds a lost turn there.
        server.call { server.next = [.failKeeping] }
        drafts[.copilot] = "En till"
        #expect(await model.send(context: Self.context)?.content == "Här är tre")
        #expect(drafts[.copilot] == "" && server.call { server.chats } == 2)
    }
}
