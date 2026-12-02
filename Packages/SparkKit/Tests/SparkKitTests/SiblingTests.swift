import AVFoundation
import Foundation
import Testing
@testable import SparkKit

// The sibling protocol from Flimmer's side (the series' shared rules): discovery, calls, operations as
// Copilot tools and the clip → Jämmer → new take round trip. Jämmer is a fake on a loopback
// port (the agent API's own HTTP server); nothing here reaches the real apps or a server, and
// no request carries allowPaid: true.

/// Every request a fake sibling got.
actor RequestLog {
    var requests: [AgentHTTPRequest] = []
    func add(_ r: AgentHTTPRequest) { requests.append(r) }
    var paths: [String] { requests.map { "\($0.method) \($0.path)" } }
}

/// A sibling app's API on a free loopback port.
final class FakeSibling: Sendable {
    let server: AgentHTTPServer
    let port: Int
    let log: RequestLog

    private init(server: AgentHTTPServer, port: Int, log: RequestLog) {
        self.server = server
        self.port = port
        self.log = log
    }

    /// `delay`: how long the status answer takes (a loaded Mac). `bundleID`: what it reports
    /// as `app.bundleID` (nil: nothing, like a sibling from before that was reported).
    static func start(appName: String, bundleID: String? = nil, delay: Duration = .zero,
                      handler: @escaping @Sendable (AgentHTTPRequest) async -> AgentHTTPResponse = { _ in .json(.null, status: 404) })
        async throws -> FakeSibling {
        let log = RequestLog()
        let server = AgentHTTPServer(handler: TestServerMark.marking { request, _ in
            await log.add(request)
            if request.path == "/api/v1/status" {
                if delay > .zero { try? await Task.sleep(for: delay) }
                var app: [String: JSONValue] = ["name": .string(appName)]
                if let bundleID { app["bundleID"] = .string(bundleID) }
                return .json(.object(["app": .object(app)]))
            }
            return await handler(request)
        })
        let ports = Array(try TestPorts.block(3))
        // Never a real sibling's port, not even bound for a moment: a test talks to its own fake
        // only (SiblingTestIsolationTests).
        precondition(ports.allSatisfy { !Sibling.realPorts.contains(Int($0)) },
                     "a fake sibling on \(ports.first!)–\(ports.last!), where a real sibling app may listen")
        let port = try await server.start(portList: ports)
        return FakeSibling(server: server, port: Int(port), log: log)
    }

    func stop() { server.stop() }
}

/// A sibling's job ends the wait when it is no longer queued or running (the series' shared rules): both
/// spellings of a stopped job, and a status this build has never heard of, which must not be
/// waited on until the half-hour limit.
@Suite struct SiblingJobStatusTests {
    private func follow(_ status: String) async throws -> SiblingJob {
        let fake = try await FakeSibling.start(appName: "Jammer") { request in
            guard request.path.hasPrefix("/api/v1/jobs/") else { return .json(.null, status: 404) }
            return .json(.object(["job": .object(["id": "j1", "status": .string(status)])]))
        }
        defer { fake.stop() }
        let client = SiblingClient(sibling: .jammer, port: fake.port)
        return try await client.followJob("j1", every: .milliseconds(5), timeout: .seconds(20))
    }

    @Test func aDoneJobIsReturned() async throws {
        #expect(try await follow("done").status == "done")
    }

    @Test(arguments: ["canceled", "cancelled", "failed"])
    func aStoppedJobEndsTheWaitInEitherSpelling(_ status: String) async {
        await #expect(throws: SiblingError.jobFailed(code: status, message: status)) { _ = try await follow(status) }
    }

    @Test func anUnknownStatusEndsTheWaitWithAnErrorInsteadOfWaiting() async {
        let started = ContinuousClock.now
        await #expect(throws: SiblingError.jobFailed(code: "unknown_status", message: "unknown job status: paused")) {
            _ = try await follow("paused")
        }
        #expect(ContinuousClock.now - started < .seconds(10), "it did not wait for the time limit")
    }
}

/// A port nothing listens on, and nothing can: held for the rest of the process by a connected socket
/// of its own (TestPorts.Held). It used to be a server started and stopped, whose
/// port another test's server could take the moment after.
func closedPort() async throws -> Int {
    Int(try TestPorts.closedForGood())
}

/// Jämmer's operations as it lists them (shape of GET /api/v1/operations), trimmed.
let fakeJammerOperations: JSONValue = {
    func schema(_ props: [String: JSONValue], required: [String] = []) -> JSONValue {
        .object(["type": "object", "properties": .object(props), "required": .array(required.map(JSONValue.string)),
                 "additionalProperties": false])
    }
    let num: JSONValue = .object(["type": "number"])
    return .object(["operations": .array([
        .object(["name": "gain", "description": "Changes the level of the range.",
                 "params": schema(["db": .object(["type": "number", "description": "Change in dB."]), "start": num, "end": num], required: ["db"]),
                 "paid": false, "undoable": true, "startsJob": false]),
        .object(["name": "echo", "description": "Adds a feedback echo.",
                 "params": schema(["delay": .object(["type": "number", "minimum": 0.02, "maximum": 2]),
                                   "feedback": .object(["type": "number", "minimum": 0, "maximum": 0.95]),
                                   "mix": num, "tail": .object(["type": "boolean"]),
                                   "tracks": .object(["type": "array", "items": .object(["type": "string"])])], required: ["delay"]),
                 "paid": false, "undoable": true, "startsJob": false]),
        .object(["name": "restore", "description": "Repairs audio (a job).",
                 "params": schema(["id": .object(["type": "string", "x-in": "path"]),
                                   "kind": .object(["type": "string", "enum": .array(["dehum", "declip"])])], required: ["id", "kind"]),
                 "paid": false, "undoable": true, "startsJob": true,
                 "call": .object(["method": "POST", "path": "/api/v1/documents/{id}/restore"])]),
        .object(["name": "measure_loudness", "description": "Integrated LUFS.",
                 "params": schema(["id": .object(["type": "string", "x-in": "path"]), "start": .object(["type": "number", "x-in": "query"])],
                                  required: ["id"]),
                 "paid": false, "undoable": false, "startsJob": false,
                 "call": .object(["method": "GET", "path": "/api/v1/documents/{id}/analysis"])]),
        .object(["name": "cloud.master", "description": "Paid mastering.", "params": schema([:]),
                 "paid": true, "undoable": true, "startsJob": false]),
    ])])
}()

/// A fake Jämmer: opens documents, runs steps, a restore job and exports the received audio.
actor FakeJammerState {
    var opened: [(name: String, body: Data)] = []
    var stepBodies: [JSONValue] = []
    var exportBodies: [JSONValue] = []
    var jobPolls = 0
    /// Jämmer cannot read the sound it is sent (the cover's waveform step is then skipped).
    var refusesDocuments = false
    func setRefusesDocuments(_ on: Bool) { refusesDocuments = on }
    /// Jämmer's waveform answers, in turn; the last one is kept after them (the cover's waveform
    /// wait, `WaveformWait`). Default: sound at once.
    var waveformAnswers: [WaveformAnswer] = [.sound]
    /// The `width` of every waveform ask, in order.
    var waveformAsks: [String] = []
    /// When set, every waveform ask waits at it before it is answered (the limit's test).
    var waveformHold: FirstOfTests.JobGate?
    enum WaveformAnswer: Sendable { case sound, silent, building }
    func setWaveformAnswers(_ answers: [WaveformAnswer]) { waveformAnswers = answers }
    func setWaveformHold(_ gate: FirstOfTests.JobGate?) { waveformHold = gate }
    func askWaveform(_ width: String) -> WaveformAnswer {
        waveformAsks.append(width)
        return waveformAnswers.count > 1 ? waveformAnswers.removeFirst() : waveformAnswers.first ?? .sound
    }
    func open(_ name: String, _ body: Data) { opened.append((name, body)) }
    func steps(_ b: JSONValue) { stepBodies.append(b) }
    func export(_ b: JSONValue) { exportBodies.append(b) }
    func poll() -> Int { jobPolls += 1; return jobPolls }
}

func startFakeJammer(_ state: FakeJammerState) async throws -> FakeSibling {
    try await FakeSibling.start(appName: "Jammer") { r in
        let json = (try? JSONDecoder().decode(JSONValue.self, from: r.body)) ?? .null
        switch (r.method, r.path) {
        case ("GET", "/api/v1/operations"): return .json(fakeJammerOperations)
        case ("GET", "/api/v1/documents"):
            return .json(.object(["documents": .array([.object(["id": "old", "name": "Gammalt", "frontmost": false]),
                                                       .object(["id": "doc-1", "name": "Intervju", "frontmost": true])])]))
        case ("POST", "/api/v1/documents"):
            if await state.refusesDocuments {
                return .json(.object(["error": .object(["code": "unprocessable", "message": "The file is not audio Jämmer can read"])]), status: 422)
            }
            await state.open(r.query["name"] ?? "", r.body)
            return .json(.object(["document": .object(["id": "doc-1", "duration": 0.2])]), status: 201)
        case ("POST", "/api/v1/documents/doc-1/steps"):
            await state.steps(json)
            guard case .array(let steps)? = json["steps"] else { return .json(.null, status: 400) }
            return .json(.object(["results": .array(steps.enumerated().map { i, s in
                .object(["index": .number(Double(i)), "op": s["op"] ?? .null, "status": "done",
                         "info": .object(["seen": s["params"] ?? .null])])
            })]))
        case ("POST", "/api/v1/documents/doc-1/restore"):
            return .json(.object(["job": .object(["id": "job-1", "kind": "restore", "status": "running", "progress": 0.5])]), status: 202)
        case ("GET", "/api/v1/jobs/job-1"):
            let n = await state.poll()
            return .json(.object(["job": .object(["id": "job-1", "kind": "restore", "status": n < 2 ? "running" : "done",
                                                  "progress": n < 2 ? 0.5 : 1, "result": .object(["repaired": 3])])]))
        case ("GET", "/api/v1/documents/doc-1/waveform"):
            // Jämmer's shape: {"waveform": {"tracks": [{"channels": [[[min, max], …]]}]}}.
            if let hold = await state.waveformHold { await hold.wait() }
            let width = r.query["width"] ?? ""
            let answer = await state.askWaveform(width)
            if answer == .building { return .json(.object(["status": "building"]), status: 202) }
            let n = Int(width) ?? 64
            let columns: [JSONValue] = (0..<n).map { i in
                answer == .sound && i % 3 == 0 ? .array([-0.4, 0.5]) : .array([0, 0])
            }
            return .json(.object(["waveform": .object(["tracks": .array([.object(["channels": .array([.array(columns)])])])])]))
        case ("GET", "/api/v1/documents/doc-1/analysis"):
            return .json(.object(["integratedLUFS": -16, "start": .string(r.query["start"] ?? "")]))
        case ("POST", "/api/v1/documents/doc-1/export"):
            await state.export(json)
            let received = await state.opened.last?.body ?? Data()
            return AgentHTTPResponse(status: 200, contentType: "audio/wav", body: received)
        default:
            return .json(.object(["error": .object(["code": "not_found", "message": .string("No route \(r.method) \(r.path)")])]), status: 404)
        }
    }
}

/// A short sine as a 16-bit WAV file (what Flimmer's server stores).
func sineWAV(seconds: Double = 0.2, rate: Double = 22_050, channels: AVAudioChannelCount = 1) throws -> URL {
    let url = TestTemp.root.appendingPathComponent("sine-\(UUID().uuidString).wav")
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                                   AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
    let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let frames = AVAudioFrameCount(seconds * rate)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)!
    buffer.frameLength = frames
    for ch in 0..<Int(channels) {
        for i in 0..<Int(frames) { buffer.floatChannelData![ch][i] = Float(0.5 * sin(2 * .pi * 440 * Double(i) / rate)) }
    }
    try file.write(from: buffer)
    file.close()
    return url
}

/// Records what the round trip asked Flimmer's server to do.
actor FakeTimeline: AudioTakeEditing {
    var log: [String] = []
    var uploads: [(name: String, sceneId: String?, sourceTrackId: String?, bytes: Data)] = []
    var placed: [String: AudioTrack] = [:]
    var volumes: [String: Double] = [:]
    var deleted: [String] = []
    var failPlacing = false
    private var counter = 0

    func setFailPlacing(_ v: Bool) { failPlacing = v }

    func uploadAudio(_ file: URL, projectId: String, sceneId: String?, sourceTrackId: String?) async throws -> AudioTrack {
        counter += 1
        uploads.append((file.lastPathComponent, sceneId, sourceTrackId, try Data(contentsOf: file)))
        log.append("upload \(file.lastPathComponent)")
        var t = AudioTrack(id: "new-\(counter)", projectId: projectId, url: "/uploads/audio/new-\(counter).wav", duration: 0.7)
        t.originalName = file.lastPathComponent
        t.sceneId = sceneId
        return t
    }

    func placeTake(_ id: String, projectId: String, _ placement: TakePlacement) async throws {
        if failPlacing { throw APIError.server(status: 500, message: "boom") }
        log.append("place \(id)")
        placed[id] = placement.applied(to: AudioTrack(id: id, duration: 0))
    }

    func updateAudio(_ id: String, projectId: String, _ patch: AudioPatch) async throws {
        log.append("volume \(id) \(patch.volume ?? -1)")
        if let v = patch.volume { volumes[id] = v }
    }

    func deleteAudio(_ id: String, projectId: String) async throws {
        log.append("delete \(id)")
        deleted.append(id)
    }
}

func original(volume: Double = 0.8) -> AudioTrack {
    var t = AudioTrack(id: "orig-1", projectId: "p1", url: "/uploads/audio/orig.wav", duration: 0.2, startTime: 0, endTime: 0,
                       timelineOffset: 2.5, linkedShotId: "shot-7", clipRelativeOffset: 0.5, sceneId: "scene-1")
    t.originalName = "Repliken.wav"
    t.volume = volume
    t.fadeIn = 0.1
    return t
}

// MARK: - Discovery

@Suite struct SiblingDiscoveryTests {
    @Test(.swedish) func theFamilyTable() {
        #expect(Sibling.jammer.ports == [9003] + Array(9301...9319))
        #expect(Sibling.glimmer.ports.first == 9001 && Sibling.glimmer.ports.last == 9119)
        #expect(Sibling.flimmer.ports == AgentPortPlan.defaultPorts.map(Int.init))
        #expect(Sibling.jammer.agentHeader == "X-Jammer-Agent")
        #expect(Sibling.glimmer.agentHeader == "X-Glimmer-Agent")
        #expect(Sibling.flimmer.agentHeader == AgentSecurity.agentHeader)
        #expect(Sibling.jammer.appName == "Jammer" && Sibling.jammer.displayName == "Jämmer")
        #expect(Sibling.jammer.bundleIdentifier == "com.brattoo.jammer")
        #expect(Sibling.others.map(\.slug) == ["glimmer", "jammer"])
        #expect(Sibling.jammer.notRunningMessage == "Jämmer kör inte.")
    }

    /// The first port answers as another app of the family: it is skipped, the right one found.
    @Test func ignoresAWrongAppNameAndCachesThePort() async throws {
        let glimmer = try await FakeSibling.start(appName: "Glimmer")
        let jammer = try await FakeSibling.start(appName: "Jammer")
        defer { glimmer.stop(); jammer.stop() }
        let closed = try await closedPort()
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "x",
                              ports: [closed, glimmer.port, jammer.port])
        let directory = SiblingDirectory.forTests()
        #expect(await directory.port(of: sibling) == jammer.port)
        #expect(await directory.probed == [closed, glimmer.port, jammer.port], "first port, then the range, in order")
        #expect(await directory.port(of: sibling) == jammer.port)
        #expect(await directory.probed.count == 3, "cached in memory: no new probe")
        let probe = try #require(await jammer.log.requests.first)
        #expect(probe.header("x-jammer-agent") == "1" && probe.header("x-sibling") == "flimmer" && probe.header("origin") == nil)
    }

    @Test func aNameThatOnlyLooksRightIsNotEnough() async throws {
        let impostor = try await FakeSibling.start(appName: "Jämmer")   // the display name, not app.name
        defer { impostor.stop() }
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "x", ports: [impostor.port])
        let directory = SiblingDirectory.forTests()
        #expect(await directory.port(of: sibling) == nil)
        await #expect(throws: SiblingError.notRunning(sibling)) { try await directory.client(for: sibling) }
    }

    /// The port is forgotten at the first failure and searched for again.
    @Test func rediscoversAfterTheSiblingMoved() async throws {
        let state = FakeJammerState()
        let first = try await startFakeJammer(state)
        let second = try await startFakeJammer(state)
        defer { second.stop() }
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "x",
                              ports: [first.port, second.port])
        let directory = SiblingDirectory.forTests()
        let client = try await directory.client(for: sibling)
        #expect(client.port == first.port)
        first.stop()   // Jämmer quit and came back on its next port
        let ops = try await client.operations()
        #expect(ops.map(\.name).contains("echo"))
        #expect(await directory.cachedPort(of: sibling) == second.port)
    }

    /// the series' shared rules: the first port gets 1 s (a loaded Mac can take longer than 300 ms for
    /// the first connection), the rest of the range about 300 ms each.
    ///
    /// The values are asserted as values. That each port gets ITS timeout is shown with margins
    /// no machine load can close: the sibling answers after 1 s, the first port is given 30 s
    /// (found on its first try unless the answer takes 30 times as long), a port of the range
    /// 0.3 s (its first try never finds it: the answer cannot come before the sibling's own delay
    /// has passed; the second try, with 3 s, does, see SiblingSecondTryTests).
    @Test func theFirstPortGetsALongerTimeout() async throws {
        #expect(SiblingDirectory().firstPortTimeout == 1 && SiblingDirectory().probeTimeout == 0.3)

        let slow = try await FakeSibling.start(appName: "Jammer", delay: .seconds(1))
        defer { slow.stop() }
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "x", ports: [slow.port])
        let patient = SiblingDirectory(firstPortTimeout: 30, probeTimeout: 0.3)
        #expect(await patient.port(of: sibling) == slow.port, "slower than a range probe allows, but found on the first port")
        #expect(await patient.probed == [slow.port], "on its first try")

        // The same slowness on a port of the range is too slow for its first try.
        let closed = try await closedPort()
        let inRange = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "x", ports: [closed, slow.port])
        let ranged = SiblingDirectory(firstPortTimeout: 30, probeTimeout: 0.3)
        #expect(await ranged.port(of: inRange) == slow.port)
        #expect(await ranged.probed == [closed, slow.port, slow.port], "the range's 0.3 s timed out, the second try found it")
    }

    /// A refused connection never waits for the timeout, however long: 20 s per port here.
    @Test func probesAreQuickWhenNothingRuns() async throws {
        let a = try await closedPort(), b = try await closedPort()
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "x", ports: [a, b])
        let start = ContinuousClock.now
        let directory = SiblingDirectory.forTests()
        #expect(await directory.discover(sibling) == nil)
        #expect(ContinuousClock.now - start < .seconds(10), "half of one port's limit, whatever the load")
        #expect(await directory.probed == [a, b], "no second try at a port nobody listens on")
    }
}

// MARK: - Operations as tools

@Suite struct SiblingToolTests {
    func operations() throws -> [SiblingOperation] {
        struct L: Decodable { let operations: [SiblingOperation] }
        return try JSONDecoder().decode(L.self, from: AgentHTTPResponse.encodeJSON(fakeJammerOperations)).operations
    }

    @Test func toolNamesAreSanitized() {
        #expect(SiblingToolNames.toolName(slug: "jammer", operation: "echo") == "jammer_echo")
        #expect(SiblingToolNames.toolName(slug: "jammer", operation: "fade_in") == "jammer_fade_in")
        #expect(SiblingToolNames.toolName(slug: "flimmer", operation: "canvas.addNote") == "flimmer_canvas_addNote")
        #expect(SiblingToolNames.toolName(slug: "jammer", operation: "rensa ljud/åäö!") == "jammer_rensa_ljud_____")
        let long = SiblingToolNames.toolName(slug: "jammer", operation: String(repeating: "x", count: 100))
        #expect(long.count == 64 && SiblingToolNames.isValid(long))
    }

    @Test func operationsBecomeToolsWithAReverseTable() throws {
        let ops = try operations()
        let set = SiblingToolSet(.jammer, ops)
        #expect(set.tools.map(\.name) == ["jammer_gain", "jammer_echo", "jammer_restore", "jammer_measure_loudness", "jammer_cloud_master"])
        for tool in set.tools { #expect(SiblingToolNames.isValid(tool.name)) }
        #expect(set.operationName(forTool: "jammer_cloud_master") == "cloud.master", "dots map back")
        #expect(set.operationName(forTool: "jammer_echo") == "echo")
        #expect(set.entry(forTool: "jammer_echo")?.sibling == .jammer)
        #expect(set.operationName(forTool: "jammer_nope") == nil, "only listed operations are exposed")
        // Description and params pass through unchanged.
        let echo = try #require(set.tools.first { $0.name == "jammer_echo" })
        #expect(echo.description == ops[1].description)
        #expect(echo.parameters == ops[1].params)
        #expect(echo.parameters["properties"]?["delay"]?["maximum"] == 2)
    }

    @Test func clashingNamesGetASuffix() {
        let set = SiblingToolSet(.jammer, [SiblingOperation(name: "a.b", description: ""), SiblingOperation(name: "a_b", description: "")])
        #expect(set.tools.map(\.name) == ["jammer_a_b", "jammer_a_b_2"])
        #expect(set.operationName(forTool: "jammer_a_b_2") == "a_b")
    }

    @Test func stepsAndCallsArePlannedInOrder() throws {
        let set = SiblingToolSet(.jammer, try operations())
        let calls = [SiblingCall(id: "1", tool: "jammer_gain", args: ["db": 6]),
                     SiblingCall(id: "2", tool: "jammer_restore", args: ["kind": "dehum"]),
                     SiblingCall(id: "3", tool: "jammer_echo", args: ["delay": 0.3]),
                     SiblingCall(id: "4", tool: "jammer_unknown")]
        let (plans, unknown) = SiblingCallPlan.make(calls, tools: set)
        #expect(unknown.map(\.id) == ["4"])
        #expect(plans.count == 1)
        #expect(plans[0].segments.map { $0.planned.map(\.call.id) } == [["1"], ["2"], ["3"]], "the job splits the steps, in order")
        #expect(plans[0].steps.map(\.call.id) == ["1", "3"])
        #expect(plans[0].calls.map(\.call.id) == ["2"])
        #expect(plans[0].needsDocument && plans[0].changesAudio && plans[0].paidOperations.isEmpty)
    }

    @Test func toolsGoToTheServerUnchanged() throws {
        let set = SiblingToolSet(.jammer, try operations())
        let context = CopilotContext(projectId: "p1", projectName: nil, activeSceneId: nil, activeSceneName: nil, selectedNodeIds: [],
                                     viewMode: "timeline", shotCount: nil, sceneCount: nil, selectedAudioClip: CopilotAudioClip(original()))
        let first = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(
            CopilotChatBody(message: "Skruva upp volymen", context: context, history: [], clientTools: set.tools)))
        #expect(first["clientTools"]?["0"] == nil)
        guard case .array(let tools)? = first["clientTools"] else { Issue.record("clientTools"); return }
        #expect(tools.first == .object(["name": "jammer_gain", "description": .string(set.tools[0].description), "parameters": set.tools[0].parameters]))
        #expect(first["toolResults"] == nil)
        #expect(first["context"]?["selectedAudioClip"]?["name"] == "Repliken.wav")
        #expect(first["context"]?["selectedAudioClip"]?["timelineOffset"] == 2.5)

        let result = SiblingToolResult(id: "call_1", tool: "jammer_gain", args: ["db": 6], result: .object(["status": "done"]))
        let next = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(
            CopilotChatBody(message: nil, context: context, history: [], clientTools: set.tools, toolResults: [result])))
        #expect(next["message"] == nil)
        #expect(next["toolResults"] == .array([.object(["id": "call_1", "tool": "jammer_gain", "args": .object(["db": 6]),
                                                       "result": .object(["status": "done"])])]))
    }

    @Test func siblingCallActionsDecode() throws {
        let json = #"[{"type":"sibling_call","id":"call_1","tool":"jammer_echo","args":{"delay":0.3,"tail":true}},{"type":"switch_view","view":"canvas"}]"#
        let actions = try JSONDecoder().decode([CopilotAction].self, from: Data(json.utf8))
        #expect(actions[0] == .siblingCall(id: "call_1", tool: "jammer_echo", args: ["delay": 0.3, "tail": true]))
        #expect(actions[0].title == "Jämmer: echo")
        #expect(!actions[0].isSupported, "not a button of its own: run from the sibling card")
    }
}

// MARK: - Calls and the round trip

@Suite(.serialized, .swedish) struct SiblingRoundTripTests {
    func setUp() async throws -> (FakeSibling, FakeJammerState, SiblingDirectory, SiblingToolSet, Sibling) {
        let state = FakeJammerState()
        let fake = try await startFakeJammer(state)
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [fake.port])
        let directory = SiblingDirectory.forTests()
        let client = try await directory.client(for: sibling)
        let tools = SiblingToolSet(sibling, try await client.operations())
        return (fake, state, directory, tools, sibling)
    }

    func roundTrip(_ directory: SiblingDirectory, _ timeline: FakeTimeline, source: URL) -> SiblingRoundTrip {
        SiblingRoundTrip(editing: timeline, projectId: "p1", directory: directory) { _ in (source, false) }
    }

    /// The pilot: "skruva upp volymen och lägg på ett eko" plus a restore job, end to end.
    @Test func clipToJammerAndBackAsANewTake() async throws {
        let (fake, state, directory, tools, _) = try await setUp()
        defer { fake.stop() }
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let timeline = FakeTimeline()
        let calls = [SiblingCall(id: "c1", tool: "jammer_gain", args: ["db": 6]),
                     SiblingCall(id: "c2", tool: "jammer_echo", args: ["delay": 0.3, "feedback": 0.4, "mix": 0.35, "tail": true]),
                     SiblingCall(id: "c3", tool: "jammer_restore", args: ["id": "selected-clip", "kind": "dehum"])]
        let clip = original()
        let lines = ProgressLines()
        let outcome = await roundTrip(directory, timeline, source: source)
            .run(calls, tools: tools, clip: clip, allowPaid: false) { await lines.add($0) }

        // At Jämmer: the document, one steps request with both steps, the job, the export.
        let opened = await state.opened
        #expect(opened.map(\.name) == ["Flimmer – Repliken"])
        let header = try #require(ClipAudio.header(of: opened[0].body))
        #expect(header.bitsPerSample == 24 && header.sampleRate == 22_050 && header.channels == 1, "24-bit at the clip's rate")
        let steps = await state.stepBodies
        #expect(steps.count == 1, "steps of one turn are batched")
        #expect(steps.first?["steps"] == .array([
            .object(["op": "gain", "params": .object(["db": 6])]),
            .object(["op": "echo", "params": .object(["delay": 0.3, "feedback": 0.4, "mix": 0.35, "tail": true])]),
        ]))
        #expect(steps.first?["allowPaid"] == false)
        #expect(await state.jobPolls == 2, "the job was followed until done")
        #expect(await state.exportBodies.first?["bitDepth"] == 16)
        let paths = await fake.log.paths
        #expect(paths.contains("POST /api/v1/documents/doc-1/restore"), "the {id} came from the opened document")
        for r in await fake.log.requests {
            #expect(r.header("x-jammer-agent") == "1", "\(r.path)")
            #expect(r.header("x-sibling") == "flimmer", "\(r.path)")
            #expect(r.header("origin") == nil, "\(r.path)")
        }

        // Back in Flimmer: a new take next to the original, which is muted, not changed.
        let take = try #require(outcome.take)
        #expect(outcome.documentName == "Flimmer – Repliken")
        let uploads = await timeline.uploads
        #expect(uploads.map(\.name) == ["Repliken (Jämmer).wav"])
        #expect(uploads.first?.sourceTrackId == "orig-1" && uploads.first?.sceneId == "scene-1")
        #expect(uploads.first?.bytes == opened[0].body, "the exported audio is what was uploaded")
        let placed = try #require(await timeline.placed[take.newTrack.id])
        #expect(placed.timelineOffset == 2.5 && placed.linkedShotId == "shot-7" && placed.clipRelativeOffset == 0.5)
        #expect(placed.volume == 0.8 && placed.fadeIn == 0.1)
        #expect(take.newTrack.sourceTrackId == "orig-1" && take.newTrack.timelineOffset == 2.5)
        #expect(await timeline.volumes["orig-1"] == 0, "the original is muted")
        #expect(await timeline.deleted.isEmpty, "nothing is deleted")
        #expect(await timeline.log == ["upload Repliken (Jämmer).wav", "place new-1", "volume orig-1 0.0"])

        // Every call has a result for the model.
        #expect(outcome.results.map(\.id) == ["c1", "c2", "c3"])
        #expect(outcome.results[0].result["status"] == "done")
        #expect(outcome.results[0].result["take"]?["trackId"] == "new-1")
        #expect(outcome.results[2].result["job"]?["status"] == "done")
        #expect(await lines.list.contains { $0.contains("Öppnar klippet i Jämmer") })
    }

    @Test func undoIsOneStepAndRedoUploadsAgain() async throws {
        let (fake, _, directory, tools, _) = try await setUp()
        defer { fake.stop() }
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let timeline = FakeTimeline()
        let outcome = await roundTrip(directory, timeline, source: source)
            .run([SiblingCall(id: "c1", tool: "jammer_gain", args: ["db": 6])], tools: tools, clip: original(), allowPaid: false)
        let take = try #require(outcome.take)

        try await take.undo(timeline)
        #expect(await timeline.deleted == ["new-1"], "undo takes the new track off the timeline")
        #expect(await timeline.volumes["orig-1"] == 0.8, "and gives the original its volume back")

        let again = try await take.redo(timeline)
        #expect(again.newTrack.id == "new-2")
        let uploads = await timeline.uploads
        #expect(uploads.count == 2 && uploads[1].bytes == take.wav)
        #expect(await timeline.volumes["orig-1"] == 0)
    }

    @Test func aFailedPlacementLeavesTheTimelineAsItWas() async throws {
        let timeline = FakeTimeline()
        await timeline.setFailPlacing(true)
        let rt = SiblingRoundTrip(editing: timeline, projectId: "p1", directory: .forTests()) { _ in throw SiblingError.noClip }
        await #expect(throws: APIError.self) { _ = try await rt.importTake(Data("RIFF....WAVE".utf8), of: original(), from: .jammer) }
        #expect(await timeline.deleted == ["new-1"])
        #expect(await timeline.volumes["orig-1"] == 0.8)
    }

    @Test func aTakeThatDoesNotComeHomeIsAFailureNotDone() async throws {
        let (fake, _, directory, tools, _) = try await setUp()
        defer { fake.stop() }
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let timeline = FakeTimeline()
        await timeline.setFailPlacing(true)
        let outcome = await roundTrip(directory, timeline, source: source)
            .run([SiblingCall(id: "c1", tool: "jammer_gain", args: ["db": 6])], tools: tools, clip: original(), allowPaid: false)
        #expect(outcome.take == nil)
        let result = try #require(outcome.results.first { $0.id == "c1" }).result
        #expect(result["status"] == "failed" && result["failedStage"] == "import", "\(result)")
        #expect(result["error"]?.stringValue?.contains("still open") == true)
        #expect(result["remains"]?["siblingDocument"]?["open"] == true)
    }

    @Test func readOnlyCallsBringNothingBack() async throws {
        let (fake, state, directory, tools, _) = try await setUp()
        defer { fake.stop() }
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let timeline = FakeTimeline()
        let outcome = await roundTrip(directory, timeline, source: source)
            .run([SiblingCall(id: "m", tool: "jammer_measure_loudness", args: ["id": "selected-clip", "start": 0.05])],
                 tools: tools, clip: original(), allowPaid: false)
        #expect(outcome.take == nil)
        #expect(outcome.results.first?.result["integratedLUFS"] == -16)
        #expect(outcome.results.first?.result["start"] == "0.05", "x-in query went in the query")
        let stepBodies = await state.stepBodies, exportBodies = await state.exportBodies
        #expect(stepBodies.isEmpty && exportBodies.isEmpty)
        #expect(await timeline.uploads.isEmpty)
    }

    /// Paid operations need the user's confirmation in Flimmer first; without it nothing is sent.
    @Test func paidWithoutConfirmationSendsNothing() async throws {
        let (fake, state, directory, tools, _) = try await setUp()
        defer { fake.stop() }
        let before = await fake.log.requests.count
        let timeline = FakeTimeline()
        let outcome = await SiblingRoundTrip(editing: timeline, projectId: "p1", directory: directory) { _ in throw SiblingError.noClip }
            .run([SiblingCall(id: "p", tool: "jammer_cloud_master"), SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 1])],
                 tools: tools, clip: original(), allowPaid: false)
        #expect(outcome.results.allSatisfy { $0.result["status"] == "failed" })
        #expect(await fake.log.requests.count == before, "not a single request")
        #expect(await state.opened.isEmpty)
    }

    /// No clip selected in Flimmer: "det här klippet" is Jämmer's frontmost document. It is
    /// edited there, nothing is opened and nothing comes back to the timeline.
    @Test func withoutAClipTheFrontmostDocumentIsUsed() async throws {
        let (fake, state, directory, tools, _) = try await setUp()
        defer { fake.stop() }
        let timeline = FakeTimeline()
        let rt = SiblingRoundTrip(editing: timeline, projectId: "p1", directory: directory) { _ in throw SiblingError.noClip }
        let outcome = await rt.run([SiblingCall(id: "a", tool: "jammer_gain", args: ["db": 3])],
                                   tools: tools, clip: nil, allowPaid: false)
        #expect(outcome.results.map(\.id) == ["a"])
        #expect(outcome.results[0].result["status"] == "done")
        #expect(outcome.documentId == "doc-1" && outcome.documentName == "Intervju")
        #expect(await state.opened.isEmpty, "no new document")
        #expect(await state.stepBodies.count == 1)
        #expect(outcome.take == nil)
        #expect(await timeline.uploads.isEmpty)
        let front = try await directory.client(for: Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer",
                                                            bundleIdentifier: "x", ports: [fake.port])).frontmostDocument()
        #expect(front == SiblingDocument(id: "doc-1", name: "Intervju", frontmost: true))
    }

    @Test(.swedish) func aSiblingThatIsNotRunningIsReported() async throws {
        let port = try await closedPort()
        let ghost = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "x", ports: [port])
        let tools = SiblingToolSet(ghost, [SiblingOperation(name: "gain", description: "")])
        let outcome = await SiblingRoundTrip(editing: FakeTimeline(), projectId: "p1", directory: SiblingDirectory.forTests()) { _ in throw SiblingError.noClip }
            .run([SiblingCall(id: "a", tool: "jammer_gain")], tools: tools, clip: original(), allowPaid: false)
        #expect(outcome.results[0].result["error"] == "Jämmer kör inte.")
        #expect(outcome.summary.contains("Jämmer kör inte."))
    }
}

actor ProgressLines {
    var list: [String] = []
    func add(_ s: String) { list.append(s) }
}

// MARK: - Audio and upload details

@Suite struct ClipAudioTests {
    @Test func exportsTheTrimmedPartAs24BitAtTheClipsRate() throws {
        let source = try sineWAV(seconds: 1, rate: 48_000, channels: 2)
        defer { try? FileManager.default.removeItem(at: source) }
        let wav = try ClipAudio.wav24(source: source, start: 0.25, end: 0.75)
        #expect(wav.sampleRate == 48_000 && wav.channels == 2 && wav.frames == 24_000)
        let header = try #require(ClipAudio.header(of: wav.data))
        #expect(header.sampleRate == 48_000 && header.channels == 2 && header.bitsPerSample == 24)
        #expect(wav.data.count >= 24_000 * 2 * 3)
        #expect(throws: ClipAudio.Failure.empty) { try ClipAudio.wav24(source: source, start: 2, end: 3) }
    }

    @Test func nonASCIIFileNamesGoAsUTF8() {
        #expect(APIClient.fileNameParameters("take.wav") == #"filename="take.wav""#)
        #expect(APIClient.fileNameParameters("Repliken (Jämmer).wav")
                == #"filename="Repliken (J_mmer).wav"; filename*=UTF-8''Repliken%20%28J%C3%A4mmer%29.wav"#)
        // A name read back from a file URL is decomposed; it still goes as composed UTF-8.
        let decomposed = "Repliken (Ja\u{0308}mmer).wav"
        #expect(decomposed.unicodeScalars.count == "Repliken (Jämmer).wav".unicodeScalars.count + 1)
        #expect(APIClient.fileNameParameters(decomposed).hasSuffix("J%C3%A4mmer%29.wav"))
    }

    @Test func namesForTheRoundTrip() {
        #expect(SiblingRoundTrip.documentName(for: original()) == "Flimmer – Repliken")
        #expect(SiblingRoundTrip.takeFileName(for: original(), from: .jammer) == "Repliken (Jämmer).wav")
    }
}
