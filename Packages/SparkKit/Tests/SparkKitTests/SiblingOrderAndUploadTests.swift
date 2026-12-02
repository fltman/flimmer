import Foundation
import Testing
@testable import SparkKit

// Two parts of the round trip to Jämmer: the model's order between steps and job calls within
// one turn, and the upload in chunks for audio over Jämmer's body limit. Jämmer is a fake on a
// loopback port; the limit is injected small, so no test needs 256 MB. Nothing here calls the
// Copilot or sends allowPaid: true.

/// Jämmer's operations as in `fakeJammerOperations`, plus `transcribe` (a job that changes the
/// document: one undo step there).
let orderedJammerOperations: JSONValue = {
    guard case .array(var ops)? = fakeJammerOperations["operations"] else { return fakeJammerOperations }
    ops.append(.object(["name": "transcribe", "description": "Transcribes the document (a job).",
                        "params": .object(["type": "object", "properties": .object([
                            "id": .object(["type": "string", "x-in": "path"]), "language": .object(["type": "string"])])]),
                        "paid": false, "undoable": true, "startsJob": true,
                        "call": .object(["method": "POST", "path": "/api/v1/documents/{id}/transcribe"])]))
    return .object(["operations": .array(ops)])
}()

/// What a scripted PUT does instead of storing the chunk and answering.
enum PutScript: Sendable {
    /// Answers this status; nothing is stored.
    case fail(Int)
    /// Stores the chunk, then answers 500: the answer is lost, the bytes arrived.
    case lostAnswer
}

actor ScriptedJammerState {
    var opened: [(name: String, body: Data, viaUpload: String?)] = []
    var stepBodies: [JSONValue] = []
    var uploads: [String: Data] = [:]
    var puts: [(offset: Int, count: Int)] = []
    var deletedUploads: [String] = []
    var deletedJobs: [String] = []
    var jobPolls = 0
    var uploadCounter = 0

    // The script.
    var putScripts: [Int: PutScript] = [:]
    var failEveryPut: Int?
    var putDelay: Duration = .zero
    var failingStep: String?
    var failRestore = false
    var jobStaysRunning = false

    func configure(_ change: @Sendable (isolated ScriptedJammerState) -> Void) { change(self) }

    func newUpload() -> String {
        uploadCounter += 1
        let id = "up-\(uploadCounter)"
        uploads[id] = Data()
        return id
    }

    func put(_ id: String, offset: Int, data: Data) -> AgentHTTPResponse {
        puts.append((offset, data.count))
        guard let have = uploads[id] else { return Self.error(404, "not_found", "No upload with id \(id).") }
        if let status = failEveryPut { return Self.error(status, "scripted", "always failing") }
        switch putScripts.removeValue(forKey: puts.count) {
        case .fail(let status)?: return Self.error(status, "scripted", "chunk \(puts.count) failed")
        case .lostAnswer?:
            if offset == have.count { uploads[id] = have + data }
            return Self.error(500, "internal", "answer lost")
        case nil: break
        }
        // Jämmer: offset must equal the bytes received so far.
        guard offset == have.count else {
            return Self.error(409, "not_available", "offset must be \(have.count) (the bytes received so far), not \(offset).")
        }
        uploads[id] = have + data
        return .json(.object(["upload": .object(["id": .string(id), "size": .number(Double(have.count + data.count))])]))
    }

    func open(name: String, body: Data, upload: String?) -> AgentHTTPResponse {
        var audio = body
        if let upload {
            guard let data = uploads.removeValue(forKey: upload) else { return Self.error(404, "not_found", "No upload with id \(upload).") }
            audio = data
        }
        opened.append((name, audio, upload))
        return .json(.object(["document": .object(["id": "doc-1", "duration": 0.2])]), status: 201)
    }

    func steps(_ json: JSONValue) -> AgentHTTPResponse {
        stepBodies.append(json)
        guard case .array(let steps)? = json["steps"] else { return Self.error(400, "bad_request", "no steps") }
        let failed = steps.firstIndex { $0["op"]?.stringValue == failingStep }
        let list: [JSONValue] = steps.enumerated().map { i, s in
            let status = failed.map { i < $0 ? "reverted" : i == $0 ? "failed" : "skipped" } ?? "done"
            var r: [String: JSONValue] = ["index": .number(Double(i)), "op": s["op"] ?? .null, "status": .string(status)]
            if i == failed { r["error"] = "Step went wrong." }
            return .object(r)
        }
        if let failed {
            return .json(.object(["error": .object(["code": "step_failed", "step": .number(Double(failed)),
                                                    "message": .string("Step \(failed) failed. Nothing was changed.")]),
                                  "results": .array(list)]), status: 422)
        }
        return .json(.object(["results": .array(list)]))
    }

    func poll() -> Int { jobPolls += 1; return jobPolls }
    func deleteUpload(_ id: String) { deletedUploads.append(id); uploads[id] = nil }
    func deleteJob(_ id: String) { deletedJobs.append(id) }

    static func error(_ status: Int, _ code: String, _ message: String) -> AgentHTTPResponse {
        .json(.object(["error": .object(["code": .string(code), "message": .string(message)])]), status: status)
    }
}

func startScriptedJammer(_ state: ScriptedJammerState) async throws -> FakeSibling {
    try await FakeSibling.start(appName: "Jammer") { r in
        let json = (try? JSONDecoder().decode(JSONValue.self, from: r.body)) ?? .null
        let parts = r.path.split(separator: "/").map(String.init)
        switch (r.method, r.path) {
        case ("GET", "/api/v1/operations"): return .json(orderedJammerOperations)
        case ("POST", "/api/v1/uploads"):
            let id = await state.newUpload()
            return .json(.object(["upload": .object(["id": .string(id), "size": 0])]), status: 201)
        case ("POST", "/api/v1/documents"):
            if r.header("content-type")?.hasPrefix("application/json") == true {
                return await state.open(name: json["name"]?.stringValue ?? "", body: Data(), upload: json["upload"]?.stringValue)
            }
            return await state.open(name: r.query["name"] ?? "", body: r.body, upload: nil)
        case ("POST", "/api/v1/documents/doc-1/steps"): return await state.steps(json)
        case ("POST", "/api/v1/documents/doc-1/restore"):
            if await state.failRestore {
                return ScriptedJammerState.error(422, "unprocessable", "No hum to remove.")
            }
            return .json(.object(["job": .object(["id": "job-r", "kind": "restore", "status": "running", "progress": 0])]), status: 202)
        case ("POST", "/api/v1/documents/doc-1/transcribe"):
            return .json(.object(["job": .object(["id": "job-t", "kind": "transcribe", "status": "queued", "progress": 0])]), status: 202)
        case ("POST", "/api/v1/documents/doc-1/export"):
            let body = await state.opened.last?.body ?? Data()
            return AgentHTTPResponse(status: 200, contentType: "audio/wav", body: body)
        default: break
        }
        if parts.count == 4, parts[0...2] == ["api", "v1", "uploads"] {
            let id = parts[3]
            switch r.method {
            case "PUT":
                let delay = await state.putDelay
                if delay > .zero { try? await Task.sleep(for: delay) }
                return await state.put(id, offset: Int(r.query["offset"] ?? "") ?? -1, data: r.body)
            case "GET":
                guard let data = await state.uploads[id] else { return ScriptedJammerState.error(404, "not_found", "No upload.") }
                return .json(.object(["upload": .object(["id": .string(id), "size": .number(Double(data.count))])]))
            case "DELETE":
                await state.deleteUpload(id)
                return .json(.object(["deleted": true]))
            default: break
            }
        }
        if parts.count == 4, parts[0...2] == ["api", "v1", "jobs"] {
            let id = parts[3]
            if r.method == "DELETE" {
                await state.deleteJob(id)
                return .json(.object(["job": .object(["id": .string(id), "status": "cancelled"])]))
            }
            _ = await state.poll()
            let running = await state.jobStaysRunning
            return .json(.object(["job": .object(["id": .string(id), "status": .string(running ? "running" : "done"),
                                                  "progress": .number(running ? 0.3 : 1), "result": .object(["ok": true])])]))
        }
        return ScriptedJammerState.error(404, "not_found", "No route \(r.method) \(r.path)")
    }
}

// MARK: - Grouping

@Suite struct SiblingCallOrderTests {
    let tools: SiblingToolSet = {
        struct L: Decodable { let operations: [SiblingOperation] }
        let ops = try! JSONDecoder().decode(L.self, from: AgentHTTPResponse.encodeJSON(orderedJammerOperations)).operations
        return SiblingToolSet(.jammer, ops)
    }()

    func call(_ id: String, _ op: String) -> SiblingCall { SiblingCall(id: id, tool: "jammer_\(op)") }

    /// The shape of a plan: `steps[a,b]` for a group, the call id alone for a call.
    func shape(_ plan: SiblingCallPlan) -> [String] {
        plan.segments.map { segment in
            switch segment {
            case .steps(let group): "steps[\(group.map(\.call.id).joined(separator: ","))]"
            case .call(let p): p.call.id
            }
        }
    }

    func plan(_ calls: [SiblingCall]) throws -> SiblingCallPlan {
        let (plans, unknown) = SiblingCallPlan.make(calls, tools: tools)
        #expect(unknown.isEmpty)
        #expect(plans.count == 1)
        return try #require(plans.first)
    }

    @Test func aJobBetweenStepsSplitsThemInTheModelsOrder() throws {
        let p = try plan([call("gain", "gain"), call("echo", "echo"), call("transcribe", "transcribe"), call("gain2", "gain")])
        #expect(shape(p) == ["steps[gain,echo]", "transcribe", "steps[gain2]"])
        #expect(p.undoSteps == 3, "two /steps requests and a job: three undo steps in Jämmer")
        #expect(p.planned.map(\.call.id) == ["gain", "echo", "transcribe", "gain2"])
    }

    @Test func onlyStepsAreOneRequest() throws {
        let p = try plan([call("a", "gain"), call("b", "echo"), call("c", "gain")])
        #expect(shape(p) == ["steps[a,b,c]"])
        #expect(p.undoSteps == 1)
    }

    @Test func onlyCallsStayApartInOrder() throws {
        let p = try plan([call("m", "measure_loudness"), call("r", "restore"), call("t", "transcribe")])
        #expect(shape(p) == ["m", "r", "t"])
        #expect(p.steps.isEmpty && p.calls.map(\.call.id) == ["m", "r", "t"])
        #expect(p.undoSteps == 2, "measuring changes nothing")
    }

    @Test func alternatingStepsAndCalls() throws {
        let p = try plan([call("1", "gain"), call("2", "restore"), call("3", "echo"), call("4", "measure_loudness"),
                          call("5", "gain"), call("6", "echo"), call("7", "transcribe")])
        #expect(shape(p) == ["steps[1]", "2", "steps[3]", "4", "steps[5,6]", "7"])
        #expect(p.undoSteps == 5)
    }

    @Test func aCallFirstAndLast() throws {
        let p = try plan([call("r", "restore"), call("g", "gain"), call("t", "transcribe")])
        #expect(shape(p) == ["r", "steps[g]", "t"])
    }

    @Test func unknownToolsComeBackApartAndDoNotSplitAGroup() {
        let (plans, unknown) = SiblingCallPlan.make([call("a", "gain"), SiblingCall(id: "x", tool: "jammer_nope"), call("b", "echo")],
                                                    tools: tools)
        #expect(unknown.map(\.id) == ["x"])
        #expect(plans.count == 1 && shape(plans[0]) == ["steps[a,b]"], "make leaves unknown tools out; run rejects such a turn before it starts")
    }

    @Test func emptyTurn() {
        let (plans, unknown) = SiblingCallPlan.make([], tools: tools)
        #expect(plans.isEmpty && unknown.isEmpty)
    }
}

// MARK: - Order and failures against a fake Jämmer

@Suite(.serialized, .swedish) struct SiblingOrderRoundTripTests {
    struct Setup {
        let fake: FakeSibling
        let state: ScriptedJammerState
        let directory: SiblingDirectory
        let tools: SiblingToolSet
        let source: URL
        func stop() { fake.stop(); try? FileManager.default.removeItem(at: source) }
    }

    func setUp() async throws -> Setup {
        let state = ScriptedJammerState()
        let fake = try await startScriptedJammer(state)
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [fake.port])
        let directory = SiblingDirectory.forTests()
        let tools = SiblingToolSet(sibling, try await directory.client(for: sibling).operations())
        return Setup(fake: fake, state: state, directory: directory, tools: tools, source: try sineWAV())
    }

    func roundTrip(_ s: Setup, _ timeline: FakeTimeline) -> SiblingRoundTrip {
        let source = s.source
        return SiblingRoundTrip(editing: timeline, projectId: "p1", directory: s.directory) { _ in (source, false) }
    }

    /// The requests after discovery, without the status probes and the operations list.
    func requests(_ s: Setup) async -> [String] {
        await s.fake.log.paths.filter { !$0.hasSuffix("/api/v1/status") && !$0.hasSuffix("/api/v1/operations") }
    }

    @Test func stepsJobStepsRunInTheModelsOrder() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let timeline = FakeTimeline()
        let calls = [SiblingCall(id: "c1", tool: "jammer_gain", args: ["db": 6]),
                     SiblingCall(id: "c2", tool: "jammer_echo", args: ["delay": 0.3]),
                     SiblingCall(id: "c3", tool: "jammer_transcribe", args: ["id": "selected-clip", "language": "sv-SE"]),
                     SiblingCall(id: "c4", tool: "jammer_gain", args: ["db": -2])]
        let outcome = await roundTrip(s, timeline).run(calls, tools: s.tools, clip: original(), allowPaid: false)

        #expect(await requests(s) == [
            "POST /api/v1/documents",
            "POST /api/v1/documents/doc-1/steps",
            "POST /api/v1/documents/doc-1/transcribe",
            "GET /api/v1/jobs/job-t",
            "POST /api/v1/documents/doc-1/steps",
            "POST /api/v1/documents/doc-1/export",
        ], "steps, the job to its end, the steps after it, then the export")
        let steps = await s.state.stepBodies
        #expect(steps.map { $0["steps"] } == [
            .array([.object(["op": "gain", "params": .object(["db": 6])]), .object(["op": "echo", "params": .object(["delay": 0.3])])]),
            .array([.object(["op": "gain", "params": .object(["db": -2])])]),
        ])
        #expect(steps.allSatisfy { $0["allowPaid"] == false })
        #expect(outcome.results.map(\.id) == ["c1", "c2", "c3", "c4"])
        #expect(outcome.results.map { $0.result["status"] } == ["done", "done", nil, "done"])
        #expect(outcome.results[2].result["job"]?["status"] == "done")
        #expect(outcome.take != nil && !outcome.cancelled)
        #expect(outcome.summary.contains("I Jämmer blev det 3 ångringssteg."))
        #expect(await s.state.opened.first?.viaUpload == nil, "below the limit: one request")
    }

    /// A job fails between two groups: what ran is reported done, the rest skipped, and
    /// nothing comes back to the timeline.
    @Test func aFailedJobStopsTheTurn() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.state.configure { $0.failRestore = true }
        let timeline = FakeTimeline()
        let calls = [SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 3]),
                     SiblingCall(id: "r", tool: "jammer_restore", args: ["kind": "dehum"]),
                     SiblingCall(id: "e", tool: "jammer_echo", args: ["delay": 0.2])]
        let outcome = await roundTrip(s, timeline).run(calls, tools: s.tools, clip: original(), allowPaid: false)

        #expect(await requests(s) == ["POST /api/v1/documents", "POST /api/v1/documents/doc-1/steps",
                                      "POST /api/v1/documents/doc-1/restore"], "nothing after the failure")
        #expect(outcome.results.map { $0.result["status"] } == ["done", "failed", "skipped"])
        #expect(outcome.results[1].result["error"]?.stringValue?.contains("No hum to remove.") == true)
        #expect(outcome.results[2].result["reason"] == "an earlier call failed")
        #expect(outcome.take == nil)
        #expect(await timeline.uploads.isEmpty)
        #expect(outcome.summary.contains("Det som hann köras (gain) finns kvar i dokumentet ”Flimmer – Repliken” i Jämmer"))
    }

    /// A step fails inside a group: Jämmer applied nothing of it, and says so per step.
    @Test func aFailedStepRevertsItsGroupAndSkipsTheRest() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.state.configure { $0.failingStep = "echo" }
        let calls = [SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 3]),
                     SiblingCall(id: "e", tool: "jammer_echo", args: ["delay": 0.5]),
                     SiblingCall(id: "r", tool: "jammer_restore", args: ["kind": "dehum"]),
                     SiblingCall(id: "g2", tool: "jammer_gain", args: ["db": 1])]
        let outcome = await roundTrip(s, FakeTimeline()).run(calls, tools: s.tools, clip: original(), allowPaid: false)

        #expect(await requests(s) == ["POST /api/v1/documents", "POST /api/v1/documents/doc-1/steps"])
        #expect(outcome.results.map { $0.result["status"] } == ["reverted", "failed", "skipped", "skipped"])
        #expect(outcome.results[1].result["error"] == "Step went wrong.")
        #expect(outcome.results[0].result["reason"]?.stringValue?.contains("nothing of it was applied") == true)
        #expect(outcome.take == nil)
        #expect(outcome.summary.contains("Step 1 failed"))
    }

    /// Cancelled while a job runs: the job is cancelled in Jämmer too.
    @Test func cancellingDuringAJobCancelsItInJammer() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.state.configure { $0.jobStaysRunning = true }
        let rt = roundTrip(s, FakeTimeline())
        let tools = s.tools
        let task = Task {
            await rt.run([SiblingCall(id: "t", tool: "jammer_transcribe"), SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 1])],
                         tools: tools, clip: original(), allowPaid: false)
        }
        try await waitUntil { await s.state.jobPolls >= 1 }
        task.cancel()
        let outcome = await task.value
        #expect(outcome.cancelled)
        #expect(outcome.results.map { $0.result["status"] } == ["canceled", "canceled"])
        #expect(await s.state.deletedJobs == ["job-t"])
        #expect(await s.state.stepBodies.isEmpty, "nothing after the cancel")
        #expect(outcome.take == nil)
    }
}

/// Polls `condition` every 10 ms for up to 5 s.
/// Waits for `condition`, at most 10 s, and FAILS the test at the caller's line when it does not
/// hold by then.
func waitUntil(sourceLocation: SourceLocation = #_sourceLocation, _ condition: @Sendable () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while await !condition() {
        guard ContinuousClock.now < deadline else { Issue.record("waitUntil: the condition did not hold within 10 s", sourceLocation: sourceLocation); return }
        try await Task.sleep(for: .milliseconds(10))
    }
}

// MARK: - Upload in chunks

@Suite(.serialized, .swedish) struct SiblingChunkedUploadTests {
    /// A 4 KB limit and 4 KB chunks: the test clip (about 13 KB as a 24-bit WAV) goes in four.
    static let policy = SiblingUploadPolicy(singleRequestLimit: 4096, chunkSize: 4096, retries: 3, retryDelay: .milliseconds(10))

    struct Setup {
        let fake: FakeSibling
        let state: ScriptedJammerState
        let directory: SiblingDirectory
        let tools: SiblingToolSet
        let client: SiblingClient
        let source: URL
        func stop() { fake.stop(); try? FileManager.default.removeItem(at: source) }
    }

    func setUp() async throws -> Setup {
        let state = ScriptedJammerState()
        let fake = try await startScriptedJammer(state)
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [fake.port])
        let directory = SiblingDirectory.forTests()
        let client = try await directory.client(for: sibling)
        return Setup(fake: fake, state: state, directory: directory, tools: SiblingToolSet(sibling, try await client.operations()),
                     client: client, source: try sineWAV())
    }

    func roundTrip(_ s: Setup, _ timeline: FakeTimeline, policy: SiblingUploadPolicy = policy) -> SiblingRoundTrip {
        let source = s.source
        var rt = SiblingRoundTrip(editing: timeline, projectId: "p1", directory: s.directory) { _ in (source, false) }
        rt.uploadPolicy = policy
        return rt
    }

    func offsets(_ total: Int, chunk: Int = 4096) -> [Int] { Array(stride(from: 0, to: total, by: chunk)) }

    /// Over the limit: an upload, the chunks in order with their offsets, then the document
    /// opened from the upload under the same name. The round trip goes on as usual.
    @Test func chunksInOrderThenOpenedAsTheDocument() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let timeline = FakeTimeline()
        let lines = ProgressLines()
        let outcome = await roundTrip(s, timeline).run([SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 6])], tools: s.tools,
                                                       clip: original(), allowPaid: false) { await lines.add($0) }
        let wav = try ClipAudio.wav24(source: s.source, start: original().startTime, end: original().trimEnd).data
        #expect(wav.count > 3 * 4096, "the test clip needs several chunks")

        let opened = try #require(await s.state.opened.first)
        #expect(opened.viaUpload == "up-1" && opened.name == "Flimmer – Repliken")
        #expect(opened.body == wav, "the chunks put together are the clip's WAV")
        let puts = await s.state.puts
        #expect(puts.map(\.offset) == offsets(wav.count))
        #expect(puts.dropLast().allSatisfy { $0.count == 4096 } && puts.map(\.count).reduce(0, +) == wav.count)
        let paths = await s.fake.log.paths.filter { !$0.hasSuffix("/status") && !$0.hasSuffix("/operations") }
        #expect(paths.prefix(1) == ["POST /api/v1/uploads"])
        #expect(paths.dropFirst().prefix(puts.count).allSatisfy { $0 == "PUT /api/v1/uploads/up-1" })
        #expect(paths.dropFirst(1 + puts.count).first == "POST /api/v1/documents")
        let open = try #require(await s.fake.log.requests.first { $0.method == "POST" && $0.path == "/api/v1/documents" })
        #expect(try JSONDecoder().decode(JSONValue.self, from: open.body) == .object(["upload": "up-1", "name": "Flimmer – Repliken"]))
        #expect(open.header("x-jammer-agent") == "1" && open.header("origin") == nil)
        #expect(await s.state.deletedUploads.isEmpty, "an opened upload is Jämmer's to remove")

        #expect(outcome.results.first?.result["status"] == "done")
        #expect(outcome.take != nil)
        let progress = await lines.list
        #expect(progress.contains { $0.hasPrefix("Skickar klippet till Jämmer… 100 %") })
        #expect(progress.contains { $0.hasPrefix("Skickar klippet till Jämmer… 0 %") })
    }

    @Test func atTheLimitItIsStillOneRequest() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let wav = try ClipAudio.wav24(source: s.source, start: original().startTime, end: original().trimEnd).data
        let policy = SiblingUploadPolicy(singleRequestLimit: wav.count, chunkSize: 4096)
        _ = await roundTrip(s, FakeTimeline(), policy: policy)
            .run([SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 1])], tools: s.tools, clip: original(), allowPaid: false)
        #expect(await s.state.puts.isEmpty)
        #expect(await s.state.opened.first?.viaUpload == nil)
        #expect(await s.state.opened.first?.body == wav)
    }

    /// The second chunk fails once: it is sent again at the same offset, after asking Jämmer.
    @Test func aFailedChunkIsRetried() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.state.configure { $0.putScripts = [2: .fail(500)] }
        let data = Data((0..<10_000).map { UInt8($0 % 251) })
        let id = try await s.client.createUpload()
        try await s.client.uploadChunks(data, to: id, policy: Self.policy)
        #expect(await s.state.puts.map(\.offset) == [0, 4096, 4096, 8192])
        #expect(await s.state.uploads[id] == data)
        #expect(await s.fake.log.paths.contains("GET /api/v1/uploads/\(id)"), "asked how much had arrived")
    }

    /// The second chunk arrives but its answer is lost: Jämmer reports 8192 bytes, and the
    /// upload goes on from there instead of sending the chunk twice.
    @Test func resumesFromTheOffsetJammerReports() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.state.configure { $0.putScripts = [2: .lostAnswer] }
        let data = Data((0..<14_000).map { UInt8($0 % 241) })
        let id = try await s.client.createUpload()
        let sent = ProgressCounter()
        try await s.client.uploadChunks(data, to: id, policy: Self.policy) { n, total in await sent.add(n, total) }
        #expect(await s.state.puts.map(\.offset) == [0, 4096, 8192, 12288])
        #expect(await s.state.uploads[id] == data, "no chunk twice")
        let values = await sent.values, totals = await sent.totals
        #expect(values.last == 14_000 && totals.allSatisfy { $0 == 14_000 })
    }

    /// A wrong offset (409) is also resumed from what Jämmer has.
    @Test func aWrongOffsetIsResumed() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let data = Data((0..<9_000).map { UInt8($0 % 239) })
        let id = try await s.client.createUpload()
        _ = try await s.client.putChunk(data.prefix(4096), to: id, offset: 0)   // sent before, by an earlier try
        try await s.client.uploadChunks(data, to: id, policy: Self.policy)
        #expect(await s.state.puts.map(\.offset) == [0, 0, 4096, 8192])
        #expect(await s.state.uploads[id] == data)
    }

    /// Retries run out, or the failure is one a retry can't fix: the upload is thrown away in
    /// Jämmer and the call fails without opening anything.
    @Test func givesUpAndThrowsTheUploadAway() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.state.configure { $0.failEveryPut = 500 }
        let outcome = await roundTrip(s, FakeTimeline())
            .run([SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 6])], tools: s.tools, clip: original(), allowPaid: false)
        #expect(await s.state.puts.count == 1 + Self.policy.retries)
        #expect(await s.state.deletedUploads == ["up-1"])
        #expect(await s.state.opened.isEmpty)
        #expect(outcome.results.first?.result["status"] == "failed")
        #expect(!outcome.cancelled && outcome.take == nil)

        // A full disk (507) is not tried again.
        await s.state.configure { $0.failEveryPut = 507; $0.puts = [] }
        let id = try await s.client.createUpload()
        await #expect(throws: SiblingError.self) { try await s.client.uploadChunks(Data(count: 9000), to: id, policy: Self.policy) }
        #expect(await s.state.puts.count == 1)
    }

    /// The user cancels in the middle: no more chunks, the upload is thrown away in Jämmer,
    /// nothing is opened and every call is reported cancelled.
    @Test func cancelStopsTheUploadAndThrowsItAway() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.state.configure { $0.putDelay = .milliseconds(150) }
        let timeline = FakeTimeline()
        let rt = roundTrip(s, timeline)
        let tools = s.tools
        let task = Task {
            await rt.run([SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 6]), SiblingCall(id: "e", tool: "jammer_echo", args: ["delay": 0.3])],
                         tools: tools, clip: original(), allowPaid: false)
        }
        try await waitUntil { await s.state.puts.count >= 1 }
        task.cancel()
        let outcome = await task.value

        #expect(outcome.cancelled)
        #expect(outcome.results.map { $0.result["status"] } == ["canceled", "canceled"])
        #expect(outcome.summary.hasPrefix("Avbrutet."))
        #expect(await s.state.deletedUploads == ["up-1"])
        #expect(await s.state.uploads.isEmpty)
        let wav = try ClipAudio.wav24(source: s.source, start: original().startTime, end: original().trimEnd).data
        #expect(await s.state.puts.count < offsets(wav.count).count, "stopped before the last chunk")
        #expect(await s.state.opened.isEmpty)
        #expect(await s.state.stepBodies.isEmpty)
        #expect(await timeline.uploads.isEmpty)
    }

    @Test func retryableFailures() {
        #expect(SiblingClient.isRetryable(SiblingError.transport("reset")))
        #expect(SiblingClient.isRetryable(SiblingError.refused(status: 409, code: "not_available", message: "")))
        #expect(SiblingClient.isRetryable(SiblingError.refused(status: 500, code: "internal", message: "")))
        #expect(!SiblingClient.isRetryable(SiblingError.refused(status: 507, code: "insufficient_storage", message: "")))
        #expect(!SiblingClient.isRetryable(SiblingError.refused(status: 404, code: "not_found", message: "")))
        #expect(!SiblingClient.isRetryable(SiblingError.refused(status: 413, code: "too_large", message: "")))
        #expect(!SiblingClient.isRetryable(CancellationError()))
        #expect(SiblingUploadPolicy().singleRequestLimit == 256 * 1024 * 1024 && SiblingUploadPolicy().chunkSize == 8 * 1024 * 1024)
    }
}

actor ProgressCounter {
    var values: [Int] = []
    var totals: [Int] = []
    func add(_ n: Int, _ total: Int) { values.append(n); totals.append(total) }
}
