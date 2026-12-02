import Foundation
import Testing
@testable import SparkKit

// The local agent API: HTTP parsing, security, errors, port fallback, the registry and the
// dispatcher (with a fake `perform`, so nothing here reaches the app or a server).

private func raw(_ text: String) -> Data { Data(text.utf8) }

private func request(_ method: String, _ target: String, host: String = "127.0.0.1:9002",
                     headers: [String: String] = [:], body: String? = nil) -> AgentHTTPRequest {
    var all = headers
    if !host.isEmpty { all["Host"] = host }
    if AgentSecurity.mutatingMethods.contains(method), all["X-Flimmer-Agent"] == nil { all["X-Flimmer-Agent"] = "1" }
    let parts = target.split(separator: "?", maxSplits: 1).map(String.init)
    return AgentHTTPRequest(method: method, target: target, path: parts[0],
                            query: AgentHTTPParser.parseQuery(parts.count > 1 ? parts[1] : nil) ?? [:],
                            headers: all, body: Data((body ?? "").utf8))
}

private func json(_ response: AgentHTTPResponse) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: response.body)
}

/// Records what the dispatcher asked the app to do.
private actor Calls {
    var list: [(String, [String: JSONValue])] = []
    func add(_ name: String, _ params: [String: JSONValue]) { list.append((name, params)) }
    var names: [String] { list.map(\.0) }
}

private func api(calls: Calls, failing: String? = nil) -> AgentAPI {
    AgentAPI(port: 9002) { op, params in
        await calls.add(op.name, params)
        if op.name == failing { throw AgentAPIError(.notFound, "No node with id \(params["id"]?.stringValue ?? "?").") }
        return .object(["ok": true, "op": .string(op.name)])
    }
}

@Suite struct AgentHTTPParserTests {
    @Test func parsesRequestLineHeadersQueryAndBody() throws {
        let text = "PATCH /api/v1/canvas/nodes/a%20b?format=blocks&q=two+words HTTP/1.1\r\nHost: 127.0.0.1:9002\r\n"
            + "Content-Type: application/json\r\nX-Flimmer-Agent: 1\r\nContent-Length: 13\r\n\r\n{\"text\":\"hi\"}"
        guard case .complete(let r, let consumed) = AgentHTTPParser.parse(raw(text)) else { Issue.record("not complete"); return }
        #expect(r.method == "PATCH")
        #expect(r.path == "/api/v1/canvas/nodes/a b")
        #expect(r.query == ["format": "blocks", "q": "two words"])
        #expect(r.header("host") == "127.0.0.1:9002")
        #expect(r.header("X-FLIMMER-AGENT") == "1")
        #expect(String(decoding: r.body, as: UTF8.self) == "{\"text\":\"hi\"}")
        #expect(consumed == raw(text).count)
    }

    @Test func waitsForTheWholeRequest() {
        #expect(AgentHTTPParser.parse(raw("GET /api/v1/status HTTP/1.1\r\nHost: x")) == .incomplete)
        let partial = "POST /api/v1/canvas/notes HTTP/1.1\r\nHost: x\r\nContent-Length: 20\r\n\r\n{\"text\":"
        #expect(AgentHTTPParser.parse(raw(partial)) == .incomplete)
    }

    @Test func ignoresBytesAfterTheBody() throws {
        let text = "POST /x HTTP/1.1\r\nHost: h\r\nContent-Length: 2\r\n\r\n{}GET /y HTTP/1.1\r\n\r\n"
        guard case .complete(let r, let consumed) = AgentHTTPParser.parse(raw(text)) else { Issue.record("not complete"); return }
        #expect(r.body == raw("{}"))
        #expect(consumed == text.utf8.count - "GET /y HTTP/1.1\r\n\r\n".utf8.count)
    }

    @Test func capsHeadersAndBody() {
        let huge = "GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: AgentHTTPParser.maxHeaderBytes + 10)
        #expect(AgentHTTPParser.parse(raw(huge)) == .failure(.headersTooLarge))
        let big = "POST / HTTP/1.1\r\nHost: h\r\nContent-Length: \(AgentHTTPParser.maxBodyBytes + 1)\r\n\r\n"
        #expect(AgentHTTPParser.parse(raw(big)) == .failure(.bodyTooLarge))
        #expect(AgentHTTPParseError.bodyTooLarge.apiError.status == 413)
    }

    @Test func refusesWhatItDoesNotSupport() {
        let cases = [
            "GET /x HTTP/1.1\r\nHost: h\r\nTransfer-Encoding: chunked\r\n\r\n",
            "GET http://evil.example/x HTTP/1.1\r\nHost: h\r\n\r\n",
            "GET /x HTTP/2\r\nHost: h\r\n\r\n",
            "GET /x HTTP/1.1\r\nHost: h\r\nX: a\r\n  folded\r\n\r\n",
            "GET /x HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n",
            "POST /x HTTP/1.1\r\nHost: h\r\nContent-Length: 1a\r\n\r\n",
            "POST /x HTTP/1.1\r\nHost: h\r\nContent-Length: -1\r\n\r\n",
            "POST /x HTTP/1.1\r\nHost: h\r\nContent-Length: 1\r\nContent-Length: 1\r\n\r\nx",
            "get /x HTTP/1.1\r\nHost: h\r\n\r\n",
            "GET  /x HTTP/1.1\r\nHost: h\r\n\r\n",
            "GET /x HTTP/1.1\r\nNoColon\r\n\r\n",
            "GET /%zz HTTP/1.1\r\nHost: h\r\n\r\n",
        ]
        for text in cases {
            guard case .failure = AgentHTTPParser.parse(raw(text)) else {
                Issue.record("accepted: \(text.debugDescription)"); continue
            }
        }
    }

    @Test func responsesCloseTheConnection() {
        let wire = String(decoding: AgentHTTPResponse.json(.object(["a": 1]), status: 404).serialized(), as: UTF8.self)
        #expect(wire.hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        #expect(wire.contains("Connection: close\r\n"))
        #expect(wire.contains("Content-Type: application/json; charset=utf-8\r\n"))
        let body = AgentHTTPResponse.json(.object(["a": 1])).body
        #expect(wire.contains("Content-Length: \(body.count)\r\n"))
        #expect(AgentHTTPResponse.markdown("# Hi").contentType == "text/markdown; charset=utf-8")
    }
}

@Suite struct AgentSecurityTests {
    @Test func hostMustBeTheLoopbackListener() {
        for host in ["127.0.0.1:9002", "localhost:9002", "LOCALHOST:9002"] {
            #expect(AgentSecurity.check(request("GET", "/api/v1/status", host: host), port: 9002) == nil, "\(host)")
        }
        for host in ["127.0.0.1:9003", "evil.example:9002", "127.0.0.1", "localhost", "", "0.0.0.0:9002", "[::1]:9002"] {
            #expect(AgentSecurity.check(request("GET", "/api/v1/status", host: host), port: 9002)?.code == .forbidden, "\(host)")
        }
    }

    @Test func browserRequestsAreRefused() {
        let origin = request("GET", "/api/v1/status", headers: ["Origin": "http://127.0.0.1:9002"])
        #expect(AgentSecurity.check(origin, port: 9002)?.code == .forbidden)
        let nullOrigin = request("GET", "/api/v1/status", headers: ["Origin": "null"])
        #expect(AgentSecurity.check(nullOrigin, port: 9002)?.code == .forbidden)
        let crossSite = request("GET", "/api/v1/status", headers: ["Sec-Fetch-Site": "cross-site"])
        #expect(AgentSecurity.check(crossSite, port: 9002)?.code == .forbidden)
        let typed = request("GET", "/flimmer", headers: ["Sec-Fetch-Site": "none"])
        #expect(AgentSecurity.check(typed, port: 9002) == nil)
    }

    @Test func changesNeedTheAgentHeader() {
        for method in ["POST", "PATCH", "DELETE", "PUT"] {
            let without = request(method, "/api/v1/mode", headers: ["X-Flimmer-Agent": "0"])
            #expect(AgentSecurity.check(without, port: 9002)?.code == .forbidden, "\(method)")
            var missing = request(method, "/api/v1/mode")
            missing.headers["x-flimmer-agent"] = nil
            #expect(AgentSecurity.check(missing, port: 9002)?.code == .forbidden, "\(method)")
            #expect(AgentSecurity.check(request(method, "/api/v1/mode"), port: 9002) == nil, "\(method)")
        }
        #expect(AgentSecurity.check(request("GET", "/api/v1/status"), port: 9002) == nil)
    }
}

@Suite struct AgentErrorTests {
    @Test func errorJSONShape() throws {
        let plain = AgentAPIError(.notFound, "No such node.")
        #expect(plain.json == .object(["error": .object(["code": "not_found", "message": "No such node."])]))
        let step = AgentAPIError(.stepFailed, "Step 2 failed.", step: 2, extra: ["completed": .array([])])
        #expect(step.json["error"]?["step"] == .number(2))
        #expect(step.json["completed"] == .array([]))
        let decoded = try json(.error(step))
        #expect(decoded["error"]?["code"] == "step_failed")
    }

    @Test func statusPerCode() {
        let expected: [AgentAPIError.Code: Int] = [.badRequest: 400, .paidNotAllowed: 402, .forbidden: 403, .notFound: 404,
                                                   .notAvailable: 409, .stepFailed: 422, .unprocessable: 422, .internal: 500,
                                                   .tooLarge: 413, .unsupportedMedia: 415, .noSpace: 507]
        for code in AgentAPIError.Code.allCases {
            #expect(AgentAPIError(code, "x").status == expected[code])
            #expect(AgentHTTPResponse.error(AgentAPIError(code, "x")).status == expected[code])
        }
    }
}

@Suite struct AgentPortTests {
    @Test func takesTheFirstFreePort() async {
        let busy: Set<UInt16> = [9002, 9201]
        let outcome = await AgentPortPlan.choose(AgentPortPlan.defaultPorts) { busy.contains($0) ? .busy : .bound }
        #expect(outcome == .bound(9202))
        // Flimmer's own range never overlaps Glimmer's (9001, 9101–9119) or Jämmer's (9003, 9301–9319).
        #expect(AgentPortPlan.defaultPorts == [9002] + Array(9201...9219))
        #expect(Set(AgentPortPlan.defaultPorts).isDisjoint(with: [9001, 9003] + Array(9101...9119) + Array(9301...9319)))
        #expect(AgentPortPlan.describe(AgentPortPlan.defaultPorts) == "9002, 9201–9219")
    }

    @Test func reportsWhenEveryPortIsBusy() async {
        #expect(await AgentPortPlan.choose(9002...9004) { _ in .busy } == .allBusy)
    }

    @Test func stopsAtARealFailure() async {
        var tried: [UInt16] = []
        let outcome = await AgentPortPlan.choose(9002...9010) { port in
            tried.append(port)
            return port == 9003 ? .failed("not permitted") : .busy
        }
        #expect(outcome == .failed(9003, "not permitted"))
        #expect(tried == [9002, 9003])
    }

    /// A real listener: the second server falls back to the next port and answers over loopback.
    @Test func realServerFallsBackAndAnswers() async throws {
        let ports = try TestPorts.block(6)
        let first = AgentHTTPServer(handler: TestServerMark.marking { _, _ in .json(.object(["server": 1])) })
        let second = AgentHTTPServer(handler: TestServerMark.marking { request, port in .json(.object(["host": .string(request.header("host") ?? ""), "port": .number(Double(port))])) })
        defer { first.stop(); second.stop() }
        let p1 = try await first.start(ports: ports)
        let p2 = try await second.start(ports: ports)
        #expect(p2 > p1)
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(p2)/anything")!)
        request.timeoutInterval = 5
        let (data, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        let body = try JSONDecoder().decode(JSONValue.self, from: data)
        #expect(body["port"] == .number(Double(p2)))
        #expect(body["host"] == .string("127.0.0.1:\(p2)"))
    }

    @Test func realServerReportsAllBusy() async throws {
        let base = try TestPorts.next()
        let holder = AgentHTTPServer(handler: TestServerMark.marking { _, _ in .json(.object([:])) })
        defer { holder.stop() }
        _ = try await holder.start(ports: base...base)
        let other = AgentHTTPServer(handler: TestServerMark.marking { _, _ in .json(.object([:])) })
        await #expect(throws: AgentHTTPServer.StartError.allPortsBusy([base])) { try await other.start(ports: base...base) }
    }
}

@Suite struct AgentRegistryTests {
    @Test func namesAndRoutesAreUnique() {
        let ops = AgentOperations.all
        #expect(Set(ops.map(\.name)).count == ops.count)
        #expect(Set(ops.map { "\($0.method.rawValue) \($0.path)" }).count == ops.count)
        for op in ops {
            #expect(op.name.wholeMatch(of: /[a-z]+\.[a-zA-Z]+/) != nil, "\(op.name) is not a dotted name")
            #expect(op.path == "/flimmer" || op.path.hasPrefix("/api/v1/"), "\(op.path)")
        }
    }

    /// Every registered operation routes to itself, also with its example path.
    @Test func everyOperationRoutes() {
        for op in AgentOperations.all {
            let filled = AgentRouter.path(op.path, Dictionary(uniqueKeysWithValues:
                op.params.filter { $0.location == .path }.map { ($0.name, "x-1") }))
            guard case .operation(let found, let params) = AgentRouter.match(method: op.method.rawValue, path: filled) else {
                Issue.record("\(op.name) does not route"); continue
            }
            #expect(found.name == op.name)
            #expect(Set(params.keys) == Set(op.params.filter { $0.location == .path }.map(\.name)))
            let example = String(op.example.path.split(separator: "?")[0])
            guard case .operation(let viaExample, _) = AgentRouter.match(method: op.method.rawValue, path: example) else {
                Issue.record("\(op.name): example path \(example) does not route"); continue
            }
            #expect(viaExample.name == op.name)
        }
    }

    /// Path parameters in a template are declared as path parameters, and nothing else is.
    @Test func pathParamsMatchTemplates() {
        for op in AgentOperations.all {
            let inTemplate = Set(op.pathSegments.filter { $0.hasPrefix("{") }.map { String($0.dropFirst().dropLast()) })
            let declared = Set(op.params.filter { $0.location == .path }.map(\.name))
            #expect(inTemplate == declared, "\(op.name)")
            for p in op.params where p.location == .path { #expect(p.required, "\(op.name).\(p.name)") }
        }
    }

    /// Every route the router answers belongs to a registered operation: no two templates
    /// overlap, and paths outside the registry are not found.
    @Test func everyRouteIsRegistered() {
        let ops = AgentOperations.all
        for a in ops {
            for b in ops where a.name != b.name && a.method == b.method {
                let probe = a.pathSegments.map { $0.hasPrefix("{") ? "x" : $0 }
                #expect(AgentRouter.bind(b.pathSegments, to: probe) == nil, "\(a.name) overlaps \(b.name)")
            }
        }
        for path in ["/", "/api", "/api/v1", "/api/v2/status", "/api/v1/status/extra", "/api/v1/canvas/nodes", "/flimmer/x"] {
            #expect(AgentRouter.match(method: "GET", path: path) == .notFound, "\(path)")
        }
        #expect(AgentRouter.match(method: "DELETE", path: "/api/v1/status") == .wrongMethod(allowed: ["GET"]))
        #expect(AgentRouter.match(method: "GET", path: "/api/v1/status/") != .notFound, "a trailing slash still routes")
    }

    @Test func requiredOperationsExist() {
        let expected = ["guide.get", "status.get", "operations.list", "requirements.list", "projects.list", "projects.open",
                        "project.exportPackage", "project.importPackage", "mode.set", "timeline.seek",
                        "canvas.get", "canvas.addNote", "canvas.updateNode", "canvas.deleteNode", "shots.list", "shots.update",
                        "shots.move", "shots.delete", "shots.restore", "trash.list", "stories.restore", "scenes.restore", "scenes.list", "scenes.reorder",
                        "tracks.list", "tracks.add", "tracks.update", "tracks.delete", "audio.move", "share.list", "share.revoke", "assets.delete", "assets.restore",
                        "media.missing", "media.get", "scripts.list", "scripts.get", "scripts.saveAsBranch", "scripts.saveAsNewScript", "commands.list", "commands.run", "batch.run", "generate.queue",
                        "uploads.create", "uploads.append", "uploads.complete", "uploads.get", "uploads.delete", "audio.applySiblingPlan",
                        "audio.getTranscript", "audio.setTranscript", "audio.deleteTranscript",
                        "assets.getTranscript", "assets.setTranscript", "assets.deleteTranscript",
                        "jobs.list", "jobs.get", "jobs.cancel"]
        #expect(AgentOperations.all.map(\.name) == expected)
        #expect(AgentOperations.all.filter(\.paid).map(\.name) == ["generate.queue"])
        // Undoable in Flimmer with ⌘Z: canvas edits, and what is taken out of the trash (undo puts it back).
        #expect(Set(AgentOperations.all.filter(\.undoable).map(\.name))
                == ["canvas.addNote", "canvas.updateNode", "canvas.deleteNode", "shots.restore", "stories.restore", "scenes.restore",
                    "audio.applySiblingPlan", "audio.setTranscript", "audio.deleteTranscript", "assets.setTranscript", "assets.deleteTranscript"])
    }

    @Test func examplesAreValidJSON() throws {
        for op in AgentOperations.all where !op.returnsMarkdown {
            #expect(throws: Never.self, "\(op.name) response") {
                _ = try JSONDecoder().decode(JSONValue.self, from: Data(AgentGuide.compact(op.example.response).utf8))
            }
            // An upload's example body is the file, not JSON.
            if let body = op.example.body, !op.rawBody {
                let value = try JSONDecoder().decode(JSONValue.self, from: Data(AgentGuide.compact(body).utf8))
                guard case .object(let fields) = value else { Issue.record("\(op.name) body"); continue }
                for key in fields.keys { #expect(op.param(key)?.location == .body, "\(op.name) example field \(key)") }
            }
        }
    }

    @Test func guideIsGeneratedFromTheRegistry() throws {
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9007")
        #expect(guide.hasPrefix("# Flimmer agent guide"))
        #expect(guide.contains("X-Flimmer-Agent: 1"))
        let header = try #require(guide.range(of: "X-Flimmer-Agent"))
        let quickstart = try #require(guide.range(of: "## Quickstart"))
        #expect(header.lowerBound < quickstart.lowerBound, "the header requirement comes before the quickstart")
        #expect(guide.contains("curl -s http://127.0.0.1:9007/api/v1/status"))
        #expect(!guide.contains("9002"), "the guide uses the actual port")
        for op in AgentOperations.all {
            #expect(guide.contains("### `\(op.name)`: `\(op.method.rawValue) \(op.path)`"), "\(op.name)")
            for p in op.params { #expect(guide.contains("| `\(p.name)` |"), "\(op.name).\(p.name)") }
        }
    }
}

@Suite struct AgentDispatchTests {
    @Test func unknownPathIs404AndWrongMethod405() async throws {
        let calls = Calls()
        let r = await api(calls: calls).handle(request("GET", "/api/v1/nope"))
        #expect(r.status == 404)
        #expect(try json(r)["error"]?["code"] == "not_found")
        #expect(await api(calls: calls).handle(request("DELETE", "/api/v1/status")).status == 405)
        #expect(await calls.names.isEmpty)
    }

    @Test func securityRunsBeforeRouting() async {
        let calls = Calls()
        #expect(await api(calls: calls).handle(request("GET", "/api/v1/nope", host: "evil.example:9002")).status == 403)
        var noHeader = request("POST", "/api/v1/canvas/notes", body: #"{"text":"x"}"#)
        noHeader.headers["x-flimmer-agent"] = nil
        #expect(await api(calls: calls).handle(noHeader).status == 403)
        #expect(await calls.names.isEmpty)
    }

    @Test func passesValidatedParams() async throws {
        let calls = Calls()
        let r = await api(calls: calls).handle(request("PATCH", "/api/v1/canvas/nodes/n1", body: #"{"text":"hi","x":10}"#))
        #expect(r.status == 200)
        let call = try #require(await calls.list.first)
        #expect(call.0 == "canvas.updateNode")
        #expect(call.1 == ["id": "n1", "text": "hi", "x": 10])
        _ = await api(calls: calls).handle(request("GET", "/api/v1/scripts/s1?format=blocks"))
        #expect(await calls.list.last?.1 == ["id": "s1", "format": "blocks"])
    }

    @Test func refusesBadParams() async throws {
        let calls = Calls()
        let cases: [(String, String, String?)] = [
            ("POST", "/api/v1/canvas/notes", nil),                                  // text missing
            ("POST", "/api/v1/canvas/notes", #"{"text":5}"#),                       // wrong type
            ("POST", "/api/v1/canvas/notes", #"{"text":"a","colour":"red"}"#),      // unknown field
            ("POST", "/api/v1/canvas/notes", #"["text"]"#),                         // not an object
            ("POST", "/api/v1/canvas/notes", "{not json"),
            ("POST", "/api/v1/mode", #"{"mode":"kitchen"}"#),
            ("PATCH", "/api/v1/shots/s1", #"{"priority":4}"#),
            ("PATCH", "/api/v1/shots/s1", #"{"priority":1.5}"#),
            ("PATCH", "/api/v1/shots/s1", #"{"dueDate":"2026-02-30"}"#),
            ("PATCH", "/api/v1/shots/s1", #"{"id":"other"}"#),                      // path param in the body
            ("GET", "/api/v1/scripts/s1?format=pdf", nil),
            ("GET", "/api/v1/status?verbose=1", nil),
        ]
        for (method, path, body) in cases {
            let r = await api(calls: calls).handle(request(method, path, body: body))
            #expect(r.status == 400, "\(method) \(path) \(body ?? "")")
            #expect(try json(r)["error"]?["code"] == "bad_request")
        }
        #expect(await calls.names.isEmpty)
        let ok = await api(calls: calls).handle(request("PATCH", "/api/v1/shots/s1", body: #"{"dueDate":null,"assigneeId":null,"priority":3}"#))
        #expect(ok.status == 200)
    }

    @Test func paidNeedsAllowPaid() async throws {
        let calls = Calls()
        for body in [#"{"prompt":"a harbour"}"#, #"{"prompt":"a harbour","allowPaid":false}"#] {
            let r = await api(calls: calls).handle(request("POST", "/api/v1/generate", body: body))
            #expect(r.status == 402)
            #expect(try json(r)["error"]?["code"] == "paid_not_allowed")
        }
        // The schema comes first: no prompt, or an allowPaid that is not a boolean, is 400.
        for body in [nil, #"{"prompt":"x","allowPaid":"true"}"#] {
            let r = await api(calls: calls).handle(request("POST", "/api/v1/generate", body: body))
            #expect(r.status == 400, "\(body ?? "no body")")
            #expect(try json(r)["error"]?["code"] == "bad_request")
        }
        #expect(await calls.names.isEmpty, "nothing paid was attempted")
    }

    @Test func operationsAndGuideComeFromTheRegistry() async throws {
        let calls = Calls()
        let list = try json(await api(calls: calls).handle(request("GET", "/api/v1/operations")))
        guard case .array(let ops)? = list["operations"] else { Issue.record("no operations"); return }
        #expect(ops.count == AgentOperations.all.count)
        #expect(ops.first?["params"] != nil && ops.first?["paid"] != nil && ops.first?["undoable"] != nil)
        let guide = await api(calls: calls).handle(request("GET", "/flimmer"))
        #expect(guide.status == 200)
        #expect(guide.contentType == "text/markdown; charset=utf-8")
        #expect(String(decoding: guide.body, as: UTF8.self).contains("http://127.0.0.1:9002/api/v1/status"))
        #expect(await calls.names.isEmpty)
    }

    @Test func batchRunsInOrder() async throws {
        let calls = Calls()
        let body = #"{"steps":[{"op":"mode.set","params":{"mode":"canvas"}},{"op":"canvas.addNote","params":{"text":"a"}},{"op":"status.get"}],"allowPaid":false}"#
        let r = await api(calls: calls).handle(request("POST", "/api/v1/batch", body: body))
        #expect(r.status == 200)
        #expect(await calls.names == ["mode.set", "canvas.addNote", "status.get"])
        guard case .array(let results)? = try json(r)["results"] else { Issue.record("no results"); return }
        #expect(results.map { $0["op"] } == ["mode.set", "canvas.addNote", "status.get"])
    }

    @Test func batchStopsAtTheFailingStep() async throws {
        let calls = Calls()
        let body = #"{"steps":[{"op":"canvas.addNote","params":{"text":"a"}},{"op":"canvas.deleteNode","params":{"id":"gone"}},{"op":"status.get"}]}"#
        let r = await api(calls: calls, failing: "canvas.deleteNode").handle(request("POST", "/api/v1/batch", body: body))
        #expect(r.status == 422)
        let value = try json(r)
        #expect(value["error"]?["code"] == "step_failed")
        #expect(value["error"]?["step"] == 1)
        #expect(value["failed"]?["error"]?["code"] == "not_found")
        guard case .array(let completed)? = value["completed"] else { Issue.record("no completed"); return }
        #expect(completed.count == 1)
        #expect(await calls.names == ["canvas.addNote", "canvas.deleteNode"], "the step after the failure did not run")
    }

    @Test func batchChecksEveryStepFirst() async throws {
        let calls = Calls()
        let bad = [
            #"{"steps":[{"op":"status.get"},{"op":"canvas.explode"}]}"#,
            #"{"steps":[{"op":"status.get"},{"op":"canvas.addNote","params":{"txt":"a"}}]}"#,
            #"{"steps":[{"op":"status.get"},{"op":"canvas.addNote","text":"flat params"}]}"#,
            #"{"steps":[{"op":"status.get"},{"op":"batch.run","params":{"steps":[]}}]}"#,
            #"{"steps":[{"op":"status.get"},{"params":{}}]}"#,
            #"{"steps":[{"op":"status.get"},"status.get"]}"#,
        ]
        for body in bad {
            let r = await api(calls: calls).handle(request("POST", "/api/v1/batch", body: body))
            // A malformed step is a malformed request: 400 with the step's index, and nothing ran.
            #expect(r.status == 400, "\(body)")
            #expect(try json(r)["error"]?["code"] == "bad_request", "\(body)")
            #expect(try json(r)["error"]?["step"] == 1, "\(body)")
        }
        for body in [#"{"steps":[]}"#, #"{"steps":"status.get"}"#, #"{}"#] {
            #expect(await api(calls: calls).handle(request("POST", "/api/v1/batch", body: body)).status == 400, "\(body)")
        }
        #expect(await calls.names.isEmpty, "nothing ran")
    }

    @Test func paidStepInABatchNeedsTopLevelAllowPaid() async throws {
        let calls = Calls()
        let body = #"{"steps":[{"op":"status.get"},{"op":"generate.queue","params":{"prompt":"a harbour"}}]}"#
        let r = await api(calls: calls).handle(request("POST", "/api/v1/batch", body: body))
        #expect(r.status == 402)
        #expect(try json(r)["error"]?["step"] == 1)
        let inStep = #"{"steps":[{"op":"generate.queue","params":{"prompt":"a","allowPaid":true}}]}"#
        #expect(await api(calls: calls).handle(request("POST", "/api/v1/batch", body: inStep)).status == 402)
        #expect(await calls.names.isEmpty, "nothing ran, nothing paid")
    }
}

/// `projects.open` shortly after launch (the look pass of 16 November 2026: `not_found` 4 s
/// after launch for a project that existed, because the list had not been read).
@Suite struct AgentProjectLookupTests {
    @Test func anUnknownIdIs409WhileTheListLoadsAnd404OnceItIsLoaded() throws {
        #expect(AgentAPIError.projectLookup(id: "p1", known: ["p1", "p2"], listLoaded: true) == nil)
        #expect(AgentAPIError.projectLookup(id: "p1", known: ["p1"], listLoaded: false) == nil, "a known id opens whatever the list's state")
        let loading = try #require(AgentAPIError.projectLookup(id: "p1", known: [], listLoaded: false))
        #expect(loading.code == .notAvailable && loading.status == 409 && loading.reason == "projects_loading")
        #expect(loading.message.hasPrefix("The project list is loading"))
        let unknown = try #require(AgentAPIError.projectLookup(id: "nope", known: ["p1"], listLoaded: true))
        #expect(unknown.code == .notFound && unknown.status == 404 && unknown.message.contains("nope"))
        // The app asks it, and marks the list as read where it is read (the source: the app target has no unit tests).
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let controller = try? String(contentsOf: root.appendingPathComponent("App/Sources/Agent/AgentController.swift"), encoding: .utf8),
              let browser = try? String(contentsOf: root.appendingPathComponent("App/Sources/Projects/ProjectBrowserView.swift"), encoding: .utf8) else { return }
        #expect(controller.contains("AgentAPIError.projectLookup(id: id, known: nav.projects.map(\\.id), listLoaded: nav.projectsLoaded)"))
        // Block export B4: the list is the side's (SparkKit `SideProjectList`); `received` marks it as read.
        #expect(browser.contains("nav.list.received(list, readFor: readFor, fromCache: result.isOffline)"))
    }
}
