import Foundation
import Testing
@testable import SparkKit

/// The shot suggestions and the relationship graph are long
/// paid JSON calls. The app waits longer than the server (200 s against its 180 s for the model),
/// and a try after a lost answer sends the same `clientRunId`, which a server that keeps runs
/// answers with the saved answer: one charge. The server's side is videoproducer
/// test/suggestion-runs-db.test.ts.
///
/// Against main: the requests had URLSession's 60 s, `analyzeShotSuggestions` took no
/// `clientRunId`, the relationship graph sent none, and `PaidRunIds` did not exist.
@MainActor
@Suite struct PaidRunTests {
    /// A server that keeps runs by id, as lib/tool-runs.ts does: the first request with an id
    /// "calls the model" (counted), later ones with the same id get the saved answer. It can lose
    /// the answer of the first (the client's time limit) or say 409 while it is still on its way.
    final class RunServer: @unchecked Sendable {
        private let lock = NSLock()
        private var models = 0
        private var saved: Set<String> = []
        /// What the next requests with a new id do, in order (then: answer).
        var firstAnswers: [String] = []
        /// How many times an id that is still running is answered 409 before its answer is there.
        var stillRunning = 0
        var flags = #"{"toolRunIds":true,"suggestionRunIds":true}"#
        var server: HeldStubProtocol.Server!

        init(_ host: String) {
            server = HeldStubProtocol.serve(host) { [unowned self] request, body in self.answer(request, body) }
        }

        var modelCalls: Int { lock.withLock { models } }

        private func answer(_ request: URLRequest, _ body: Data?) -> HeldStubProtocol.Reply {
            let path = request.url?.path() ?? ""
            if path == "/api/auth/me" {
                return .init(200, #"{"data":{"id":"u1","email":"a@b.test","name":"Anna","avatarUrl":null},"server":"# + flags + "}")
            }
            let json = (body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
            let answer = path.hasSuffix("/suggestions/analyze")
                ? #"{"data":[{"id":"sug-1","type":"missing_shot","severity":"high","title":"En total","description":"Köket saknar en."}]}"#
                : #"{"data":{"characters":["ANNA","BO"],"relationships":[{"from":"ANNA","to":"BO","type":"family","description":"Syskon"}]}}"#
            return lock.withLock {
                guard let id = json["clientRunId"] as? String else {
                    models += 1
                    return .init(200, answer)
                }
                if saved.contains(id) {
                    if stillRunning > 0 { stillRunning -= 1; return .init(409, #"{"error":"This run is still on its way","code":"run_in_progress"}"#) }
                    return .init(200, answer)
                }
                models += 1
                saved.insert(id)
                let first = firstAnswers.isEmpty ? "answer" : firstAnswers.removeFirst()
                switch first {
                case "lost": return .init(0, "", fail: .timedOut)
                case "refused": return .init(500, #"{"error":"Failed to parse AI response as JSON","code":"ai_response_unreadable"}"#)
                default: return .init(200, answer)
                }
            }
        }

        func runIds(_ call: String) -> [String?] { server.bodies(call).map { $0["clientRunId"] as? String } }
    }

    /// What the calls send the model: the scenes' shots (`PaidRunInput.shotSuggestions`) and the screenplay.
    static let shotsV1 = "Köket\u{1E}sh1\u{1F}1A\u{1F}Anna öppnar dörren"
    static let shotsV2 = "Köket\u{1E}sh1\u{1F}1A\u{1F}Anna öppnar fönstret"
    static let script = "ANNA\nHej, Bo."

    static let suggestions = "POST /api/projects/p1/suggestions/analyze"
    static let relationships = "POST /api/projects/p1/screenplay/analyze-relationships"

    @Test func theLongPaidCallsWaitLongerThanTheServerDoes() async throws {
        let fake = RunServer("fix2-paid-timeout")
        let api = fake.server.api
        _ = try await api.analyzeShotSuggestions(projectId: "p1", sceneIds: ["s1"], clientRunId: "11111111-1111-4111-8111-111111111111")
        _ = try await api.analyzeRelationships(projectId: "p1", content: "ANNA\nHej, Bo.", clientRunId: "22222222-2222-4222-8222-222222222222")
        let timeouts = Dictionary(fake.server.requests.map { ("\($0.request.httpMethod ?? "") \($0.request.url?.path() ?? "")", $0.request.timeoutInterval) },
                                  uniquingKeysWith: { a, _ in a })
        #expect((timeouts[Self.suggestions] ?? 0) >= 190, "longer than the server's 180 s: \(timeouts)")
        #expect((timeouts[Self.relationships] ?? 0) >= 190, "longer than the server's 180 s: \(timeouts)")
        #expect(PaidCallTimeout.seconds > 180)
        #expect((timeouts["GET /api/auth/me"] ?? 0) == 60, "other requests keep URLSession's own limit")
    }

    @Test func aLostAnswerIsAskedForAgainWithTheSameIdAndPaidOnce() async throws {
        let fake = RunServer("fix2-paid-lost")
        fake.firstAnswers = ["lost"]
        let api = fake.server.api
        let runs = PaidRunIds()
        await #expect(throws: (any Error).self) {
            _ = try await runs.run("suggestions:s1", input: Self.shotsV1) { id in try await api.analyzeShotSuggestions(projectId: "p1", sceneIds: ["s1"], clientRunId: id) }
        }
        // The user presses Analysera again: the same id, the server's saved answer.
        let result = try await runs.run("suggestions:s1", input: Self.shotsV1) { id in try await api.analyzeShotSuggestions(projectId: "p1", sceneIds: ["s1"], clientRunId: id) }
        #expect(result.map(\.id) == ["sug-1"])
        let ids = fake.runIds(Self.suggestions)
        #expect(ids.count == 2)
        #expect(ids[0] != nil && ids[0] == ids[1], "the try after the lost answer sends the same clientRunId")
        #expect(fake.modelCalls == 1, "one call to the model: one charge")

        // It has its answer: the next run is a new one (and paid).
        _ = try await runs.run("suggestions:s1", input: Self.shotsV1) { id in try await api.analyzeShotSuggestions(projectId: "p1", sceneIds: ["s1"], clientRunId: id) }
        let after = fake.runIds(Self.suggestions)
        #expect(after.count == 3 && after[2] != after[1])
        #expect(fake.modelCalls == 2)
        // Other scenes are another question: never the same id.
        #expect(runs.id(for: "suggestions:s2", input: Self.shotsV1) != runs.id(for: "suggestions:s1", input: Self.shotsV1))
    }

    /// fix1's 1b rule: a run's id holds only for the same input. A shot edited after a lost answer
    /// is another question: a new id, and the model is asked (and paid) again. The same input
    /// gets the saved answer with no new call.
    @Test func changedInputAfterALostAnswerIsANewRunAndTheSameInputIsNot() async throws {
        let fake = RunServer("fix2-paid-input")
        fake.firstAnswers = ["lost"]
        let api = fake.server.api
        let runs = PaidRunIds()
        await #expect(throws: (any Error).self) {
            _ = try await runs.run("suggestions:s1", input: Self.shotsV1) { id in try await api.analyzeShotSuggestions(projectId: "p1", sceneIds: ["s1"], clientRunId: id) }
        }
        // A shot was changed meanwhile: a new run.
        _ = try await runs.run("suggestions:s1", input: Self.shotsV2) { id in try await api.analyzeShotSuggestions(projectId: "p1", sceneIds: ["s1"], clientRunId: id) }
        let ids = fake.runIds(Self.suggestions)
        #expect(ids.count == 2 && ids[0] != nil && ids[1] != nil && ids[0] != ids[1], "changed shots: a new clientRunId")
        #expect(fake.modelCalls == 2, "and a new model call")

        // The same input after a lost answer: the same id, the saved answer, no new call.
        fake.firstAnswers = ["lost"]
        await #expect(throws: (any Error).self) {
            _ = try await runs.run("relationships", input: Self.script) { id in try await api.analyzeRelationships(projectId: "p1", content: Self.script, clientRunId: id) }
        }
        _ = try await runs.run("relationships", input: Self.script) { id in try await api.analyzeRelationships(projectId: "p1", content: Self.script, clientRunId: id) }
        let graph = fake.runIds(Self.relationships)
        #expect(graph.count == 2 && graph[0] == graph[1])
        #expect(fake.modelCalls == 3, "the same screenplay: no new call")
        // A changed screenplay is a new question too.
        #expect(runs.id(for: "relationships", input: Self.script + " Han går.") != runs.id(for: "relationships", input: Self.script))
        #expect(PaidRunInput.digest(Self.shotsV1) == PaidRunInput.digest(Self.shotsV1) && PaidRunInput.digest(Self.shotsV1) != PaidRunInput.digest(Self.shotsV2))
    }

    @Test func theRelationshipGraphSendsItsIdAndATryAfterALostAnswerPaysNothing() async throws {
        let fake = RunServer("fix2-paid-graph")
        fake.firstAnswers = ["lost"]
        let api = fake.server.api
        let runs = PaidRunIds()
        await #expect(throws: (any Error).self) {
            _ = try await runs.run("relationships", input: Self.script) { id in try await api.analyzeRelationships(projectId: "p1", content: "ANNA\nHej, Bo.", clientRunId: id) }
        }
        let graph = try await runs.run("relationships", input: Self.script) { id in try await api.analyzeRelationships(projectId: "p1", content: "ANNA\nHej, Bo.", clientRunId: id) }
        #expect(graph.relationships.count == 1)
        let ids = fake.runIds(Self.relationships)
        #expect(ids.count == 2 && ids[0] != nil && ids[0] == ids[1])
        #expect(fake.modelCalls == 1)
    }

    @Test func aRunStillOnItsWayIsWaitedOutWithTheSameId() async throws {
        let fake = RunServer("fix2-paid-409")
        fake.firstAnswers = ["lost"]
        let api = fake.server.api
        let runs = PaidRunIds()
        let pauses = PauseLog()
        runs.sleep = { pauses.add($0) }
        await #expect(throws: (any Error).self) {
            _ = try await runs.run("suggestions:all", input: Self.shotsV1) { id in try await api.analyzeShotSuggestions(projectId: "p1", clientRunId: id) }
        }
        fake.stillRunning = 2
        let result = try await runs.run("suggestions:all", input: Self.shotsV1) { id in try await api.analyzeShotSuggestions(projectId: "p1", clientRunId: id) }
        #expect(result.count == 1)
        #expect(pauses.all == [.seconds(2), .seconds(4)], "asked again after 2 and 4 s")
        let ids = fake.runIds(Self.suggestions)
        #expect(ids.count == 4 && Set(ids.compactMap { $0 }).count == 1, "every try has the same id")
        #expect(fake.modelCalls == 1)
    }

    @Test func aRefusalIsTheRunsAnswerAndLetsTheIdGo() async throws {
        let fake = RunServer("fix2-paid-refused")
        fake.firstAnswers = ["refused"]
        let api = fake.server.api
        let runs = PaidRunIds()
        await #expect(throws: APIError.self) {
            _ = try await runs.run("suggestions:s1", input: Self.shotsV1) { id in try await api.analyzeShotSuggestions(projectId: "p1", sceneIds: ["s1"], clientRunId: id) }
        }
        _ = try await runs.run("suggestions:s1", input: Self.shotsV1) { id in try await api.analyzeShotSuggestions(projectId: "p1", sceneIds: ["s1"], clientRunId: id) }
        let ids = fake.runIds(Self.suggestions)
        #expect(ids.count == 2 && ids[0] != ids[1], "a new try after a refusal is a new run (the saved refusal is not given again)")
    }

    @Test func anOlderServerGetsNoId() async throws {
        let fake = RunServer("fix2-paid-old")
        fake.flags = #"{"toolRunIds":true}"#
        let api = fake.server.api
        _ = try await PaidRunIds().run("suggestions:s1", input: Self.shotsV1) { id in try await api.analyzeShotSuggestions(projectId: "p1", sceneIds: ["s1"], clientRunId: id) }
        #expect(fake.runIds(Self.suggestions) == [nil], "a server without suggestionRunIds refuses the field: none is sent")
        #expect(fake.server.bodies(Self.suggestions).first?["sceneIds"] as? [String] == ["s1"])
        #expect(try JSONDecoder().decode(ServerRunFlags.self, from: Data(#"{"workflowCancel":true,"suggestionRunIds":"yes"}"#.utf8))
                == ServerRunFlags(workflowCancel: true, suggestionRunIds: nil))
    }

    final class PauseLog: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Duration] = []
        func add(_ d: Duration) { lock.withLock { list.append(d) } }
        var all: [Duration] { lock.withLock { list } }
    }
}
