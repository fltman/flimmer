import Foundation
import Testing
@testable import SparkKit

/// An agent's call is checked in one order (the series' shared rules,
/// 2026-11-25): the schema (400), then what is missing (the requirement, with
/// `requirement` named), then the price (`paid_not_allowed`, then `unknown_price`), and only then
/// does anything run. Every operation of `AgentOperations.all` with a requirement is tried, so a
/// new one is in the table by itself; nothing reaches the fake app's provider in any of the cases.
///
/// The fake app answers as Flimmer's `AgentController` does: what is missing and an unknown price
/// in `preflight` (asked before anything runs), and the same again when the operation runs.
@Suite struct AgentCheckOrderTests {
    /// The fake Flimmer: whether someone is signed in, a project is open and the provider has a key,
    /// the price it knows, and every call that got as far as the provider or the server.
    actor FakeApp {
        var signedIn = true
        var projectOpen = true
        var keyPresent = true
        var priceKnown = true
        var providerCalls: [String] = []

        func set(signedIn: Bool, projectOpen: Bool, keyPresent: Bool = true, priceKnown: Bool = true) {
            self.signedIn = signedIn; self.projectOpen = projectOpen; self.keyPresent = keyPresent; self.priceKnown = priceKnown
        }

        /// What is missing for `op`, with its `requirement`: the operation's `requires`, then
        /// (for a paid operation) the provider's key.
        func missing(_ op: AgentOperation) -> AgentAPIError? {
            var error: AgentAPIError
            let requirement: String
            switch op.requires {
            case .nothing: return nil
            case .signedIn where !signedIn, .openProject where !signedIn: error = AgentAPIError.notSignedIn; requirement = "signedIn"
            case .openProject where !projectOpen: error = AgentAPIError.noProject; requirement = "openProject"
            default:
                guard op.paid, !keyPresent else { return nil }
                error = AgentAPIError.missingKey(MissingProviderKey([.fal]), operation: op.name); requirement = "providerKey"
            }
            error.fields["requirement"] = .string(requirement)
            return error
        }

        func unknownPrice(_ op: AgentOperation, _ params: [String: JSONValue]) -> AgentAPIError? {
            guard op.paid, !priceKnown, params[AgentAPI.allowUnknownPrice] != .bool(true) else { return nil }
            return AgentAPIError.unprocessable("unknown_price", "Flimmer does not know the price.")
        }

        func preflight(_ op: AgentOperation, _ params: [String: JSONValue]) -> AgentAPIError? {
            missing(op) ?? unknownPrice(op, params)
        }

        func perform(_ op: AgentOperation, _ params: [String: JSONValue]) throws -> JSONValue {
            if let refusal = preflight(op, params) { throw refusal }
            providerCalls.append(op.name)
            return .object(["ok": true])
        }
    }

    static func api(_ app: FakeApp) -> AgentAPI {
        AgentAPI(port: 9002, perform: { op, params in try await app.perform(op, params) },
                 preflight: { op, params in await app.preflight(op, params) })
    }

    /// The operations with a requirement: what is not there must be said before the price.
    static var withRequirement: [AgentOperation] {
        AgentOperations.all.filter { $0.requires != .nothing && !$0.returnsMarkdown && !$0.rawBody && $0.name != "batch.run" }
    }

    static func value(_ kind: AgentParam.Kind) -> JSONValue {
        switch kind {
        case .string, .nonEmptyString, .nullableString: .string("x")
        case .number: .number(1)
        case .integer(let range): .number(Double(range.lowerBound))
        case .boolean: .bool(false)
        case .array, .steps: .array([])
        case .strings: .array([.string("x")])
        case .object: .object([:])
        case .oneOf(let values), .nullableOneOf(let values): .string(values.first ?? "x")
        case .nullableDay: .string("2026-11-26")
        case .schema(let schema):
            switch schema["type"]?.stringValue {
            case "array": .array([])
            case "string": .string("x")
            case "boolean": .bool(false)
            case "number": .number(1)
            default: .object([:])
            }
        }
    }

    /// A value of the wrong type for `kind`.
    static func wrong(_ kind: AgentParam.Kind) -> JSONValue {
        switch kind {
        case .boolean, .number, .integer, .array, .steps, .strings, .object, .schema: .string("not this")
        default: .number(7)
        }
    }

    /// The request for `op`: its required parameters (and `extra`), with or without `allowPaid`.
    static func request(_ op: AgentOperation, allowPaid: Bool, extra: [String: JSONValue] = [:], unknownQuery: Bool = false) -> AgentHTTPRequest {
        var path = op.path, query: [String: String] = [:], body: [String: JSONValue] = [:]
        for p in op.params where p.required || extra[p.name] != nil {
            if p.name == "allowPaid" { continue }
            let v = extra[p.name] ?? value(p.kind)
            switch p.location {
            case .path: path = path.replacingOccurrences(of: "{\(p.name)}", with: "x")
            case .query: query[p.name] = v.stringValue ?? v.doubleValue.map { String($0) } ?? "x"
            case .body: body[p.name] = v
            }
        }
        if unknownQuery { query["notAParameter"] = "1" }
        if allowPaid { body["allowPaid"] = .bool(true) }
        var headers = ["Host": "127.0.0.1:9002"]
        if op.method != .GET { headers["X-Flimmer-Agent"] = "1" }
        let data = body.isEmpty || op.method == .GET ? Data() : (try? JSONEncoder().encode(JSONValue.object(body))) ?? Data()
        if !data.isEmpty { headers["Content-Type"] = "application/json" }
        return AgentHTTPRequest(method: op.method.rawValue, target: path, path: path, query: query, headers: headers, body: data)
    }

    static func error(_ response: AgentHTTPResponse) -> (code: String, requirement: String?, reason: String?) {
        let json = (try? JSONDecoder().decode(JSONValue.self, from: response.body)) ?? .null
        return (json["error"]?["code"]?.stringValue ?? "", json["error"]?["requirement"]?.stringValue, json["error"]?["reason"]?.stringValue)
    }

    // 1: the schema first.
    @Test func aWrongParameterIsTheSchemasErrorBeforeTheRequirementOrThePrice() async {
        let app = FakeApp()
        await app.set(signedIn: false, projectOpen: false, keyPresent: false, priceKnown: false)
        #expect(!Self.withRequirement.isEmpty)
        for op in Self.withRequirement {
            let body = op.params.first { $0.location == .body && $0.name != "allowPaid" }
            let request = body.map { Self.request(op, allowPaid: false, extra: [$0.name: Self.wrong($0.kind)]) }
                ?? Self.request(op, allowPaid: false, unknownQuery: true)
            let response = await Self.api(app).handle(request)
            #expect(response.status == 400 && Self.error(response).code == "bad_request",
                    "\(op.name): \(response.status) \(Self.error(response).code), not the schema's error")
        }
        #expect(await app.providerCalls.isEmpty)
    }

    // 2: then the requirement, with `requirement` named, and never the price.
    @Test func whatIsMissingIsSaidBeforeThePrice() async {
        let app = FakeApp()
        await app.set(signedIn: false, projectOpen: false)
        for op in Self.withRequirement {
            let response = await Self.api(app).handle(Self.request(op, allowPaid: false))
            let error = Self.error(response)
            #expect(error.code == "not_available" && response.status == 409, "\(op.name): \(response.status) \(error.code), not its requirement")
            #expect(error.requirement == "signedIn", "\(op.name): the requirement is named")
        }
        await app.set(signedIn: true, projectOpen: false)
        for op in Self.withRequirement where op.requires == .openProject {
            let error = Self.error(await Self.api(app).handle(Self.request(op, allowPaid: false)))
            #expect(error.code == "not_available" && error.requirement == "openProject", "\(op.name): \(error.code)")
        }
        // A paid operation without the provider's key: the key, not paid_not_allowed.
        await app.set(signedIn: true, projectOpen: true, keyPresent: false)
        for op in Self.withRequirement where op.paid {
            let error = Self.error(await Self.api(app).handle(Self.request(op, allowPaid: false)))
            #expect(error.reason == MissingProviderKey.serverCode && error.requirement == "providerKey", "\(op.name): \(error.code)")
        }
        #expect(await app.providerCalls.isEmpty)
    }

    // 3: with the requirement met, the price: allowPaid, then a price nobody knows.
    @Test func thePriceIsCheckedLastAndBeforeAnythingRuns() async {
        let app = FakeApp()
        let paid = Self.withRequirement.filter(\.paid)
        #expect(!paid.isEmpty, "generate.queue at least")
        for op in paid {
            await app.set(signedIn: true, projectOpen: true, priceKnown: false)
            let refused = Self.error(await Self.api(app).handle(Self.request(op, allowPaid: false)))
            #expect(refused.code == "paid_not_allowed", "\(op.name): \(refused.code), not the price's allowPaid")
            let unknown = Self.error(await Self.api(app).handle(Self.request(op, allowPaid: true)))
            #expect(unknown.reason == "unknown_price", "\(op.name): \(unknown.code)")
        }
        // The same order inside a batch: the step's requirement before the batch's allowPaid.
        await app.set(signedIn: true, projectOpen: false)
        if let op = paid.first, let batch = AgentOperations.named("batch.run") {
            let step: JSONValue = .object(["op": .string(op.name), "params": Self.batchParams(op)])
            var request = Self.request(batch, allowPaid: false, extra: ["steps": .array([step])])
            request.headers["X-Flimmer-Agent"] = "1"
            let error = Self.error(await Self.api(app).handle(request))
            #expect(error.requirement == "openProject", "batch step \(op.name): \(error.code)")
        }
        // 4: nothing ran in any of them.
        #expect(await app.providerCalls.isEmpty)
    }

    // 5: projects.open's own refusals after a switch of mode come after the
    // schema and the requirement, and never name a requirement: nothing is missing that the user
    // must give, the window is between two sides for a moment. The operation is free, so no price.
    actor SwitchingApp {
        var signedIn = true
        var refusal: AgentAPIError?
        var opened = 0
        func set(signedIn: Bool, refusal: AgentAPIError?) { self.signedIn = signedIn; self.refusal = refusal }
        func preflight(_ op: AgentOperation) -> AgentAPIError? { op.requires != .nothing && !signedIn ? AgentAPIError.notSignedIn : nil }
        func perform(_ op: AgentOperation) throws -> JSONValue {
            if let missing = preflight(op) { throw missing }
            if let refusal { throw refusal }
            opened += 1
            return .object(["ok": true])
        }
    }

    @Test func theOpeningsOwnRefusalsComeAfterTheRequirement() async throws {
        let op = try #require(AgentOperations.named("projects.open"))
        #expect(op.requires == .signedIn && !op.paid)
        let app = SwitchingApp()
        let api = AgentAPI(port: 9002, perform: { op, _ in try await app.perform(op) }, preflight: { op, _ in await app.preflight(op) })
        let switching = try #require(AgentProjectOpening.refusal(userId: nil))
        let refusals: [AgentAPIError] = [
            switching,
            ProjectElsewhere(projectId: "x", projectName: "", side: .server, offersSwitchBack: false).agentError,
            ProjectElsewhere(projectId: "x", projectName: "", side: .local, offersSwitchBack: true).agentError,
            try #require(AgentAPIError.projectLookup(id: "x", known: [], listLoaded: false)),
        ]
        for refusal in refusals {
            await app.set(signedIn: false, refusal: refusal)
            #expect(Self.error(await api.handle(Self.request(op, allowPaid: false, unknownQuery: true))).code == "bad_request", "\(refusal.reason ?? ""): the schema first")
            let missing = Self.error(await api.handle(Self.request(op, allowPaid: false)))
            #expect(missing.requirement == "signedIn" && missing.reason != refusal.reason, "\(refusal.reason ?? ""): the requirement before it")
            await app.set(signedIn: true, refusal: refusal)
            let response = await api.handle(Self.request(op, allowPaid: false))
            let own = Self.error(response)
            #expect(response.status == 409 && own.code == "not_available" && own.reason == refusal.reason && own.requirement == nil,
                    "\(refusal.reason ?? ""): \(response.status) \(own.code) requirement \(own.requirement ?? "nil")")
            #expect(op.errors.contains { $0.contains("`\(refusal.reason ?? "?")`") }, "\(refusal.reason ?? ""): in projects.open's errors")
        }
        #expect(await app.opened == 0)
        // The app: the requirement (navigation() asks signedIn()) before the opening's refusals.
        let agent = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let open = try HitTargetTests.part(of: agent, from: "private func openProject(_ id: String) async throws -> JSONValue {", to: "let (_, session) = try await readySession()")
        let nav = try #require(open.range(of: "let nav = try navigation()"))
        let lookup = try #require(open.range(of: "AgentAPIError.projectLookup(id: id"))
        let switchingCheck = try #require(open.range(of: "AgentProjectOpening.refusal(userId: app?.user?.id)"))
        let elsewhereCheck = try #require(open.range(of: "ProjectElsewhere.check(projectId: id"))
        #expect(nav.upperBound < lookup.lowerBound && nav.upperBound < switchingCheck.lowerBound && nav.upperBound < elsewhereCheck.lowerBound)
        // `not_ready` is the opening's own refusal too, after all of these: the
        // part ends where `readySession` waits for the session's loads.
        #expect(agent.contains(open + "let (_, session) = try await readySession()"))
        let navigation = try HitTargetTests.part(of: agent, from: "private func navigation() throws -> WorkflowNavigation {", to: "return nav")
        #expect(navigation.contains("_ = try signedIn()"))
    }

    static func batchParams(_ op: AgentOperation) -> JSONValue {
        var params: [String: JSONValue] = [:]
        for p in op.params where p.required && p.location == .body && p.name != "allowPaid" { params[p.name] = value(p.kind) }
        return .object(params)
    }
}
