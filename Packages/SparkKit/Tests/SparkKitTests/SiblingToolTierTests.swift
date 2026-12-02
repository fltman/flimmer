import Foundation
import Testing
@testable import SparkKit

// Tool tiers (the series' shared rules, `tier: core|advanced`) from Flimmer's side: which siblings'
// tools a Copilot request offers, `<slug>_more_tools` for the advanced ones, the server's
// 64-tool limit and whole-turn validation against what was offered. Glimmer and Jämmer are
// fakes on loopback ports; the Copilot (a paid LLM) is never called, and no request carries
// allowPaid: true.

private func op(_ name: String, tier: String?, step: Bool = true, paid: Bool = false, required: [String] = []) -> JSONValue {
    var props: [String: JSONValue] = [:]
    for r in required { props[r] = .object(["type": "number"]) }
    var o: [String: JSONValue] = [
        "name": .string(name), "description": .string("\(name) (fake)"),
        "params": .object(["type": "object", "properties": .object(props), "required": .array(required.map(JSONValue.string))]),
        "paid": .bool(paid), "undoable": true, "startsJob": false,
    ]
    if let tier { o["tier"] = .string(tier) }
    if !step { o["call"] = .object(["method": "GET", "path": "/api/v1/documents/{id}/analysis"]) }
    return .object(o)
}

/// Jämmer as it lists its operations now: a few core, a few advanced (and `export`, which
/// Flimmer runs itself).
let tieredJammerOperations: JSONValue = .object(["operations": .array([
    op("gain", tier: "core", required: ["db"]), op("echo", tier: "core"), op("fade_in", tier: "core"),
    op("export", tier: "core", step: false),
    op("reverse", tier: "advanced"), op("spectral_denoise", tier: "advanced"), op("pitch_shift", tier: "advanced", required: ["semitones"]),
])])

/// Glimmer, likewise (its `export`, `image`, `undo` and `redo` are Flimmer's own).
let tieredGlimmerOperations: JSONValue = .object(["operations": .array([
    op("add_text", tier: "core"), op("add_waveform", tier: "core"), op("generate_layer", tier: "core", paid: true),
    op("export", tier: "core", step: false), op("undo", tier: "core", step: false),
    op("apply_filter", tier: "advanced"), op("liquify", tier: "advanced"),
])])

actor TierFakeState {
    var stepBodies: [JSONValue] = []
    var opened: [Data] = []
    func steps(_ b: JSONValue) { stepBodies.append(b) }
    func open(_ d: Data) { opened.append(d) }
}

/// A sibling listing `operations`, opening documents, running steps and exporting what it got.
func startTierFake(appName: String, operations: JSONValue, state: TierFakeState) async throws -> FakeSibling {
    try await FakeSibling.start(appName: appName) { r in
        let json = (try? JSONDecoder().decode(JSONValue.self, from: r.body)) ?? .null
        switch (r.method, r.path) {
        case ("GET", "/api/v1/operations"): return .json(operations)
        case ("POST", "/api/v1/documents"):
            await state.open(r.body)
            return .json(.object(["document": .object(["id": "doc-1", "duration": 0.2])]), status: 201)
        case ("POST", "/api/v1/documents/doc-1/steps"):
            await state.steps(json)
            guard case .array(let steps)? = json["steps"] else { return .json(.null, status: 400) }
            return .json(.object(["results": .array(steps.enumerated().map { i, s in
                .object(["index": .number(Double(i)), "op": s["op"] ?? .null, "status": "done"])
            })]))
        case ("POST", "/api/v1/documents/doc-1/export"):
            return AgentHTTPResponse(status: 200, contentType: "audio/wav", body: await state.opened.last ?? Data())
        default:
            return .json(.object(["error": .object(["code": "not_found", "message": "no route"])]), status: 404)
        }
    }
}

/// The checks Flimmer's server makes on `clientTools` and `toolResults`
/// (server/src/lib/client-tools.ts), so a request that would be refused fails here.
func expectServerAccepts(_ tools: [SiblingTool], results: [SiblingToolResult] = [], sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(tools.count <= SiblingToolSet.serverToolLimit, "at most 64 client tools", sourceLocation: sourceLocation)
    let bytes = (try? JSONEncoder().encode(tools).count) ?? .max
    #expect(bytes <= SiblingToolSet.serverByteLimit, sourceLocation: sourceLocation)
    #expect(Set(tools.map(\.name)).count == tools.count, "unique names", sourceLocation: sourceLocation)
    for t in tools {
        #expect(SiblingToolNames.isValid(t.name), "\(t.name)", sourceLocation: sourceLocation)
        #expect(t.description.count <= 4000, sourceLocation: sourceLocation)
        #expect(t.parameters["type"] == "object", sourceLocation: sourceLocation)
    }
    let names = Set(tools.map(\.name))
    for r in results { #expect(names.contains(r.tool), "tool result for \(r.tool), which is not among clientTools", sourceLocation: sourceLocation) }
}

@Suite(.serialized) struct SiblingToolTierTests {
    struct Setup {
        var jammer: FakeSibling
        var glimmer: FakeSibling
        var jammerState: TierFakeState
        var glimmerState: TierFakeState
        var jammerSibling: Sibling
        var glimmerSibling: Sibling
        var directory: SiblingDirectory
        var catalog: SiblingCatalog
        func stop() { jammer.stop(); glimmer.stop() }

        /// No request to either sibling carried allowPaid: true.
        func expectNothingPaid() async {
            for r in await jammer.log.requests + glimmer.log.requests {
                #expect(!String(decoding: r.body, as: UTF8.self).contains("\"allowPaid\":true"), "\(r.path)")
            }
        }
    }

    func setUp(jammerOperations: JSONValue = tieredJammerOperations, glimmerOperations: JSONValue = tieredGlimmerOperations) async throws -> Setup {
        let jState = TierFakeState(), gState = TierFakeState()
        let jammer = try await startTierFake(appName: "Jammer", operations: jammerOperations, state: jState)
        let glimmer = try await startTierFake(appName: "Glimmer", operations: glimmerOperations, state: gState)
        let j = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [jammer.port])
        let g = Sibling(slug: "glimmer", appName: "Glimmer", displayName: "Glimmer", bundleIdentifier: "com.brattoo.glimmer", ports: [glimmer.port])
        let directory = SiblingDirectory.forTests()
        let (catalog, missing) = await SiblingCatalog.load(from: [g, j], directory: directory)
        #expect(missing.isEmpty)
        return Setup(jammer: jammer, glimmer: glimmer, jammerState: jState, glimmerState: gState, jammerSibling: j,
                     glimmerSibling: g, directory: directory, catalog: catalog)
    }

    func names(_ offer: SiblingToolOffer, _ catalog: SiblingCatalog) throws -> [String] {
        try offer.tools(from: catalog).tools.map(\.name)
    }

    // MARK: Which siblings

    @Test func onlyTheRelevantSiblingsCoreIsOffered() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let jammerCore = ["jammer_gain", "jammer_echo", "jammer_fade_in", "jammer_more_tools"]
        let glimmerCore = ["glimmer_add_text", "glimmer_add_waveform", "glimmer_generate_layer", "glimmer_more_tools"]

        // An audio clip selected: Jämmer's material, and only Jämmer's core.
        let clip = SiblingToolOffer(for: SiblingToolContext(message: "Skruva upp volymen", audioClipSelected: true), in: s.catalog)
        #expect(clip.siblings == ["jammer"])
        #expect(try names(clip, s.catalog) == jammerCore)

        // A cover, or an image selected: Glimmer.
        for context in [SiblingToolContext(message: "Gör ett omslag till det här avsnittet"),
                        SiblingToolContext(message: "make a cover for this episode"),
                        SiblingToolContext(message: "Byt skivomslaget"),
                        SiblingToolContext(message: "Gör den här bilden ljusare", imageSelected: true)] {
            let offer = SiblingToolOffer(for: context, in: s.catalog)
            #expect(try names(offer, s.catalog) == glimmerCore, "\(context.message)")
        }

        // Named, in any form: Jämmer, Jammer, Jämmers, jämmern, Glimmers.
        for (text, expected) in [("Be Jämmer normalisera", ["jammer"]), ("öppna i jammer", ["jammer"]),
                                 ("Jämmers eko", ["jammer"]), ("skicka till jämmern", ["jammer"]),
                                 ("Glimmers filter", ["glimmer"]), ("Jammer och Glimmer båda", ["glimmer", "jammer"])] {
            #expect(SiblingToolOffer(for: SiblingToolContext(message: text), in: s.catalog).siblings == expected, "\(text)")
        }

        // Already in the conversation: its earlier sibling_calls.
        let history = [CopilotMessage(role: "assistant", content: "", actions: [.siblingCall(id: "1", tool: "glimmer_add_text", args: [:])])]
        let later = SiblingToolOffer(for: SiblingToolContext(message: "lite större text", earlierTools: SiblingToolContext.earlierTools(in: history)),
                                     in: s.catalog)
        #expect(later.siblings == ["glimmer"])

        // Nothing points at a sibling: no sibling tools at all.
        for text in ["Hur många shots har scen 2?", "Flimmer, sammanfatta manuset", "discover the recovery scene"] {
            let none = SiblingToolOffer(for: SiblingToolContext(message: text), in: s.catalog)
            #expect(none.siblings.isEmpty, "\(text)")
            #expect(try none.tools(from: s.catalog).isEmpty)
        }
        // A sibling that isn't running is never offered, even when named.
        let (onlyJammer, _) = await SiblingCatalog.load(from: [s.jammerSibling], directory: s.directory)
        #expect(SiblingToolOffer(for: SiblingToolContext(message: "Glimmer, gör ett omslag"), in: onlyJammer).siblings.isEmpty)
        await s.expectNothingPaid()
    }

    // MARK: Advanced

    @Test func advancedIsNotOfferedUntilRequestedAndACallToItIsInvalid() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let offer = SiblingToolOffer(for: SiblingToolContext(message: "vänd klippet baklänges", audioClipSelected: true), in: s.catalog)
        let offered = try offer.tools(from: s.catalog)
        #expect(offered.entry(forTool: "jammer_reverse") == nil && s.catalog.everything.entry(forTool: "jammer_reverse") != nil,
                "Jämmer has it, but it was not offered")
        // The more-tools tool names what it would add.
        let more = try #require(offered.tools.first { $0.name == "jammer_more_tools" })
        #expect(more.description.contains("reverse, spectral_denoise, pitch_shift"))
        #expect(more.parameters["properties"]?["operations"]?["items"]?["enum"] == .array(["reverse", "spectral_denoise", "pitch_shift"]))

        // A turn that calls a tool that was not offered is invalid as a whole: nothing is sent.
        let calls = [SiblingCall(id: "a", tool: "jammer_gain", args: ["db": 3]), SiblingCall(id: "b", tool: "jammer_reverse")]
        let problems = SiblingCallPlan.validate(calls, tools: offered)
        #expect(problems.map(\.tool) == ["jammer_reverse"])
        #expect(problems.first?.english == "jammer_reverse: unknown tool, not among the tools offered in this request")
        let before = await s.jammer.log.requests.count
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let outcome = await SiblingRoundTrip(editing: FakeTimeline(), projectId: "p1", directory: s.directory) { _ in (source, false) }
            .run(calls, tools: offered, clip: original(), allowPaid: false)
        #expect(outcome.results.allSatisfy { $0.result["status"] == "skipped" })
        #expect(outcome.invalid.map(\.tool) == ["jammer_reverse"])
        #expect(await s.jammer.log.requests.count == before, "not a single request to Jämmer")
        // A more-tools call never reaches a sibling either: it is not an operation.
        #expect(SiblingCallPlan.validate([SiblingCall(id: "m", tool: "jammer_more_tools")], tools: offered).count == 1)
    }

    @Test func theMoreToolsPathAddsTheAdvancedSetAndTheTurnRunsWithIt() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let context = SiblingToolContext(message: "Vänd klippet baklänges och lägg på eko", audioClipSelected: true)
        let offer = SiblingToolOffer(for: context, in: s.catalog)
        let first = try offer.tools(from: s.catalog)
        var memory = SiblingAdvancedTools()
        expectServerAccepts(first.tools)
        let _r1 = offer.answerMoreTools([SiblingCall(id: "x", tool: "jammer_gain", args: ["db": 1])], offered: first, catalog: s.catalog, memory: &memory)
        #expect(_r1 == nil,
                "a reply without more_tools is an ordinary turn")

        // The model asks for more tools (and, too early, for an echo in the same reply).
        let reply = [SiblingCall(id: "m1", tool: "jammer_more_tools"), SiblingCall(id: "e1", tool: "jammer_echo")]
        let _r2 = offer.answerMoreTools(reply, offered: first, catalog: s.catalog, memory: &memory)
        let answer = try #require(_r2)
        #expect(answer.results.map(\.id) == ["m1", "e1"], "every call of the reply is answered")
        #expect(answer.results[0].result["status"] == "done")
        #expect(answer.results[0].result["added"] == .array(["jammer_reverse", "jammer_spectral_denoise", "jammer_pitch_shift"]))
        #expect(answer.results[1].result["status"] == "skipped", "asked again with the new tools")
        #expect(answer.added == ["jammer_reverse", "jammer_spectral_denoise", "jammer_pitch_shift"])
        #expect(answer.siblings.map(\.slug) == ["jammer"])
        #expect(answer.offer.advanced == ["jammer": ["reverse", "spectral_denoise", "pitch_shift"]])
        let names = answer.tools.tools.map(\.name)
        #expect(names == ["jammer_gain", "jammer_echo", "jammer_fade_in", "jammer_reverse", "jammer_spectral_denoise",
                          "jammer_pitch_shift", "jammer_more_tools"])
        #expect(!names.contains { $0.hasPrefix("glimmer_") }, "still only the relevant sibling")
        // The continuation is one the server takes: the more-tools result names an offered tool.
        expectServerAccepts(answer.tools.tools, results: answer.results)
        let body = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(
            CopilotChatBody(message: nil, context: CopilotContext(projectId: "p1", projectName: nil, activeSceneId: nil, activeSceneName: nil,
                                                                  selectedNodeIds: [], viewMode: "timeline", shotCount: nil, sceneCount: nil),
                            history: [], clientTools: answer.tools.tools, toolResults: answer.results)))
        guard case .array(let sent)? = body["toolResults"] else { Issue.record("toolResults"); return }
        #expect(body["message"] == nil && sent.first?["tool"] == "jammer_more_tools")

        // The next reply calls the advanced tool: valid now, and it runs at Jämmer.
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let calls = [SiblingCall(id: "r", tool: "jammer_reverse"), SiblingCall(id: "e", tool: "jammer_echo")]
        #expect(SiblingCallPlan.validate(calls, tools: answer.tools).isEmpty)
        let outcome = await SiblingRoundTrip(editing: FakeTimeline(), projectId: "p1", directory: s.directory) { _ in (source, false) }
            .run(calls, tools: answer.tools, clip: original(), allowPaid: false)
        #expect(outcome.invalid.isEmpty)
        #expect(outcome.results.map { $0.result["status"] } == ["done", "done"], "\(outcome.summary)")
        let steps = await s.jammerState.stepBodies
        #expect(steps.first?["steps"] == .array([.object(["op": "reverse", "params": .object([:])]), .object(["op": "echo", "params": .object([:])])]))
        #expect(steps.allSatisfy { $0["allowPaid"] == false })
        #expect(await s.glimmer.log.requests.allSatisfy { $0.path == "/api/v1/status" || $0.path == "/api/v1/operations" }, "Glimmer untouched")

        // Asking again adds nothing, and `operations` picks only some.
        let _r3 = answer.offer.answerMoreTools([SiblingCall(id: "m2", tool: "jammer_more_tools")], offered: answer.tools, catalog: s.catalog, memory: &memory)
        let again = try #require(_r3)
        #expect(again.added.isEmpty && again.results[0].result["status"] == "done")
        let _r4 = offer.answerMoreTools([SiblingCall(id: "m3", tool: "jammer_more_tools", args: ["operations": .array(["pitch_shift", "nope"])])],
                                                      offered: first, catalog: s.catalog, memory: &memory)
        let some = try #require(_r4)
        #expect(some.added == ["jammer_pitch_shift"])
        #expect(some.results[0].result["unknown"] == JSONValue.array(["nope"]))
        #expect(some.tools.entry(forTool: "jammer_reverse") == nil)
        await s.expectNothingPaid()
    }

    // MARK: The limit

    @Test(.swedish) func theLimitIsNeverExceededAndNothingIsTrimmed() async throws {
        func ops(_ prefix: String, core: Int, advanced: Int) -> [SiblingOperation] {
            (0..<core).map { SiblingOperation(name: "\(prefix)\($0)", description: "", tier: .core) }
                + (0..<advanced).map { SiblingOperation(name: "\(prefix)a\($0)", description: "", tier: .advanced) }
        }
        var catalog = SiblingCatalog()
        catalog.add(.jammer, ops("j", core: 40, advanced: 30))
        catalog.add(.glimmer, ops("g", core: 30, advanced: 5))

        // Each alone fits; both together (70 core) do not, and the request is refused, not trimmed.
        #expect(try SiblingToolOffer(siblings: ["jammer"]).tools(from: catalog).count == 41)
        #expect(throws: SiblingOfferError.tooManyTools(count: 72, limit: 64, siblings: ["Jämmer", "Glimmer"])) {
            try SiblingToolOffer(siblings: ["jammer", "glimmer"]).tools(from: catalog)
        }
        let message = SiblingOfferError.tooManyTools(count: 72, limit: 64, siblings: ["Jämmer", "Glimmer"]).localizedDescription
        #expect(message == "Jämmer och Glimmer har tillsammans 72 verktyg, men Copilot tar högst 64 per fråga. Frågan skickades inte. Be om en app i taget.")
        #expect(throws: SiblingOfferError.self) { try SiblingToolOffer(siblings: ["jammer"]).tools(from: catalog, maxTools: 100, maxBytes: 500) }

        // All of Jämmer's 30 advanced do not fit beside its 40 core: the answer says how many do,
        // and the offer stays as it was.
        let offer = SiblingToolOffer(siblings: ["jammer"])
        let offered = try offer.tools(from: catalog)
        var memory = SiblingAdvancedTools()
        let _r5 = offer.answerMoreTools([SiblingCall(id: "m", tool: "jammer_more_tools")], offered: offered, catalog: catalog, memory: &memory)
        let tooMany = try #require(_r5)
        #expect(tooMany.results[0].result["status"] == "failed")
        #expect(tooMany.results[0].result["error"]?.stringValue?.contains("at most 23 more fit") == true)
        #expect(tooMany.added.isEmpty && tooMany.tools.count == offered.count && tooMany.offer == offer)
        expectServerAccepts(tooMany.tools.tools, results: tooMany.results)
        // Asking for fewer works.
        let _r6 = offer.answerMoreTools([SiblingCall(id: "m", tool: "jammer_more_tools", args: ["operations": .array((0..<23).map { .string("ja\($0)") })])],
                                                     offered: offered, catalog: catalog, memory: &memory)
        let few = try #require(_r6)
        #expect(few.added.count == 23 && few.tools.count == 64)
        expectServerAccepts(few.tools.tools, results: few.results)

        // Whatever the context, a request that goes out stays within the limits.
        for message in ["", "Jämmer", "Glimmer", "Jämmer och Glimmer", "omslag", "eko"] {
            for clip in [false, true] {
                let offer = SiblingToolOffer(for: SiblingToolContext(message: message, audioClipSelected: clip), in: catalog)
                if let set = try? offer.tools(from: catalog) { expectServerAccepts(set.tools) }
            }
        }

        // The old trimming is gone: SiblingToolSet holds what it is given, and the cut is never
        // made by dropping the longest list.
        #expect(catalog.everything.count == 105)
    }

    // MARK: Missing tier

    @Test func aMissingTierCountsAsCore() async throws {
        struct L: Decodable { var operations: [SiblingOperation] }
        let decoded = try JSONDecoder().decode(L.self, from: Data(#"""
            {"operations":[{"name":"a","description":""},{"name":"b","description":"","tier":"advanced"},
                           {"name":"c","description":"","tier":"core"},{"name":"d","description":"","tier":"experimental"}]}
            """#.utf8)).operations
        #expect(decoded.map(\.tier) == [.core, .advanced, .core, .core])

        // A sibling from before tiers (the trimmed Jämmer fake lists none): all of it is core,
        // and there is nothing more to ask for.
        let state = FakeJammerState()
        let fake = try await startFakeJammer(state)
        defer { fake.stop() }
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [fake.port])
        let (catalog, _) = await SiblingCatalog.load(from: [sibling], directory: SiblingDirectory.forTests())
        #expect(catalog.advanced(of: "jammer").isEmpty)
        let offered = try SiblingToolOffer(for: SiblingToolContext(message: "eko", audioClipSelected: true), in: catalog).tools(from: catalog)
        #expect(offered.tools.map(\.name) == ["jammer_gain", "jammer_echo", "jammer_restore", "jammer_measure_loudness", "jammer_cloud_master"])
        #expect(offered.moreToolsSibling(forTool: "jammer_more_tools") == nil)
    }

    @Test func moreToolsNamesAreRecognisedFromTheHistory() {
        #expect(SiblingToolNames.moreToolsSibling("jammer_more_tools")?.slug == "jammer")
        #expect(SiblingToolNames.moreToolsSibling("glimmer_more_tools")?.slug == "glimmer")
        #expect(SiblingToolNames.moreToolsSibling("jammer_gain") == nil)
        // An operation that happens to be called more_tools keeps its name; the door gets a suffix.
        var set = SiblingToolSet(.jammer, [SiblingOperation(name: "more_tools", description: "")])
        set.addMoreTools(.jammer, notOffered: ["x"])
        #expect(set.tools.map(\.name) == ["jammer_more_tools", "jammer_more_tools_2"])
        #expect(set.moreToolsSibling(forTool: "jammer_more_tools_2")?.slug == "jammer" && set.moreToolsSibling(forTool: "jammer_more_tools") == nil)
    }
}

// MARK: - Advanced tools for the whole conversation

@Suite(.serialized) struct SiblingConversationToolTests {
    let tiers = SiblingToolTierTests()

    func keys(_ slug: String, _ names: [String]) -> [SiblingAdvancedTools.Key] { names.map { .init(slug: slug, operation: $0) } }

    @Test func requestedAdvancedToolsStayForTheConversationAndARepeatNeedsNoRound() async throws {
        let s = try await tiers.setUp()
        defer { s.stop() }
        var conversation = SiblingConversationTools()
        let clip = { (text: String) in SiblingToolContext(message: text, audioClipSelected: true) }

        // Message 1: core only; the model asks for `reverse` and then calls it.
        let first = try conversation.offer(for: clip("Vänd klippet baklänges"), history: [], catalog: s.catalog)
        #expect(first.entry(forTool: "jammer_reverse") == nil)
        let _r7 = conversation.answerMoreTools([SiblingCall(id: "m1", tool: "jammer_more_tools", args: ["operations": .array(["reverse"])])],
                                                             catalog: s.catalog)
        let more = try #require(_r7)
        #expect(more.added == ["jammer_reverse"])
        let reverse = [SiblingCall(id: "r1", tool: "jammer_reverse")]
        let _r8 = conversation.answerMoreTools(reverse, catalog: s.catalog)
        #expect(_r8 == nil)
        conversation.noteCalls(reverse)

        // Message 2, "gör det igen": jammer_reverse is offered from the start; no more-tools round.
        let second = try conversation.offer(for: clip("Gör det igen"), history: [], catalog: s.catalog)
        #expect(second.tools.map(\.name) == ["jammer_gain", "jammer_echo", "jammer_fade_in", "jammer_reverse", "jammer_more_tools"])
        let again = [SiblingCall(id: "r2", tool: "jammer_reverse")]
        let _r9 = conversation.answerMoreTools(again, catalog: s.catalog)
        #expect(_r9 == nil, "no extra round")
        #expect(SiblingCallPlan.validate(again, tools: conversation.offered).isEmpty)
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let outcome = await SiblingRoundTrip(editing: FakeTimeline(), projectId: "p1", directory: s.directory) { _ in (source, false) }
            .run(again, tools: conversation.offered, clip: original(), allowPaid: false)
        #expect(outcome.results.map { $0.result["status"] } == ["done"], "\(outcome.summary)")
        #expect(await s.jammerState.stepBodies.last?["steps"] == .array([.object(["op": "reverse", "params": .object([:])])]))

        // A message about something else offers only that; Jämmer's advanced tool waits…
        let cover = try conversation.offer(for: SiblingToolContext(message: "Gör ett omslag"), history: [], catalog: s.catalog)
        #expect(!cover.tools.contains { $0.name.hasPrefix("jammer_") })
        #expect(conversation.memory.leastRecentlyUsedFirst == keys("jammer", ["reverse"]))
        // …and is back when Jämmer is.
        let back = try conversation.offer(for: clip("Och en gång till"), history: [], catalog: s.catalog)
        #expect(back.entry(forTool: "jammer_reverse") != nil)
        await s.expectNothingPaid()
    }

    @Test func atTheLimitTheLeastRecentlyUsedAdvancedToolsGoFirst() throws {
        func ops(_ prefix: String, core: Int, advanced: Int) -> [SiblingOperation] {
            (0..<core).map { SiblingOperation(name: "\(prefix)\($0)", description: "", tier: .core) }
                + (0..<advanced).map { SiblingOperation(name: "\(prefix)a\($0)", description: "", tier: .advanced) }
        }
        var catalog = SiblingCatalog()
        catalog.add(.jammer, ops("j", core: 40, advanced: 30))
        catalog.add(.glimmer, ops("g", core: 10, advanced: 1))
        func ja(_ r: Range<Int>) -> [String] { r.map { "ja\($0)" } }
        func ask(_ names: [String], _ c: inout SiblingConversationTools) throws -> SiblingToolOffer.MoreTools {
            let _r10 = c.answerMoreTools([SiblingCall(id: UUID().uuidString, tool: "jammer_more_tools",
                                                        args: ["operations": .array(names.map(JSONValue.string))])], catalog: catalog)
            return try #require(_r10)
        }
        var c = SiblingConversationTools()
        try c.offer(for: SiblingToolContext(message: "Jämmer"), history: [], catalog: catalog)
        #expect(c.offered.count == 41)
        #expect(try ask(ja(0..<10), &c).added.count == 10)
        #expect(try ask(ja(10..<20), &c).added.count == 10)
        #expect(c.offered.count == 61)
        // Calls to ja0…ja4 are uses; asking again for ja5 is one too.
        c.noteCalls(ja(0..<5).map { SiblingCall(id: $0, tool: "jammer_\($0)") })
        #expect(try ask(["ja5"], &c).added.isEmpty)
        #expect(c.memory.leastRecentlyUsedFirst == keys("jammer", ja(6..<10) + ja(10..<20) + ja(0..<5) + ["ja5"]))

        // Five more do not fit (66 > 64): the two least recently used make room.
        let five = try ask(ja(20..<25), &c)
        #expect(five.added == ja(20..<25).map { "jammer_\($0)" })
        #expect(five.evicted == keys("jammer", ["ja6", "ja7"]))
        #expect(five.results[0].result["removed"] == .array(["jammer_ja6", "jammer_ja7"]))
        #expect(c.offered.count == 64)
        expectServerAccepts(c.offered.tools, results: five.results)

        // A message about both apps: Glimmer's 11 core tools need room, so 11 more go, oldest first.
        try c.offer(for: SiblingToolContext(message: "Jämmer och Glimmer"), history: [], catalog: catalog)
        #expect(c.offered.count == 64)
        expectServerAccepts(c.offered.tools)
        #expect(c.memory.leastRecentlyUsedFirst == keys("jammer", ["ja19"] + ja(0..<5) + ["ja5"] + ja(20..<25)))
        #expect(c.offered.entry(forTool: "jammer_ja18") == nil && c.offered.entry(forTool: "jammer_ja19") != nil)
        #expect(c.offered.entry(forTool: "glimmer_g9") != nil, "core is never what goes")

        // When even the core tools don't fit, the request is refused and nothing is forgotten.
        var tight = c
        #expect(throws: SiblingOfferError.self) {
            try tight.offer(for: SiblingToolContext(message: "Jämmer och Glimmer"), history: [], catalog: catalog, maxTools: 40)
        }
        #expect(tight.memory == c.memory)
    }

    @Test func aNewConversationClearsThemAndARelaunchDerivesThemFromTheHistory() async throws {
        let s = try await tiers.setUp()
        defer { s.stop() }
        let clip = SiblingToolContext(message: "eko", audioClipSelected: true)
        let history = [
            CopilotMessage(role: "user", content: "vänd och pitcha"),
            CopilotMessage(role: "assistant", content: "", actions: [
                .siblingCall(id: "m", tool: "jammer_more_tools", args: ["operations": .array(["reverse", "pitch_shift"])])]),
            CopilotMessage(role: "assistant", content: "", actions: [.siblingCall(id: "r", tool: "jammer_reverse", args: [:])]),
        ]

        // After a relaunch: the history says reverse and pitch_shift were asked for, reverse used last.
        var relaunched = SiblingConversationTools()
        let offered = try relaunched.offer(for: clip, history: history, catalog: s.catalog)
        #expect(offered.entry(forTool: "jammer_reverse") != nil && offered.entry(forTool: "jammer_pitch_shift") != nil)
        #expect(offered.entry(forTool: "jammer_spectral_denoise") == nil)
        #expect(relaunched.memory.leastRecentlyUsedFirst == keys("jammer", ["pitch_shift", "reverse"]))
        // The in-memory set is what counts from then on (the history is not read again).
        _ = relaunched.answerMoreTools([SiblingCall(id: "m2", tool: "jammer_more_tools", args: ["operations": .array(["spectral_denoise"])])],
                                       catalog: s.catalog)
        try relaunched.offer(for: clip, history: history, catalog: s.catalog)
        #expect(relaunched.offered.entry(forTool: "jammer_spectral_denoise") != nil)

        // "Rensa historik": a new conversation offers core only again, whatever history is passed.
        relaunched.reset()
        #expect(relaunched.memory.isEmpty && relaunched.offered.isEmpty)
        let fresh = try relaunched.offer(for: clip, history: history, catalog: s.catalog)
        #expect(fresh.tools.map(\.name) == ["jammer_gain", "jammer_echo", "jammer_fade_in", "jammer_more_tools"])
        await s.expectNothingPaid()
    }
}
