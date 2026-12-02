import Foundation

/// The local agent API without the network: security checks, routing, parameter
/// validation, the paid gate, batches, the operations listing and the guide. What an
/// operation actually does is the app's business (`perform`), which runs it in the user's
/// signed-in session.
public struct AgentAPI: Sendable {
    /// Runs one validated operation; throw `AgentAPIError` for a JSON error.
    public typealias Perform = @Sendable (_ operation: AgentOperation, _ params: [String: JSONValue]) async throws -> JSONValue

    public let port: Int
    public let operations: [AgentOperation]
    /// The long-running jobs that `jobs.list`, `jobs.get`, `jobs.cancel` and `status.jobs` answer from.
    /// Without one, no job is known.
    public let jobs: AgentJobRegistry?
    private let perform: Perform
    /// Told after an operation that changes the project's data was performed for a sibling app
    /// (the `X-Sibling` header): the ONE place "Requested by …" comes from (`SiblingRequestNotices`).
    public typealias Requested = @Sendable (_ operation: AgentOperation, _ params: [String: JSONValue], _ result: JSONValue, _ sibling: String) async -> Void
    private let requested: Requested?
    /// Serves `media.get`: the bytes of one of the open project's own files, with the request's
    /// `Range` header (`AgentMedia.serve`). Throw `AgentAPIError` for a JSON error. Without
    /// one (no app behind the API) the operation is 409 `not_available`.
    public typealias Media = @Sendable (_ path: String, _ range: String?) async throws -> AgentHTTPResponse
    private let media: Media?
    /// The connected server's address, for `mediaPath` beside a job's `urls` (an old absolute
    /// address on the server's own host is one of its files). Nil: loopback addresses only.
    public typealias MediaServer = @Sendable () async -> URL?
    private let mediaServer: MediaServer?

    /// Asked for every PAID step of a batch BEFORE any step runs: what would refuse the step
    /// without running anything (a price the app does not know, and no `allowUnknownPrice`),
    /// or nil. An unknown price is found before anything runs: a batch with such a step is
    /// refused whole, before its first step (the series' shared rules). It must change nothing.
    public typealias Preflight = @Sendable (_ operation: AgentOperation, _ params: [String: JSONValue]) async -> AgentAPIError?
    private let preflight: Preflight?

    /// Answers `status.get` WITHOUT the main actor (`AgentStatusBoard`): a status never waits for
    /// the main thread, a sibling or the file system. Nil: `perform` answers it, as other operations.
    public typealias Status = @Sendable () async -> JSONValue
    private let status: Status?

    public static let maxBatchSteps = 50

    /// What `GET /api/v1/operations` says beside the list: `uploads` (the limits of `uploads.create`).
    public let listingExtras: [String: JSONValue]

    /// Which build answers `requirements.list` and the guide: a release lists only what it can use.
    public let requirementsBuild: Requirements.Build
    /// What of the register is installed where Flimmer can see it (`Requirements.probeThisMac`).
    /// Nil: nothing is looked for, and every `installed` is null.
    public typealias Installed = @Sendable () async -> [String: Requirements.Installed]
    private let installed: Installed?

    public init(port: Int, operations: [AgentOperation] = AgentOperations.offered(), jobs: AgentJobRegistry? = nil,
                perform: @escaping Perform, preflight: Preflight? = nil, requested: Requested? = nil, media: Media? = nil,
                mediaServer: MediaServer? = nil, listingExtras: [String: JSONValue] = AgentAPI.defaultListingExtras, status: Status? = nil,
                requirementsBuild: Requirements.Build = .current, installed: Installed? = nil) {
        self.listingExtras = listingExtras
        self.requirementsBuild = requirementsBuild
        self.installed = installed
        self.status = status
        self.preflight = preflight
        self.requested = requested
        self.media = media
        self.mediaServer = mediaServer
        self.port = port
        self.operations = operations
        self.jobs = jobs
        self.perform = perform
    }

    /// The operation's own success status (201 for `uploads.create`), else 202 for one that
    /// starts a job, else 200. A dry run (`"dryRun": true`) starts no job: 200.
    public static func status(of op: AgentOperation, _ params: [String: JSONValue] = [:]) -> Int {
        if let own = op.successStatus { return own }
        if op.startsJob, params["dryRun"] == .bool(true) { return 200 }
        return op.startsJob ? 202 : 200
    }

    /// `uploads` in `GET /api/v1/operations`, with Flimmer's limits.
    public static var defaultListingExtras: [String: JSONValue] {
        ["uploads": AgentUploads.shared.listing, "transcripts": .object(["maxWords": .number(Double(AudioTranscript.maxWords))])]
    }

    public var baseURL: String { "http://127.0.0.1:\(port)" }

    /// Who asks follows the request: the `X-Sibling` header, for this request only.
    public func handle(_ request: AgentHTTPRequest) async -> AgentHTTPResponse {
        await AgentCaller.$sibling.withValue(request.header("x-sibling")) {
            await AgentCaller.$bodyFile.withValue(request.bodyFile) { await respond(request) }
        }
    }

    private func respond(_ request: AgentHTTPRequest) async -> AgentHTTPResponse {
        if let refusal = AgentSecurity.check(request, port: port) { return .error(refusal) }
        switch AgentRouter.match(method: request.method, path: request.path, in: operations) {
        case .notFound:
            return .error(AgentAPIError(.notFound,
                "No route for \(request.method) \(request.path). The guide is at GET /flimmer, the list at GET /api/v1/operations."))
        case .wrongMethod(let allowed):
            return .error(AgentAPIError(.notFound,
                "\(request.path) does not take \(request.method); use \(allowed.joined(separator: " or ")).", status: 405))
        case .operation(let op, let pathParams):
            do {
                let params = try collect(request, op, pathParams: pathParams)
                if op.returnsMarkdown { return .markdown(AgentGuide.markdown(baseURL: baseURL, operations: operations, build: requirementsBuild)) }
                // One order for every call: the schema, then what
                // is missing (with `requirement`), then the price, and only then does anything run.
                try validate(op, params)
                let checked = await preflightChecks(op, params)
                if let missing = checked.missing { throw missing }
                try gatePaid(op, allowPaid: params["allowPaid"] == .bool(true))
                if let price = checked.price { throw price }
                if op.name == "media.get" {
                    guard let media else { throw AgentAPIError(.notAvailable, "No project is open, so there is no media to fetch.") }
                    return try await media(params["path"]?.stringValue ?? "", request.header("range"))
                }
                return .json(try await run(op, params), status: Self.status(of: op, params))
            } catch let error as AgentAPIError {
                return .error(error)
            } catch {
                return .error(AgentAPIError(.internal, AgentAPIError.serverWords(error)).carrying(error))
            }
        }
    }

    // MARK: Parameters

    /// Path, query and JSON body parameters in one dictionary, each from where it belongs.
    func collect(_ request: AgentHTTPRequest, _ op: AgentOperation, pathParams: [String: String]) throws -> [String: JSONValue] {
        var params = pathParams.mapValues(JSONValue.string)
        for (key, raw) in request.query {
            // `rationale`: accepted on every operation, in the query too, and without effect.
            if key == AgentParam.rationale, op.param(key) == nil { continue }
            guard let param = op.param(key), param.location == .query else {
                throw AgentAPIError(.badRequest, "Unknown query parameter \"\(key)\" for \(op.name).\(accepted(op, .query))")
            }
            params[key] = Self.queryValue(raw, kind: param.kind)
        }
        // An upload's body is the file itself, not JSON (streamed to `bodyFile`).
        if op.rawBody { return params }
        let body = request.body.drop { $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }
        guard !body.isEmpty else { return params }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: Data(body)), case .object(let object) = json else {
            throw AgentAPIError(.badRequest, "The body must be a JSON object.")
        }
        for (key, value) in object {
            if key == AgentParam.rationale, op.param(key) == nil {
                guard case .string = value else { throw AgentAPIError(.badRequest, "\"rationale\" must be string.") }
                continue
            }
            guard let param = op.param(key), param.location == .body else {
                let hint = op.param(key).map { " It belongs in the \($0.location.rawValue)." } ?? accepted(op, .body)
                throw AgentAPIError(.badRequest, "Unknown body field \"\(key)\" for \(op.name).\(hint)")
            }
            params[key] = value
        }
        return params
    }

    private func accepted(_ op: AgentOperation, _ location: AgentParam.Location) -> String {
        let names = op.params.filter { $0.location == location }.map(\.name)
        return names.isEmpty ? " It takes none." : " Accepted: \(names.joined(separator: ", "))."
    }

    private static func queryValue(_ raw: String, kind: AgentParam.Kind) -> JSONValue {
        switch kind {
        case .number, .integer: Double(raw).map(JSONValue.number) ?? .string(raw)
        case .boolean: raw == "true" ? .bool(true) : raw == "false" ? .bool(false) : .string(raw)
        default: .string(raw)
        }
    }

    /// The field a paid request whose price is not known must carry (the series' shared rules).
    public static let allowUnknownPrice = "allowUnknownPrice"

    /// What the app's preflight says before anything runs, sorted by the order of the checks:
    /// what is missing (said before the price) and an unknown price (said after allowPaid). Asked
    /// only for an operation with a requirement or a price, so status.get never waits for it.
    private func preflightChecks(_ op: AgentOperation, _ params: [String: JSONValue]) async -> (missing: AgentAPIError?, price: AgentAPIError?) {
        guard let preflight, op.requires != .nothing || op.paid, let refusal = await preflight(op, params) else { return (nil, nil) }
        return refusal.reason == UnknownPriceRule.unknownPriceReason ? (nil, refusal) : (refusal, nil)
    }

    private func gatePaid(_ op: AgentOperation, allowPaid: Bool, step: Int? = nil) throws {
        guard op.paid, !allowPaid else { return }
        throw AgentAPIError(.paidNotAllowed,
            "\(op.name) calls a paid AI service and costs the user money. Send \"allowPaid\": true only if the user asked for it.",
            step: step)
    }

    /// Types and required parameters; throws 400 `bad_request`.
    public func validate(_ op: AgentOperation, _ params: [String: JSONValue]) throws {
        for (key, value) in params.sorted(by: { $0.key < $1.key }) {
            guard let param = op.param(key) else {
                throw AgentAPIError(.badRequest, "Unknown parameter \"\(key)\" for \(op.name).")
            }
            guard Self.accepts(param.kind, value) else {
                throw AgentAPIError(.badRequest, "\"\(key)\" must be \(param.kind.typeName).")
            }
        }
        // A paid operation's allowPaid is the price's question (`gatePaid`, after what is missing), not the schema's.
        for param in op.params where param.required && params[param.name] == nil && !(op.paid && param.name == "allowPaid") {
            throw AgentAPIError(.badRequest, "\(op.name) needs \"\(param.name)\" (\(param.kind.typeName)).")
        }
    }

    static func accepts(_ kind: AgentParam.Kind, _ value: JSONValue) -> Bool {
        switch (kind, value) {
        case (.string, .string): true
        case (.nonEmptyString, .string(let s)): !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case (.number, .number(let n)): n.isFinite
        case (.integer(let range), .number(let n)): n.isFinite && n.rounded() == n && range.contains(Int(n))
        case (.boolean, .bool): true
        case (.array, .array), (.steps, .array): true
        case (.strings, .array(let list)): list.allSatisfy { if case .string = $0 { true } else { false } }
        case (.object, .object): true
        case (.oneOf(let values), .string(let s)): values.contains(s)
        case (.nullableOneOf, .null), (.nullableString, .null), (.nullableDay, .null): true
        case (.nullableOneOf(let values), .string(let s)): values.contains(s)
        case (.nullableString, .string): true
        case (.nullableDay, .string(let s)): isDay(s)
        case (.schema(let schema), let value):
            switch (schema["type"]?.stringValue, value) {
            case ("array", .array), ("object", .object), ("string", .string), ("boolean", .bool), ("number", .number): true
            default: false
            }
        default: false
        }
    }

    /// `YYYY-MM-DD` and a real calendar day.
    public static func isDay(_ s: String) -> Bool {
        guard s.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = s.split(separator: "-").compactMap { Int($0) }
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let date = calendar.date(from: components) else { return false }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == parts[0] && back.month == parts[1] && back.day == parts[2]
    }

    // MARK: Running

    /// Performs an operation and, when it changed the project's data for a sibling app, says
    /// so (`requested`). Every operation and every step of a batch comes through here; a
    /// refused or failed one throws before anything is said.
    private func performed(_ op: AgentOperation, _ params: [String: JSONValue]) async throws -> JSONValue {
        let result = try await perform(op, params)
        // A plan's change is said when its job has done it (`saidWhenJobEnds`).
        if op.changesData(with: params), !AgentOperation.saidWhenJobEnds.contains(op.name) {
            let sibling = AgentCaller.sibling?.trimmingCharacters(in: .whitespaces) ?? ""
            if !sibling.isEmpty {
                await requested?(op, params, result, sibling)
            } else if AgentOperation.shownForEveryCaller.contains(op.name) {
                // Cannot be undone: said to the user whoever asked.
                await requested?(op, params, result, AgentOperation.unnamedCaller)
            }
        }
        return result
    }

    private func run(_ op: AgentOperation, _ params: [String: JSONValue]) async throws -> JSONValue {
        switch op.name {
        case "operations.list": .object(listingExtras.merging(["operations": .array(operations.map(\.json))]) { _, list in list })
        case "requirements.list": Requirements.listing(requirementsBuild, installed: await installed?() ?? [:])
        case "batch.run": try await runBatch(params)
        case "jobs.list": await listJobs()
        case "jobs.get": try await job(params["id"]?.stringValue ?? "")
        case "jobs.cancel": try await cancelJob(params["id"]?.stringValue ?? "")
        case "status.get":
            if let status { await withJobs(status()) } else { try await withJobs(perform(op, params)) }
        default: try await performed(op, params)
        }
    }

    // MARK: Jobs

    private func job(_ id: String) async throws -> JSONValue {
        guard let jobs, let job = await jobs.job(id) else { throw await unknownJob(id) }
        return await withMedia(job.response)
    }

    /// Every job still kept, newest first, each with its media beside its `result.urls`.
    private func listJobs() async -> JSONValue {
        let kept = await jobs?.recent ?? []
        var listed: [JSONValue] = []
        for job in kept {
            let withMedia = await withMedia(.object(["job": job.listed]))
            listed.append(withMedia["job"] ?? job.listed)
        }
        return .object(["jobs": .array(listed)])
    }

    /// `media` (one object per address) beside a finished job's `result.urls` (`AgentMedia`).
    private func withMedia(_ response: JSONValue) async -> JSONValue {
        guard case .object(var top) = response, case .object(var job)? = top["job"], case .object(let result)? = job["result"],
              result["urls"] != nil else { return response }
        job["result"] = .object(AgentMedia.addingMedia(to: result, server: await mediaServer?(), port: port))
        top["job"] = .object(job)
        return .object(top)
    }

    private func cancelJob(_ id: String) async throws -> JSONValue {
        guard let jobs else { throw await unknownJob(id) }
        return try await jobs.cancelWaiting(id).response
    }

    private func unknownJob(_ id: String) async -> AgentAPIError {
        if let jobs { return await jobs.unknown(id) }
        return AgentAPIError(.notFound, "No job with id \(id).")
    }

    /// The app's status with the queued and running jobs under `jobs`.
    private func withJobs(_ status: JSONValue) async -> JSONValue {
        guard case .object(var object) = status else { return status }
        let active = await jobs?.active ?? []
        object["jobs"] = .array(active.map(\.json))
        return .object(object)
    }

    private func runBatch(_ params: [String: JSONValue]) async throws -> JSONValue {
        guard case .array(let steps)? = params["steps"], !steps.isEmpty else {
            throw AgentAPIError(.badRequest, "\"steps\" must be a non-empty array.")
        }
        guard steps.count <= Self.maxBatchSteps else {
            throw AgentAPIError(.badRequest, "A batch has at most \(Self.maxBatchSteps) steps.")
        }
        let allowPaid = params["allowPaid"] == .bool(true)
        // Like `allowPaid`: said once at the top, and handed to the paid steps that take it.
        // It is this batch's own; nothing is remembered for the next request.
        let allowUnknownPrice = params[Self.allowUnknownPrice] == .bool(true)

        // Every step is checked before anything runs, so a typo in step 3 changes nothing.
        var planned: [(AgentOperation, [String: JSONValue])] = []
        for (index, step) in steps.enumerated() {
            // A malformed step is a malformed request: 400 `bad_request` with the step's index,
            // before any step has run. (`step_failed` is for a step that failed while running.)
            func failed(_ message: String) -> AgentAPIError {
                AgentAPIError(.badRequest, "Step \(index): \(message) Nothing was run.", step: index, extra: ["completed": .array([])])
            }
            guard case .object(let object) = step else { throw failed("a step must be a JSON object {\"op\", \"params\"}.") }
            guard case .string(let name)? = object["op"] else {
                throw failed("the step has no \"op\" (an operation name from GET /api/v1/operations).")
            }
            if let extra = object.keys.sorted().first(where: { $0 != "op" && $0 != "params" && $0 != AgentParam.rationale }) {
                throw failed("unknown field \"\(extra)\"; a step has only \"op\", \"params\" and \"rationale\".")
            }
            if let why = object[AgentParam.rationale] { guard case .string = why else { throw failed("\"rationale\" must be string.") } }
            var fields: [String: JSONValue]
            switch object["params"] {
            case nil, .null?: fields = [:]
            case .object(let params)?: fields = params
            default: throw failed("\"params\" must be a JSON object.")
            }
            guard let op = operations.first(where: { $0.name == name }) else { throw failed("unknown operation \"\(name)\".") }
            guard op.batchable else { throw failed("\(name) cannot run inside a batch.") }
            // `rationale` in a step's params: accepted, and not passed on.
            if op.param(AgentParam.rationale) == nil, let why = fields.removeValue(forKey: AgentParam.rationale) {
                guard case .string = why else { throw failed("\"rationale\" must be string.") }
            }
            if fields[Self.allowUnknownPrice] != nil {
                throw failed("\"allowUnknownPrice\" belongs at the top of the batch, not in a step.")
            }
            if let unknown = fields.keys.sorted().first(where: { op.param($0) == nil && $0 != "allowPaid" }) {
                let names = op.params.map(\.name)
                throw failed("unknown parameter \"\(unknown)\" for \(name).\(names.isEmpty ? " It takes none." : " Accepted: \(names.joined(separator: ", ")).")")
            }
            if op.paid {
                // A paid step without the batch's allowPaid: what it lacks is said before the price.
                // (With allowPaid the steps run in order, and an earlier step may open the project.)
                if !allowPaid, let missing = await preflightChecks(op, fields).missing {
                    var refusal = missing
                    refusal.message = "Step \(index): \(missing.message) Nothing was run."
                    refusal.step = index
                    refusal.extra["completed"] = .array([])
                    throw refusal
                }
                do { try gatePaid(op, allowPaid: allowPaid, step: index) } catch var error as AgentAPIError {
                    error.message = "Step \(index): \(error.message) Set \"allowPaid\": true at the top of the batch. Nothing was run."
                    throw error
                }
                fields["allowPaid"] = .bool(true)
                if allowUnknownPrice, op.param(Self.allowUnknownPrice) != nil { fields[Self.allowUnknownPrice] = .bool(true) }
            } else if fields["allowPaid"] != nil {
                throw failed("\"allowPaid\" belongs at the top of the batch, not in a step.")
            } else if allowPaid, op.param("allowPaid") != nil {
                // Not a paid operation, but one that does less without the confirmation (an
                // upload that then declines the server's image analysis): the batch's applies.
                fields["allowPaid"] = .bool(true)
            }
            do { try validate(op, fields) } catch let error as AgentAPIError { throw failed(error.message) }
            planned.append((op, fields))
        }

        // An unknown price is found BEFORE anything runs: every paid step is asked what its
        // price is, and a batch with a step of unknown price (and no `allowUnknownPrice` at
        // its top) is refused whole, before its first step: 422 `unprocessable`, reason
        // `unknown_price`, with the step's index. (It used to be found when the step ran, as
        // `step_failed`, after the steps before it had run.)
        if let preflight {
            for (index, (op, fields)) in planned.enumerated() where op.paid {
                // Only the price here: what is missing then is said when the step runs, since an
                // earlier step of the batch may give it (projects.open).
                guard var refusal = await preflight(op, fields), refusal.reason == UnknownPriceRule.unknownPriceReason else { continue }
                refusal.message = "Step \(index): \(refusal.message) Nothing was run: no step of the batch has started."
                refusal.step = index
                refusal.extra["completed"] = .array([])
                throw refusal
            }
        }

        var completed: [JSONValue] = []
        for (index, (op, fields)) in planned.enumerated() {
            do {
                let result = try await run(op, fields)
                // A step that starts a job records it (`result.job`) and does not wait for it.
                completed.append(.object(["index": .number(Double(index)), "op": .string(op.name),
                                          "status": .number(Double(Self.status(of: op, fields))), "result": result]))
            } catch {
                let cause = error as? AgentAPIError ?? AgentAPIError(.internal, AgentAPIError.serverWords(error)).carrying(error)
                var failure: [String: JSONValue] = ["code": .string(cause.code.rawValue), "message": .string(cause.message)]
                if let reason = cause.reason { failure["reason"] = .string(reason) }
                throw AgentAPIError(
                    .stepFailed, "Step \(index) (\(op.name)) failed: \(cause.message) Steps before it ran and were not undone.",
                    step: index,
                    extra: ["completed": .array(completed),
                            "failed": .object(["index": .number(Double(index)), "op": .string(op.name),
                                               "status": .number(Double(cause.status)),
                                               "error": .object(failure)])])
            }
        }
        return .object(["results": .array(completed)])
    }
}
