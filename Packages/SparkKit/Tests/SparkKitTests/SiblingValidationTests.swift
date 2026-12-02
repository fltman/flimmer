import Foundation
import Testing
@testable import SparkKit

// The whole turn is checked before the first request: unknown tools and arguments outside an
// operation's JSON Schema stop it, every call is reported skipped, and nothing reaches Jämmer.

@Suite(.swedish) struct SiblingSchemaTests {
    let echo: JSONValue = .object([
        "type": "object", "additionalProperties": false, "required": .array(["delay"]),
        "properties": .object([
            "delay": .object(["type": "number", "minimum": 0.02, "maximum": 2]),
            "feedback": .object(["type": "number", "exclusiveMaximum": 1]),
            "count": .object(["type": "integer"]),
            "shape": .object(["type": "string", "enum": .array(["equal_power", "linear"])]),
            "tail": .object(["type": "boolean"]),
            "tracks": .object(["type": "array", "items": .object(["type": "string"])]),
            "range": .object(["type": "object", "required": .array(["start"]),
                              "properties": .object(["start": .object(["type": "number", "minimum": 0])])]),
            "label": .object(["type": .array(["string", "null"])]),
        ]),
    ])

    func issues(_ args: [String: JSONValue]) -> [SiblingSchemaIssue] { SiblingSchema.validate(.object(args), against: echo) }

    @Test func validArgumentsPass() {
        #expect(issues(["delay": 0.3, "feedback": 0.4, "count": 3, "shape": "linear", "tail": true,
                        "tracks": .array(["t1", "t2"]), "range": .object(["start": 1]), "label": .null]).isEmpty)
        #expect(issues(["delay": 2]).isEmpty, "the maximum itself is allowed")
    }

    @Test func missingRequired() {
        #expect(issues(["tail": true]) == [SiblingSchemaIssue(field: "delay", problem: .missing)])
        #expect(issues(["tail": true])[0].userText == "”delay” saknas men krävs.")
    }

    @Test func badEnum() {
        let found = issues(["delay": 0.3, "shape": "cubic"])
        #expect(found == [SiblingSchemaIssue(field: "shape", problem: .notAllowed(["equal_power", "linear"], got: "cubic"))])
        #expect(found[0].english == #""shape" must be one of ["equal_power","linear"], got "cubic""#)
        #expect(found[0].userText == "”shape” är ”cubic” men får bara vara ”equal_power” eller ”linear”.")
    }

    @Test func outOfRangeNumbers() {
        let found = issues(["delay": 5])
        #expect(found == [SiblingSchemaIssue(field: "delay", problem: .aboveMaximum(2, exclusive: false, got: 5))])
        #expect(found[0].userText == "”delay” är 5 men får vara högst 2.")
        #expect(issues(["delay": 0.01])[0].userText == "”delay” är 0,01 men måste vara minst 0,02.")
        #expect(issues(["delay": 0.3, "feedback": 1]) == [SiblingSchemaIssue(field: "feedback", problem: .aboveMaximum(1, exclusive: true, got: 1))])
    }

    @Test func wrongTypes() {
        #expect(issues(["delay": "0.3"]) == [SiblingSchemaIssue(field: "delay", problem: .wrongType(expected: ["number"], got: "string"))])
        #expect(issues(["delay": "0.3"])[0].userText == "”delay” ska vara ett tal, inte en text.")
        #expect(issues(["delay": 0.3, "count": 1.5])[0].problem == .wrongType(expected: ["integer"], got: "number"))
        #expect(issues(["delay": 0.3, "tail": "yes"])[0].field == "tail")
        #expect(issues(["delay": 0.3, "label": 3])[0].problem == .wrongType(expected: ["string", "null"], got: "number"))
        #expect(SiblingSchema.validate(.array([]), against: echo) == [SiblingSchemaIssue(field: "", problem: .wrongType(expected: ["object"], got: "array"))])
    }

    @Test func extraPropertyWhenAdditionalPropertiesIsFalse() throws {
        let found = issues(["delay": 0.3, "speed": 2])
        #expect(found.count == 1 && found[0].field == "speed")
        guard case .unknownProperty(let valid) = found[0].problem else { Issue.record("not an unknown property"); return }
        #expect(valid.contains("delay") && valid == valid.sorted())
        #expect(found[0].english.hasPrefix(#"unknown property "speed"; valid names: "#) && found[0].english.contains("delay"))
        #expect(found[0].userText.hasPrefix("”speed” är ingen parameter som operationen tar. Giltiga namn: "))
        // Below the top level, without additionalProperties: false, extra properties are fine.
        let range = try #require(echo["properties"]?["range"])
        #expect(SiblingSchema.validate(.object(["start": 1, "extra": true]), against: range, closedTop: false).isEmpty)
    }

    @Test func nestedObjectsAndArrays() {
        #expect(issues(["delay": 0.3, "tracks": .array(["t1", 7])]) == [SiblingSchemaIssue(field: "tracks[1]", problem: .wrongType(expected: ["string"], got: "number"))])
        #expect(issues(["delay": 0.3, "range": .object([:])]) == [SiblingSchemaIssue(field: "range.start", problem: .missing)])
        #expect(issues(["delay": 0.3, "range": .object(["start": -1])])[0].field == "range.start")
    }

    @Test func everyProblemIsListed() {
        #expect(issues(["shape": "x", "speed": 1]).map(\.field) == ["delay", "shape", "speed"])
    }
}

@Suite(.swedish) struct SiblingTurnValidationTests {
    let tools: SiblingToolSet = {
        struct L: Decodable { let operations: [SiblingOperation] }
        return SiblingToolSet(.jammer, try! JSONDecoder().decode(L.self, from: AgentHTTPResponse.encodeJSON(fakeJammerOperations)).operations)
    }()

    @Test func unknownTool() {
        let problems = SiblingCallPlan.validate([SiblingCall(id: "a", tool: "jammer_gain", args: ["db": 3]),
                                                 SiblingCall(id: "b", tool: "jammer_reverb", args: ["size": 1])], tools: tools)
        #expect(problems == [SiblingTurnProblem(callId: "b", tool: "jammer_reverb", issue: nil)])
        #expect(problems[0].userText == "jammer_reverb fanns inte bland verktygen Copilot fick i frågan.")
    }

    @Test func theDocumentIdIsFilledInByTheRoundTrip() {
        #expect(SiblingCallPlan.validate([SiblingCall(id: "r", tool: "jammer_restore", args: ["kind": "dehum"]),
                                          SiblingCall(id: "s", tool: "jammer_restore", args: ["id": "selected-clip", "kind": "declip"])],
                                         tools: tools).isEmpty)
        #expect(SiblingCallPlan.validate([SiblingCall(id: "r", tool: "jammer_restore", args: ["kind": "dehiss"])], tools: tools)
                == [SiblingTurnProblem(callId: "r", tool: "jammer_restore",
                                       issue: SiblingSchemaIssue(field: "kind", problem: .notAllowed(["dehum", "declip"], got: "dehiss")))])
    }

    @Test func aValidTurnHasNoProblems() {
        #expect(SiblingCallPlan.validate([SiblingCall(id: "a", tool: "jammer_gain", args: ["db": 6]),
                                          SiblingCall(id: "b", tool: "jammer_echo", args: ["delay": 0.3, "feedback": 0.4, "mix": 0.35, "tail": true])],
                                         tools: tools).isEmpty)
    }
}

@Suite(.serialized, .swedish) struct SiblingTurnRejectionTests {
    func setUp() async throws -> (FakeSibling, FakeJammerState, SiblingDirectory, SiblingToolSet) {
        let state = FakeJammerState()
        let fake = try await startFakeJammer(state)
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [fake.port])
        let directory = SiblingDirectory.forTests()
        let tools = SiblingToolSet(sibling, try await directory.client(for: sibling).operations())
        return (fake, state, directory, tools)
    }

    /// One bad call in the middle: not a single request reaches Jämmer, every call is skipped
    /// and both the model and the user are told which tool and field.
    @Test func anInvalidTurnSendsNothing() async throws {
        let (fake, state, directory, tools) = try await setUp()
        defer { fake.stop() }
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let before = await fake.log.requests.count
        let timeline = FakeTimeline()
        let rt = SiblingRoundTrip(editing: timeline, projectId: "p1", directory: directory) { _ in (source, false) }
        let calls = [SiblingCall(id: "a", tool: "jammer_gain", args: ["db": 6]),
                     SiblingCall(id: "b", tool: "jammer_echo", args: ["delay": 5, "wet": 1]),
                     SiblingCall(id: "c", tool: "jammer_reverb"),
                     SiblingCall(id: "d", tool: "jammer_gain", args: ["db": 1])]
        let outcome = await rt.run(calls, tools: tools, clip: original(), allowPaid: false)

        #expect(await fake.log.requests.count == before, "not a single request")
        #expect(await state.opened.isEmpty)
        #expect(await timeline.uploads.isEmpty)
        #expect(outcome.take == nil && !outcome.cancelled)
        #expect(outcome.results.map(\.id) == ["a", "b", "c", "d"])
        #expect(outcome.results.allSatisfy { $0.result["status"] == "skipped" })
        #expect(outcome.invalid.map(\.tool) == ["jammer_echo", "jammer_echo", "jammer_reverb"])

        // The model: each call has the whole list; the bad ones say what is wrong with them.
        let echo = outcome.results[1].result
        // (An unknown name comes with the names the operation does take.)
        let echoError = echo["error"]?.stringValue ?? ""
        #expect(echoError.hasPrefix(#"jammer_echo: "delay" must be ≤ 2, got 5; jammer_echo: unknown property "wet"; valid names: "#) && echoError.contains("delay"))
        #expect(outcome.results[0].result["error"] == nil)
        guard case .array(let problems)? = outcome.results[0].result["problems"] else { Issue.record("no problems"); return }
        #expect(problems.map { $0["tool"]?.stringValue } == ["jammer_echo", "jammer_echo", "jammer_reverb"])
        #expect(problems.map { $0["field"]?.stringValue } == ["delay", "wet", nil])
        #expect(problems[0]["error"] == #"jammer_echo: "delay" must be ≤ 2, got 5"#)
        #expect(problems[1]["error"]?.stringValue?.hasPrefix(#"jammer_echo: unknown property "wet"; valid names: "#) == true)
        #expect(problems[2]["error"] == "jammer_reverb: unknown tool, not among the tools offered in this request")
        #expect(outcome.results[2].result["reason"]?.stringValue?.hasPrefix("Nothing in this turn ran") == true)

        // The user, in the card.
        #expect(outcome.summary.hasPrefix("Inget kördes: Copilots plan innehöll fel. jammer_echo: ”delay” är 5 men får vara högst 2. "
                + "jammer_echo: ”wet” är ingen parameter som operationen tar. Giltiga namn: "))
        #expect(outcome.summary.hasSuffix(" jammer_reverb fanns inte bland verktygen Copilot fick i frågan."))
    }

    @Test func aValidTurnStillRuns() async throws {
        let (fake, state, directory, tools) = try await setUp()
        defer { fake.stop() }
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let rt = SiblingRoundTrip(editing: FakeTimeline(), projectId: "p1", directory: directory) { _ in (source, false) }
        let outcome = await rt.run([SiblingCall(id: "a", tool: "jammer_gain", args: ["db": 6]),
                                    SiblingCall(id: "b", tool: "jammer_echo", args: ["delay": 0.3, "tail": true])],
                                   tools: tools, clip: original(), allowPaid: false)
        #expect(outcome.invalid.isEmpty)
        #expect(outcome.results.map { $0.result["status"] } == ["done", "done"])
        #expect(await state.stepBodies.count == 1)
        #expect(outcome.take != nil)
    }
}

@Suite(.swedish) struct SiblingCallStatusTests {
    func result(_ r: JSONValue) -> SiblingToolResult { SiblingToolResult(id: "c", tool: "jammer_gain", args: [:], result: r) }

    @Test func statusFromTheToolResult() {
        #expect(SiblingCallStatus(result(.object(["status": "done"]))) == .done)
        #expect(SiblingCallStatus(result(.object(["integratedLUFS": -16]))) == .done, "an endpoint's own answer")
        #expect(SiblingCallStatus(result(.object(["job": .object(["status": "done"])]))) == .done)
        #expect(SiblingCallStatus(result(.object(["status": "failed", "error": "x"]))) == .failed)
        #expect(SiblingCallStatus(result(.object(["status": "reverted"]))) == .reverted)
        #expect(SiblingCallStatus(result(.object(["status": "skipped", "reason": "an earlier call failed"]))) == .skipped)
        #expect(SiblingCallStatus(result(.object(["status": "skipped", "error": "jammer_echo: bad"]))) == .invalid)
        // Read: both spellings (a sibling may still write the old one). Written: `canceled`.
        #expect(SiblingCallStatus(result(.object(["status": "cancelled"]))) == .cancelled)
        #expect(SiblingCallStatus(result(.object(["status": "canceled"]))) == .cancelled)
        #expect(SiblingCallStatus.canceledWord == "canceled")
        #expect(SiblingRoundTrip.cancelled(SiblingCall(id: "c", tool: "jammer_gain")).result["status"] == "canceled")
    }

    /// A skipped step's row says why, in Swedish; an English reason meant for the model is never shown.
    @Test func aSkippedStepsNote() {
        let earlier = result(.object(["status": "skipped", "reason": "an earlier call failed"]))
        #expect(SiblingCallStatus.note(for: earlier, userReason: nil) == "Ett tidigare steg misslyckades.")
        #expect(SiblingCallStatus.note(for: earlier, userReason: "  ") == "Ett tidigare steg misslyckades.")
        #expect(SiblingCallStatus.note(for: earlier, userReason: "Jämmer kör inte.") == "Jämmer kör inte.")
        let english = result(.object(["status": "skipped", "reason": "Jämmer is not running, so the cover has its title only"]))
        #expect(SiblingCallStatus.note(for: english, userReason: nil) == nil)
        #expect(SiblingCallStatus.note(for: result(.object(["status": "skipped"])), userReason: nil) == nil)
        // Not skipped: no note, whatever is handed in.
        #expect(SiblingCallStatus.note(for: result(.object(["status": "done"])), userReason: "x") == nil)
        #expect(SiblingCallStatus.note(for: result(.object(["status": "failed", "error": "e"])), userReason: "x") == nil)
        #expect(SiblingCallStatus.note(for: result(.object(["status": "skipped", "error": "jammer_echo: bad"])), userReason: "x") == nil, "a fault in the plan has its own words")
        #expect(SiblingCallStatus.rowValue(label: "Hoppades över", note: "Jämmer kör inte.") == "Hoppades över: Jämmer kör inte.")
        #expect(SiblingCallStatus.rowValue(label: "Klart", note: nil) == "Klart")
        #expect(SiblingCallStatus.rowValue(label: "Klart", note: "") == "Klart")
    }

    @Test func iconsAndLabels() {
        #expect(SiblingCallStatus.done.systemImage == "checkmark.circle.fill")
        // A fault in the plan is an error: the octagon, never the triangle (which is a warning).
        #expect(SiblingCallStatus.invalid.systemImage == "xmark.square.fill" && SiblingCallStatus.invalid.label == "Fel i planen")
        #expect(SiblingCallStatus.failed.systemImage == "xmark.square.fill")
        #expect(SiblingCallStatus.skipped.label == "Hoppades över")
        #expect(SiblingCallStatus.allCases.filter { $0 != .done }.allSatisfy { !$0.systemImage.hasPrefix("checkmark") }, "only done is a checkmark")
        // One symbol per meaning: the two errors share the octagon (their words differ), the rest are each their own.
        #expect(Set(SiblingCallStatus.allCases.map(\.systemImage)).count == SiblingCallStatus.allCases.count - 1)
        #expect(SiblingCallStatus.cardTitle([.done, .done]) == "Klart")
        #expect(SiblingCallStatus.cardTitle([.skipped, .invalid]) == "Kördes inte")
        #expect(SiblingCallStatus.cardTitle([.done, .failed, .skipped]) == "Delvis klart")
        #expect(SiblingCallStatus.cardTitle([.done, .cancelled]) == "Avbrutet")
    }

    /// A rejected turn: no call shows a checkmark, and the offending ones are marked.
    @Test func aRejectedTurnShowsNoCheckmarks() {
        let calls = [SiblingCall(id: "a", tool: "jammer_gain", args: ["db": 1]), SiblingCall(id: "b", tool: "jammer_reverb")]
        let outcome = SiblingRoundTrip.rejected(calls, [SiblingTurnProblem(callId: "b", tool: "jammer_reverb", issue: nil)])
        #expect(outcome.results.map(SiblingCallStatus.init) == [.skipped, .invalid])
    }
}

// A SIBLING'S PARAMS ARE CLOSED AT THE TOP, AND NESTED SETTINGS ARE CHECKED PER TYPE
// (the series' shared rules, 2026-11-16; Sources/SparkKit/Siblings/SiblingSchema.swift).
@Suite struct SiblingClosedSchemaTests {
    /// As Glimmer publishes `add_adjustment`: closed, the settings per type under `x-byType`.
    static let adjustment: JSONValue = .object([
        "type": "object", "additionalProperties": false, "required": .array(["type"]),
        "properties": .object([
            "type": .object(["type": "string", "enum": .array(["exposure", "vibrance"])]),
            "params": .object(["type": "object", "description": "Settings of the type.", "x-byType": .object([
                "exposure": .object(["type": "object", "additionalProperties": false, "properties": .object([
                    "exposure": .object(["type": "number", "minimum": -5, "maximum": 5, "default": 0]),
                    "offset": .object(["type": "number", "minimum": -0.5, "maximum": 0.5, "default": 0]),
                ])]),
                "vibrance": .object(["type": "object", "additionalProperties": false, "properties": .object([
                    "vibrance": .object(["type": "number", "minimum": -100, "maximum": 100, "default": 0]),
                ])]),
            ])]),
            "rationale": .object(["type": "string"]),
        ]),
    ])
    /// As a sibling that does not say `additionalProperties` at all (Jämmer's `gain`).
    static let gain: JSONValue = .object(["type": "object", "properties": .object(["db": .object(["type": "number"])]), "required": .array(["db"])])

    @Test func aNameThatIsNotInPropertiesIsRefusedAtTheTopWithTheValidNames() {
        let found = SiblingSchema.validate(.object(["db": 3, "decibel": 3]), against: Self.gain)
        #expect(found == [SiblingSchemaIssue(field: "decibel", problem: .unknownProperty(valid: ["db"]))])
        #expect(found[0].english == #"unknown property "decibel"; valid names: db"#)
        #expect(SiblingSchema.validate(.object(["db": 3]), against: Self.gain).isEmpty)
    }

    @Test func rationaleIsAlwaysAcceptedAndMustBeAString() {
        #expect(SiblingSchema.validate(.object(["db": 3, "rationale": "the dialogue is too quiet"]), against: Self.gain).isEmpty)
        #expect(SiblingSchema.validate(.object(["db": 3, "rationale": 5]), against: Self.gain)
            == [SiblingSchemaIssue(field: "rationale", problem: .wrongType(expected: ["string"], got: "number"))])
        #expect(SiblingSchema.validate(.object(["type": "exposure", "rationale": "x"]), against: Self.adjustment).isEmpty)
    }

    @Test func whatTheSchemaLeavesOpenStaysOpen() {
        // It says so.
        let open: JSONValue = .object(["type": "object", "properties": .object(["a": .object(["type": "number"])]), "additionalProperties": true])
        #expect(SiblingSchema.validate(.object(["a": 1, "anything": "goes"]), against: open).isEmpty)
        // A schema for the rest.
        let rest: JSONValue = .object(["type": "object", "properties": .object([:]), "additionalProperties": .object(["type": "number"])])
        #expect(SiblingSchema.validate(.object(["x": 1]), against: rest).isEmpty)
        #expect(SiblingSchema.validate(.object(["x": "one"]), against: rest).count == 1)
        // No `properties` at all.
        #expect(SiblingSchema.validate(.object(["anything": 1]), against: .object(["type": "object"])).isEmpty)
        // A nested `type: object` without content lets anything through.
        let nested: JSONValue = .object(["type": "object", "properties": .object(["settings": .object(["type": "object"]),
                                                                             "range": .object(["type": "object", "properties": .object(["start": .object(["type": "number"])])])])])
        #expect(SiblingSchema.validate(.object(["settings": .object(["whatever": true]), "range": .object(["start": 1, "extra": 2])]), against: nested).isEmpty)
        #expect(SiblingSchema.validate(.object(["settings": .object([:]), "setings": 1]), against: nested).map(\.field) == ["setings"])
    }

    @Test func nestedSettingsAreCheckedAgainstTheSchemaOfTheStepsType() {
        func issues(_ args: [String: JSONValue]) -> [SiblingSchemaIssue] { SiblingSchema.validate(.object(args), against: Self.adjustment) }
        #expect(issues(["type": "exposure", "params": .object(["exposure": 1.5, "offset": 0.1])]).isEmpty)
        #expect(issues(["type": "exposure", "params": .object([:])]).isEmpty)
        #expect(issues(["type": "exposure"]).isEmpty)
        // A name of another type, and a misspelt one: refused with this type's names.
        #expect(issues(["type": "exposure", "params": .object(["vibrance": 20])])
            == [SiblingSchemaIssue(field: "params.vibrance", problem: .unknownProperty(valid: ["exposure", "offset"]))])
        #expect(issues(["type": "vibrance", "params": .object(["vibranse": 20])])[0].english == #"unknown property "params.vibranse"; valid names: vibrance"#)
        // The limits of this type.
        #expect(issues(["type": "exposure", "params": .object(["exposure": 9])])
            == [SiblingSchemaIssue(field: "params.exposure", problem: .aboveMaximum(5, exclusive: false, got: 9))])
        #expect(issues(["type": "vibrance", "params": .object(["vibrance": "much"])])[0].problem == .wrongType(expected: ["number"], got: "string"))
        // A type the table does not have is the enum's business; the settings are then not judged.
        #expect(issues(["type": "sepia", "params": .object(["x": 1])]).map(\.field) == ["type"])
    }

    @Test func theModelGetsTheSchemaWithoutThePerTypeTables() throws {
        let sent = SiblingSchema.forModel(Self.adjustment)
        #expect(sent["properties"]?["params"]?["x-byType"] == nil)
        #expect(sent["properties"]?["params"]?["description"] == "Settings of the type.")
        #expect(sent["additionalProperties"] == false && sent["required"] == .array(["type"]))
        #expect(sent["properties"]?["type"] == Self.adjustment["properties"]?["type"])
        // What goes along as `clientTools` is that form; the check before the call still has the tables.
        let glimmer = Sibling(slug: "glimmer", appName: "Glimmer", displayName: "Glimmer", bundleIdentifier: "com.brattoo.glimmer", ports: [1])
        var tools = SiblingToolSet()
        tools.add(glimmer, [SiblingOperation(name: "add_adjustment", description: "Adds an adjustment layer.", params: Self.adjustment)])
        let tool = try #require(tools.tools.first)
        #expect(tool.parameters == sent)
        let call = SiblingCall(id: "c1", tool: tool.name, args: ["type": "exposure", "params": .object(["gamma": 1])])
        #expect(SiblingCallPlan.validate([call], tools: tools).map(\.issue?.field) == ["params.gamma"])
    }

    /// `rationale` goes in the query where the body is not JSON (Glimmer's add_image).
    @Test func rationaleGoesInTheQueryWhereTheBodyIsNotJSON() {
        let addImage = SiblingOperation(name: "add_image", description: "", params: .object(["type": "object", "additionalProperties": false, "properties": .object([
            "id": .object(["type": "string", "x-in": "path"]), "name": .object(["type": "string", "x-in": "query"]), "rationale": .object(["type": "string"]),
        ])]))
        #expect(addImage.rationaleInQuery)
        let step = SiblingOperation(name: "gain", description: "", params: Self.gain)
        #expect(!step.rationaleInQuery)
        #expect(!SiblingOperation(name: "x", description: "", params: .object(["type": "object", "properties": .object([:])])).rationaleInQuery)
    }
}

