import Foundation
import Testing
@testable import SparkKit

// EVERY OPERATION REFUSES A PARAMETER IT DOES NOT KNOW, BY NAME, BEFORE ANYTHING IS DONE
// (the series' shared rules, 2026-11-16). The refusal comes from the registry (`AgentAPI.collect` and the
// batch's plan), not from each operation, so a new operation cannot forget it; this walks the
// WHOLE registry to hold it to that. A 2xx answer means every value sent was used, with one
// exception that is published on every operation: `rationale`, accepted and without effect.
@Suite struct AgentUnknownParameterTests {
    actor Calls {
        var list: [(String, [String: JSONValue])] = []
        func add(_ name: String, _ params: [String: JSONValue]) { list.append((name, params)) }
    }

    private func api(_ calls: Calls) -> AgentAPI {
        AgentAPI(port: 9002, operations: AgentOperations.all, perform: { op, params in
            await calls.add(op.name, params)
            return .object(["ok": true])
        }, media: { path, _ in
            await calls.add("media.get", ["path": .string(path)])
            return AgentHTTPResponse(status: 200, contentType: "image/png", body: Data())
        })
    }

    /// A value the kind accepts.
    private func value(_ kind: AgentParam.Kind, _ name: String) -> JSONValue {
        switch kind {
        case .string, .nonEmptyString, .nullableString: name == "path" ? "/uploads/generated/a.png" : "x"
        case .number: 1
        case .integer(let range): .number(Double(range.lowerBound))
        case .boolean: true
        case .array: .array([])
        case .strings: .array(["a"])
        case .steps: .array([.object(["op": "status.get"])])
        case .object: .object([:])
        case .oneOf(let values), .nullableOneOf(let values): .string(values[0])
        case .nullableDay: "2026-11-16"
        case .schema(let schema): schema["type"] == "object" ? .object([:]) : .array([])
        }
    }

    /// A well-formed request for `op`: its required parameters (and `allowPaid` where it is paid),
    /// each where it belongs, plus `extraBody` and `extraQuery`.
    private func request(_ op: AgentOperation, extraBody: [String: JSONValue] = [:], extraQuery: [String: String] = [:]) -> AgentHTTPRequest {
        var path = op.path
        var query = extraQuery
        var body = extraBody
        for p in op.params where p.required || p.location == .path {
            let v = value(p.kind, p.name)
            let text = v.stringValue ?? "1"
            switch p.location {
            case .path: path = path.replacingOccurrences(of: "{\(p.name)}", with: text)
            case .query: query[p.name] = text
            case .body: body[p.name] = v
            }
        }
        if op.paid { body["allowPaid"] = true }
        var headers = ["Host": "127.0.0.1:9002", "X-Flimmer-Agent": "1"]
        let data = body.isEmpty ? Data() : AgentHTTPResponse.encodeJSON(.object(body))
        if !body.isEmpty { headers["Content-Type"] = "application/json" }
        return AgentHTTPRequest(method: op.method.rawValue, target: path, path: path, query: query, headers: headers, body: data)
    }

    private func error(_ response: AgentHTTPResponse) -> (code: String?, message: String, step: Double?) {
        let json = try? JSONDecoder().decode(JSONValue.self, from: response.body)
        return (json?["error"]?["code"]?.stringValue, json?["error"]?["message"]?.stringValue ?? "", json?["error"]?["step"]?.doubleValue)
    }

    @Test func everyOperationRefusesAnUnknownBodyKeyAndAnUnknownQueryParameter() async throws {
        #expect(AgentOperations.all.count >= 37)
        for op in AgentOperations.all {
            let calls = Calls()
            let api = api(calls)
            // The well-formed request is not refused as malformed (so the 400s below are the unknown name's doing).
            let fine = await api.handle(request(op))
            #expect(fine.status != 400, "\(op.name): the well-formed request was refused: \(error(fine).message)")
            let before = await calls.list.count

            // An upload's body is the file itself, not JSON: it has no names (its parameters are in the query).
            if !op.rawBody {
                let body = await api.handle(request(op, extraBody: ["flimmerUnknownKey": "x"]))
                #expect(body.status == 400 && error(body).code == "bad_request", "\(op.name): unknown body key answered \(body.status)")
                #expect(error(body).message.contains("\"flimmerUnknownKey\""), "\(op.name): the message names the key: \(error(body).message)")
            }

            let query = await api.handle(request(op, extraQuery: ["flimmerUnknownQuery": "1"]))
            #expect(query.status == 400 && error(query).code == "bad_request", "\(op.name): unknown query parameter answered \(query.status)")
            #expect(error(query).message.contains("\"flimmerUnknownQuery\""), "\(op.name): \(error(query).message)")

            // A declared name in the wrong place is unknown there too.
            if let inBody = op.params.first(where: { $0.location == .body }) {
                let misplaced = await api.handle(request(op, extraQuery: [inBody.name: "x"]))
                #expect(misplaced.status == 400, "\(op.name): \(inBody.name) in the query")
            }
            #expect(await calls.list.count == before, "\(op.name): something was done for a refused request")
        }
    }

    @Test func aBatchWithAnUnknownParameterInAnyStepIsRefusedWholeBeforeAnyStepRuns() async throws {
        for op in AgentOperations.all where op.batchable {
            let calls = Calls()
            var good: [String: JSONValue] = [:]
            for p in op.params where p.required { good[p.name] = value(p.kind, p.name) }
            good["flimmerUnknownKey"] = "x"
            let steps: JSONValue = .array([.object(["op": "status.get"]), .object(["op": .string(op.name), "params": .object(good)])])
            var body: [String: JSONValue] = ["steps": steps]
            if op.paid { body["allowPaid"] = true }
            let batch = try #require(AgentOperations.named("batch.run"))
            var request = request(batch)
            request.body = AgentHTTPResponse.encodeJSON(.object(body))
            let response = await api(calls).handle(request)
            #expect(response.status == 400 && error(response).code == "bad_request", "\(op.name) in a batch answered \(response.status)")
            #expect(error(response).step == 1 && error(response).message.contains("\"flimmerUnknownKey\"") && error(response).message.contains("Nothing was run"),
                    "\(op.name): \(error(response).message)")
            #expect(await calls.list.isEmpty, "\(op.name): the first step ran although the second was malformed")
        }
        // An unknown field of the step itself, and of the batch.
        let calls = Calls()
        let batch = try #require(AgentOperations.named("batch.run"))
        for body in [#"{"steps":[{"op":"status.get","when":"now"}]}"#, #"{"steps":[{"op":"status.get"}],"dryRun":true}"#] {
            var request = request(batch)
            request.body = Data(body.utf8)
            #expect(await api(calls).handle(request).status == 400, "\(body)")
        }
        #expect(await calls.list.isEmpty)
    }

    @Test func rationaleIsAcceptedOnEveryOperationAndHasNoEffect() async throws {
        for op in AgentOperations.all where !op.returnsMarkdown {
            let plain = Calls(), withWhy = Calls()
            let a = await api(plain).handle(request(op))
            // In the body, or in the query of an operation without a body; and always in the query.
            let inBody = op.method == .GET || op.method == .DELETE || op.rawBody ? [:] : ["rationale": JSONValue.string("the user asked for it")]
            let inQuery = inBody.isEmpty ? ["rationale": "the user asked for it"] : [:]
            let b = await api(withWhy).handle(request(op, extraBody: inBody, extraQuery: inQuery))
            #expect(a.status == b.status && a.body == b.body, "\(op.name): rationale changed the answer (\(a.status) → \(b.status): \(error(b).message))")
            let first = await plain.list, second = await withWhy.list
            #expect(first.map(\.0) == second.map(\.0), "\(op.name)")
            #expect(first.map(\.1) == second.map(\.1), "\(op.name): rationale was passed on")
            #expect(second.allSatisfy { $0.1["rationale"] == nil })
            let viaQuery = await api(Calls()).handle(request(op, extraQuery: ["rationale": "why"]))
            #expect(viaQuery.status == a.status, "\(op.name): rationale in the query")
            // It must be a string.
            if op.method != .GET && op.method != .DELETE && !op.rawBody {
                #expect(await api(Calls()).handle(request(op, extraBody: ["rationale": 5])).status == 400, "\(op.name)")
            }
        }
        // In a batch: on the step, and in the step's params.
        let calls = Calls()
        let batch = try #require(AgentOperations.named("batch.run"))
        var request = request(batch)
        request.body = Data(#"{"steps":[{"op":"mode.set","params":{"mode":"canvas","rationale":"to see the board"},"rationale":"first"}],"rationale":"setting up"}"#.utf8)
        let response = await api(calls).handle(request)
        #expect(response.status == 200, "\(error(response).message)")
        #expect(await calls.list.map(\.1) == [["mode": "canvas"]])
    }

    /// What is published is what is enforced: every `params` schema is closed, has `rationale`,
    /// and lists exactly the declared names. No property is a bare object or a bare array,
    /// except the one that has to stay open and says why (a batch step's `params`).
    @Test func everyPublishedSchemaIsClosedAndHasRationale() throws {
        for op in AgentOperations.all {
            let schema = op.paramsSchema
            #expect(schema["additionalProperties"] == false, "\(op.name)")
            guard case .object(let properties)? = schema["properties"] else { Issue.record("\(op.name): no properties"); continue }
            #expect(Set(properties.keys) == Set(op.params.map(\.name) + ["rationale"]), "\(op.name): schema and register differ")
            #expect(properties["rationale"]?["type"] == "string")
            #expect((properties["rationale"]?["x-in"] == "query") == (op.method == .GET || op.method == .DELETE || op.rawBody), "\(op.name)")
            for (name, property) in properties {
                // An object only with its own closed schema (a transcript's `source`, `media`).
                #expect(property["type"] != "object" || (property["properties"] != nil && property["additionalProperties"] == false),
                        "\(op.name).\(name) is a bare object")
                if property["type"] == "array" { #expect(property["items"] != nil, "\(op.name).\(name) is a bare array") }
            }
            #expect(op.json["params"] == schema)
        }
        let steps = try #require(AgentOperations.named("batch.run")?.paramsSchema["properties"]?["steps"]?["items"])
        #expect(steps["additionalProperties"] == false && steps["required"] == .array(["op"]))
        #expect(Set((steps["properties"]?.objectKeys ?? [])) == ["op", "params", "rationale"])
        #expect(AgentOperations.named("scenes.reorder")?.paramsSchema["properties"]?["sceneIds"]?["items"]?["type"] == "string")
        // A list of strings is held to it.
        #expect(AgentAPI.accepts(.strings, .array(["a", "b"])) && !AgentAPI.accepts(.strings, .array(["a", 1])) && !AgentAPI.accepts(.strings, "a"))
    }
}

private extension JSONValue {
    var objectKeys: [String]? { if case .object(let o) = self { Array(o.keys) } else { nil } }
}
