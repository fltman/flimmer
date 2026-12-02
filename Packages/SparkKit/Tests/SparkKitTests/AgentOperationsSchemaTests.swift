import Foundation
import Testing
@testable import SparkKit

/// `GET /api/v1/operations` in the family's shape (the series' shared rules): `params` is a JSON Schema
/// generated from the same registry as the router and the guide, with `x-in` outside the body.
@Suite struct AgentOperationsSchemaTests {
    static let jsonTypes: Set<String> = ["object", "array", "string", "number", "integer", "boolean", "null"]

    private func types(_ schema: JSONValue?) -> [String] {
        switch schema?["type"] {
        case .string(let t)?: [t]
        case .array(let list)?: list.compactMap(\.stringValue)
        default: []
        }
    }

    @Test func everyEntryHasTheSharedShape() throws {
        for op in AgentOperations.all {
            guard case .object(let entry) = op.json else { Issue.record("\(op.name)"); continue }
            #expect(Set(entry.keys).isSuperset(of: ["name", "description", "params", "paid", "undoable", "startsJob", "tier", "call"]), "\(op.name)")
            #expect(entry["tier"] == .string(op.tier.rawValue), "\(op.name)")
            #expect(entry["name"] == .string(op.name), "names keep their dots")
            #expect(entry["description"] == .string(op.summary))
            #expect(entry["call"]?["method"] == .string(op.method.rawValue), "every Flimmer operation has a call")
            #expect(entry["call"]?["path"] == .string(op.path))
            #expect(entry["paid"] == .bool(op.paid) && entry["undoable"] == .bool(op.undoable) && entry["startsJob"] == .bool(op.startsJob))
        }
    }

    /// the series' shared rules: every operation has a tier, 10–15 of them core, every core name real.
    @Test func everyOperationHasATierAndTheCoreSetIsSmall() throws {
        let names = Set(AgentOperations.all.map(\.name))
        #expect(AgentOperations.core.isSubset(of: names), "unknown core names: \(AgentOperations.core.subtracting(names))")
        let core = AgentOperations.all.filter { $0.tier == .core }
        #expect((10...15).contains(core.count))
        for name in ["status.get", "projects.list", "projects.open", "mode.set", "canvas.get", "canvas.addNote",
                     "canvas.updateNode", "canvas.deleteNode", "shots.list", "shots.update", "tracks.list", "generate.queue", "jobs.get"] {
            #expect(AgentOperations.named(name)?.tier == .core, "\(name)")
        }
        for name in ["guide.get", "batch.run", "shots.delete", "tracks.delete", "commands.run", "jobs.cancel"] {
            #expect(AgentOperations.named(name)?.tier == .advanced, "\(name)")
        }
        // The listing as a sibling decodes it: the tier survives, and the guide names it.
        let listing = AgentHTTPResponse.encodeJSON(.object(["operations": .array(AgentOperations.all.map(\.json))]))
        struct L: Decodable { var operations: [SiblingOperation] }
        let decoded = try JSONDecoder().decode(L.self, from: listing).operations
        #expect(decoded.filter { $0.tier == .core }.map(\.name) == core.map(\.name))
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")
        #expect(guide.contains("### Core and advanced"))
        #expect(guide.contains("Tier: core. Requires") && guide.contains("Tier: advanced. Requires"))
    }

    /// The schema is a JSON Schema object: every property typed, `required` a subset of the
    /// properties, `x-in` only where the router expects the value outside the body.
    @Test func paramsAreJSONSchemaShaped() throws {
        for op in AgentOperations.all {
            let schema = op.paramsSchema
            #expect(schema["type"] == "object", "\(op.name)")
            #expect(schema["additionalProperties"] == false, "unknown fields are refused, as the router does")
            guard case .object(let properties)? = schema["properties"], case .array(let required)? = schema["required"] else {
                Issue.record("\(op.name): properties and required"); continue
            }
            #expect(Set(properties.keys) == Set(op.params.map(\.name) + ["rationale"]), "\(op.name)")
            let requiredNames = required.compactMap(\.stringValue)
            #expect(requiredNames.count == required.count)
            #expect(Set(requiredNames) == Set(op.params.filter(\.required).map(\.name)), "\(op.name)")
            #expect(Set(requiredNames).isSubset(of: properties.keys))
            for param in op.params {
                let property = properties[param.name]
                let t = types(property)
                #expect(!t.isEmpty && Set(t).isSubset(of: Self.jsonTypes), "\(op.name).\(param.name) has a JSON type")
                #expect(property?["description"] == .string(param.description))
                switch param.location {
                case .body: #expect(property?["x-in"] == nil, "body is the default: no x-in")
                case .path, .query: #expect(property?["x-in"] == .string(param.location.rawValue), "\(op.name).\(param.name)")
                }
                if case .array(let values)? = property?["enum"] {
                    // Every enum value fits the declared type(s).
                    for v in values {
                        let ok = (v.stringValue != nil && t.contains("string")) || (v.isNull && t.contains("null"))
                        #expect(ok, "\(op.name).\(param.name) enum value \(v)")
                    }
                }
            }
            // Path parameters are exactly the `{segments}` of call.path.
            let inTemplate = Set(op.pathSegments.filter { $0.hasPrefix("{") }.map { String($0.dropFirst().dropLast()) })
            let markedPath = Set(properties.filter { $0.value["x-in"] == "path" }.map(\.key))
            #expect(inTemplate == markedPath, "\(op.name)")
        }
    }

    /// The schema agrees with what the router's validation accepts.
    @Test func schemaMatchesValidation() throws {
        #expect(AgentParam.Kind.integer(0...3).schema == .object(["type": "integer", "minimum": 0, "maximum": 3]))
        #expect(AgentParam.Kind.nonEmptyString.schema["minLength"] == 1)
        #expect(AgentParam.Kind.oneOf(["a", "b"]).schema == .object(["type": "string", "enum": .array(["a", "b"])]))
        #expect(AgentParam.Kind.nullableOneOf(["a"]).schema == .object(["type": .array(["string", "null"]), "enum": .array(["a", nil])]))
        let day = AgentParam.Kind.nullableDay.schema
        let patternText = try #require(day["pattern"]?.stringValue)
        let pattern = try Regex(patternText)
        #expect("2026-12-01".wholeMatch(of: pattern) != nil && AgentAPI.isDay("2026-12-01"))
        #expect("1 dec".wholeMatch(of: pattern) == nil && !AgentAPI.isDay("1 dec"))
    }

    /// Turned into tools the way an assistant does (`flimmer_<name>`), every name is valid for
    /// LLM providers and maps back to one operation.
    @Test func operationsMakeValidToolNames() {
        let names = AgentOperations.all.map { SiblingToolNames.toolName(slug: "flimmer", operation: $0.name) }
        for name in names { #expect(name.wholeMatch(of: /[a-zA-Z0-9_-]{1,64}/) != nil, "\(name)") }
        #expect(Set(names).count == names.count)
        #expect(names.contains("flimmer_canvas_addNote"))
    }

    /// Flimmer has no documents: the frontmost project and the selection stand in for a
    /// sibling's frontmost document, documented in the registry and the guide.
    @Test func frontmostProjectAndSelectionAreDocumented() throws {
        func example(_ name: String) throws -> JSONValue {
            let operation = try #require(AgentOperations.named(name))
            return try JSONDecoder().decode(JSONValue.self, from: Data(AgentGuide.compact(operation.example.response).utf8))
        }
        guard case .array(let projects)? = try example("projects.list")["projects"] else { Issue.record("projects"); return }
        #expect(projects.first?["frontmost"] == true)
        let status = try example("status.get")
        #expect(status["project"]?["frontmost"] == true)
        #expect(status["selection"]?["audioClip"]?["id"] != nil)
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")
        #expect(guide.contains(#""frontmost": true"#) && guide.contains("`selection`"))
    }

    @Test func listingServesTheSchema() async throws {
        let api = AgentAPI(port: 9002) { _, _ in .null }
        let request = AgentHTTPRequest(method: "GET", target: "/api/v1/operations", path: "/api/v1/operations",
                                       headers: ["Host": "127.0.0.1:9002"])
        let body = try JSONDecoder().decode(JSONValue.self, from: await api.handle(request).body)
        guard case .array(let ops)? = body["operations"] else { Issue.record("no operations"); return }
        let note = ops.first { $0["name"] == "canvas.updateNode" }
        #expect(note?["params"]?["properties"]?["id"]?["x-in"] == "path")
        #expect(note?["params"]?["properties"]?["text"]?["x-in"] == nil)
        #expect(note?["call"] == .object(["method": "PATCH", "path": "/api/v1/canvas/nodes/{id}"]))
        let script = ops.first { $0["name"] == "scripts.get" }
        #expect(script?["params"]?["properties"]?["format"]?["x-in"] == "query")
    }

    /// The registry a release build serves has no debug operation: those are added only in
    /// DEBUG builds, in the app (`AgentController.operations`), and `Tools/release.sh` refuses
    /// a binary that contains their paths.
    @Test func theRegistryHasNoDebugOperations() {
        for op in AgentOperations.all {
            #expect(!op.name.lowercased().hasPrefix("debug"), "\(op.name)")
            #expect(!op.path.lowercased().contains("/debug"), "\(op.name): \(op.path)")
        }
    }
}
