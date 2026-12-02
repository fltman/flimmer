import Foundation

/// Calls one running sibling's local agent API the way an external agent does (the series' shared rules):
/// its agent header (`X-Jammer-Agent: 1`) and `X-Sibling: flimmer` on every request, and never
/// an `Origin`, a cookie, a session token or anything of Flimmer's local helper (`SiblingPrivacy`). Long work follows the job pattern: 202 with `{job}`, then `GET /api/v1/jobs/{id}`.
public struct SiblingClient: Sendable {
    public let sibling: Sibling
    public let port: Int
    public let caller: Sibling
    let session: URLSession
    let directory: SiblingDirectory?
    /// What must never be in a request to a sibling (`SiblingPrivacy`).
    let privacy: SiblingPrivacy

    public init(sibling: Sibling, port: Int, caller: Sibling = .me, session: URLSession? = nil, directory: SiblingDirectory? = nil,
                privacy: SiblingPrivacy = .shared) {
        self.sibling = sibling
        self.port = port
        self.caller = caller
        self.session = session ?? SiblingDirectory.makeSession()
        self.directory = directory
        self.privacy = privacy
    }

    public var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    /// The headers of every sibling call. URLSession adds no `Origin`, and neither does this.
    static func addHeaders(_ request: inout URLRequest, sibling: Sibling, caller: Sibling) {
        request.setValue("1", forHTTPHeaderField: sibling.agentHeader)
        request.setValue(caller.slug, forHTTPHeaderField: "X-Sibling")
        request.setValue(nil, forHTTPHeaderField: "Origin")
    }

    public struct Response: Sendable {
        public var status: Int
        public var body: Data
        public var contentType: String?

        public func json() throws -> JSONValue {
            do { return try JSONDecoder().decode(JSONValue.self, from: body) } catch {
                throw SiblingError.badResponse(L("siblingClient.notJSON", count: body.count))
            }
        }
    }

    // MARK: Requests

    /// One request. A connection refused means the sibling has moved or quit: the port is
    /// forgotten, searched for again, and the request retried once on the new port (it never
    /// arrived anywhere, so retrying is safe). Other failures also forget the port.
    /// A cancelled task throws `CancellationError` (and the port is kept). With `checkStatus`
    /// false, an error status comes back as a `Response` instead of `.refused`.
    public func send(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil,
                     contentType: String? = nil, accept: String? = nil, timeout: TimeInterval = 120,
                     checkStatus: Bool = true) async throws -> Response {
        do {
            return try await sendOnce(method, path, query: query, body: body, contentType: contentType, accept: accept,
                                      timeout: timeout, checkStatus: checkStatus)
        } catch let error as URLError where error.code == .cancelled || Task.isCancelled {
            throw CancellationError()
        } catch let error as URLError where error.code == .cannotConnectToHost {
            guard let directory else { throw SiblingError.transport(error.localizedDescription) }
            await directory.forget(sibling)
            guard let port = await directory.port(of: sibling), port != self.port else { throw SiblingError.notRunning(sibling) }
            let moved = SiblingClient(sibling: sibling, port: port, caller: caller, session: session, directory: directory, privacy: privacy)
            do {
                return try await moved.sendOnce(method, path, query: query, body: body, contentType: contentType, accept: accept,
                                                timeout: timeout, checkStatus: checkStatus)
            } catch let error as URLError where error.code == .cancelled || Task.isCancelled {
                throw CancellationError()
            } catch let error as URLError {
                await directory.forget(sibling)
                throw SiblingError.transport(error.localizedDescription)
            }
        } catch let error as URLError {
            await directory?.forget(sibling)
            throw SiblingError.transport(error.localizedDescription)
        }
    }

    private func sendOnce(_ method: String, _ path: String, query: [String: String], body: Data?, contentType: String?,
                          accept: String?, timeout: TimeInterval, checkStatus: Bool) async throws -> Response {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.percentEncodedPath = path
        if !query.isEmpty {
            // Percent-encoded by hand: `+`, `&` and `=` in a value (a clip name) stay literal.
            let allowed = CharacterSet.urlQueryAllowed.subtracting(["+", "&", "=", "#"])
            components.percentEncodedQuery = query.sorted { $0.key < $1.key }.map {
                "\($0.key.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)"
            }.joined(separator: "&")
        }
        guard let url = components.url else { throw SiblingError.badResponse(L("siblingClient.badPath", path)) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        Self.addHeaders(&request, sibling: sibling, caller: caller)
        if let body {
            request.httpBody = body
            request.setValue(contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
        }
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        // The one place every request to a sibling passes: nothing of the local helper goes out.
        try privacy.check(request, to: sibling)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SiblingError.badResponse(L("siblingClient.noHTTP")) }
        let result = Response(status: http.statusCode, body: data, contentType: http.value(forHTTPHeaderField: "Content-Type"))
        guard !checkStatus || (200..<300).contains(http.statusCode) else { throw Self.refusal(status: http.statusCode, body: data) }
        return result
    }

    /// `{"error": {"code", "message"}}` as `.refused`.
    static func refusal(status: Int, body: Data) -> SiblingError {
        let error = (try? JSONDecoder().decode(JSONValue.self, from: body))?["error"]
        // The sibling does not know the price and the request did not accept that
        // (422, reason `unknown_price`): said as that, with the reason, not as a plain refusal.
        if error?["reason"]?.stringValue == UnknownPriceRule.unknownPriceReason {
            return .unknownPriceRefused(message: error?["message"]?.stringValue ?? "")
        }
        return .refused(status: status, code: error?["code"]?.stringValue ?? "http_\(status)",
                        message: error?["message"]?.stringValue ?? HTTPURLResponse.localizedString(forStatusCode: status))
    }

    func sendJSON(_ method: String, _ path: String, query: [String: String] = [:], json: JSONValue? = nil,
                  timeout: TimeInterval = 120) async throws -> JSONValue {
        let body = json.map { AgentHTTPResponse.encodeJSON($0) }
        return try await send(method, path, query: query, body: body, contentType: "application/json", timeout: timeout).json()
    }

    // MARK: The API

    public func status() async throws -> JSONValue { try await sendJSON("GET", "/api/v1/status", timeout: 5) }

    /// `GET /api/v1/operations`: the operations an assistant may offer as tools.
    public func operations() async throws -> [SiblingOperation] {
        let data = try await send("GET", "/api/v1/operations", timeout: 5).body
        struct List: Decodable { let operations: [SiblingOperation] }
        do { return try JSONDecoder().decode(List.self, from: data).operations } catch {
            throw SiblingError.badResponse(L("siblingClient.operations", error.localizedDescription))
        }
    }

    /// The sibling's open documents (`GET /api/v1/documents`).
    public func documents() async throws -> [SiblingDocument] {
        let json = try await sendJSON("GET", "/api/v1/documents", timeout: 5)
        guard case .array(let list)? = json["documents"] else { return [] }
        return list.compactMap { d in
            d["id"]?.stringValue.map { SiblingDocument(id: $0, name: d["name"]?.stringValue ?? "", frontmost: d["frontmost"] == true) }
        }
    }

    /// The document in the sibling's frontmost window: "det här klippet" there.
    public func frontmostDocument() async throws -> SiblingDocument? {
        try await documents().first(where: \.frontmost)
    }

    public typealias UploadProgress = @Sendable (_ sent: Int, _ total: Int) async -> Void

    /// Opens audio as a new, visible document. Up to the sibling's single-request limit the bytes
    /// go raw in one `POST /api/v1/documents?name=…`; bigger files go through an upload in
    /// chunks (`uploadChunked`), which `{"upload": id, "name"}` then opens. A cancelled or
    /// failed upload is thrown away in the sibling.
    public func openDocument(wav: Data, name: String, policy: SiblingUploadPolicy = .init(),
                             progress: UploadProgress = { _, _ in }) async throws -> String {
        let json: JSONValue
        if wav.count <= policy.singleRequestLimit {
            json = try await send("POST", "/api/v1/documents", query: ["name": name], body: wav, contentType: "audio/wav").json()
        } else {
            let upload = try await createUpload()
            do {
                try await uploadChunks(wav, to: upload, policy: policy, progress: progress)
                try Task.checkCancellation()
                json = try await sendJSON("POST", "/api/v1/documents", json: .object(["upload": .string(upload), "name": .string(name)]),
                                          timeout: 600)
            } catch {
                await discardUpload(upload)
                if Task.isCancelled { throw CancellationError() }
                throw error
            }
        }
        guard let id = json["document"]?["id"]?.stringValue else { throw SiblingError.badResponse(L("siblingClient.noDocumentId")) }
        return id
    }

    /// Opens a new, blank image document (Glimmer: `{width, height, background}`), named with
    /// `?name=` and the JSON `name` both, in a visible window. Returns its id.
    public func createBlankDocument(width: Int, height: Int, background: String, name: String) async throws -> String {
        let body: JSONValue = .object(["width": .number(Double(width)), "height": .number(Double(height)),
                                       "background": .string(background), "name": .string(name)])
        let json = try await send("POST", "/api/v1/documents", query: ["name": name], body: AgentHTTPResponse.encodeJSON(body),
                                  contentType: "application/json").json()
        guard let id = json["document"]?["id"]?.stringValue else { throw SiblingError.badResponse(L("siblingClient.noDocumentId")) }
        return id
    }

    /// `add_image` with the picture's own bytes (Glimmer: `POST /api/v1/documents/{id}/layers`):
    /// the body is the image, as when a document is opened (`Content-Type: image/jpeg`,
    /// `image/png`, else `application/octet-stream`, which Glimmer also reads), and `fit`, `name`
    /// and the top-left `x` and `y` (document pixels; centred without them) go in the query. The
    /// new layer lands above the active one and becomes the active one; one undo step there.
    /// Returns the layer's id (201 `{layer: {id, name, bounds}}`).
    public func addImageLayer(documentId: String, data: Data, fit: String = "cover", name: String? = nil,
                              x: Int? = nil, y: Int? = nil) async throws -> String {
        var query = ["fit": fit]
        if let name, !name.isEmpty { query["name"] = name }
        if let x { query["x"] = String(x) }
        if let y { query["y"] = String(y) }
        let json = try await send("POST", "/api/v1/documents/\(Self.segment(documentId))/layers", query: query, body: data,
                                  contentType: Self.imageContentType(data), accept: "application/json", timeout: 120).json()
        guard let id = json["layer"]?["id"]?.stringValue else { throw SiblingError.badResponse(L("siblingClient.noLayerId")) }
        return id
    }

    /// The media type of image bytes by their first bytes: JPEG and PNG by name, anything else
    /// as plain bytes (Glimmer reads HEIC, TIFF and WebP from those too).
    static func imageContentType(_ data: Data) -> String {
        let head = [UInt8](data.prefix(8))
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        return "application/octet-stream"
    }

    /// Whether a document's waveform has sound, asked as Glimmer's `add_waveform` asks it
    /// (Jämmer: `GET /api/v1/documents/{id}/waveform?width=N`, `{"waveform": {"tracks":
    /// [{"channels": [[[min, max], …]]}]}}`): true when some column is not silent. False for all
    /// zeros, for a waveform still being made (202, or `"status": "building"`), and for one
    /// without columns. An error status throws.
    public func waveformHasSound(documentId: String, columns: Int) async throws -> Bool {
        let response = try await send("GET", "/api/v1/documents/\(Self.segment(documentId))/waveform",
                                      query: ["width": String(min(max(columns, 8), 4_000))], accept: "application/json", timeout: 5)
        if response.status == 202 { return false }
        let json = try response.json()
        if json["status"]?.stringValue == "building" || json["waveform"]?["status"]?.stringValue == "building" { return false }
        guard case .array(let tracks)? = json["waveform"]?["tracks"] else { return false }
        for track in tracks {
            guard case .array(let channels)? = track["channels"] else { continue }
            for channel in channels {
                guard case .array(let columns) = channel else { continue }
                for column in columns {
                    guard case .array(let pair) = column else { continue }
                    if pair.contains(where: { abs($0.doubleValue ?? 0) > 0 }) { return true }
                }
            }
        }
        return false
    }

    /// `POST …/export` with a JSON body, answered with the image's bytes. A 422 `unprocessable`
    /// whose `reason` is `over_byte_limit` throws `.overByteLimit`, so the caller can try a smaller size.
    public func exportImage(documentId: String, _ body: [String: JSONValue]) async throws -> Data {
        let response = try await send("POST", "/api/v1/documents/\(Self.segment(documentId))/export",
                                      body: AgentHTTPResponse.encodeJSON(.object(body)), contentType: "application/json",
                                      accept: "image/jpeg, image/png", timeout: 300, checkStatus: false)
        guard (200..<300).contains(response.status) else {
            let error = (try? JSONDecoder().decode(JSONValue.self, from: response.body))?["error"]
            if response.status == 422, error?["reason"]?.stringValue == "over_byte_limit" {
                throw SiblingError.overByteLimit(error?["message"]?.stringValue ?? "over_byte_limit")
            }
            throw Self.refusal(status: response.status, body: response.body)
        }
        return response.body
    }

    // MARK: Uploads in chunks

    /// `POST /api/v1/uploads` → the new upload's id.
    public func createUpload() async throws -> String {
        let json = try await sendJSON("POST", "/api/v1/uploads")
        guard let id = json["upload"]?["id"]?.stringValue else { throw SiblingError.badResponse(L("siblingClient.noUpload")) }
        return id
    }

    /// `GET /api/v1/uploads/{id}`: how many bytes the sibling has received.
    public func uploadedSize(_ id: String) async throws -> Int {
        let json = try await sendJSON("GET", "/api/v1/uploads/\(Self.segment(id))", timeout: 10)
        guard let size = json["upload"]?["size"]?.doubleValue else { throw SiblingError.badResponse(L("siblingClient.noUploadSize")) }
        return Int(size)
    }

    /// `PUT /api/v1/uploads/{id}?offset=N`: appends a chunk; `offset` must equal the bytes received
    /// so far. Answers the size after it.
    public func putChunk(_ chunk: Data, to id: String, offset: Int) async throws -> Int {
        let json = try await send("PUT", "/api/v1/uploads/\(Self.segment(id))", query: ["offset": String(offset)], body: chunk,
                                  contentType: "application/octet-stream").json()
        guard let size = json["upload"]?["size"]?.doubleValue else { throw SiblingError.badResponse(L("siblingClient.noUploadSize")) }
        return Int(size)
    }

    /// Sends `data` in chunks of `policy.chunkSize`, in order. A failed chunk is tried again up
    /// to `policy.retries` times; before each new try the sibling is asked how much it has
    /// (`GET`), and the upload goes on from there, so a chunk that arrived although its answer
    /// was lost is not sent twice. Stops at once when the task is cancelled.
    public func uploadChunks(_ data: Data, to id: String, policy: SiblingUploadPolicy = .init(),
                             progress: UploadProgress = { _, _ in }) async throws {
        let total = data.count
        let chunkSize = max(1, policy.chunkSize)
        var offset = 0
        var failures = 0
        await progress(0, total)
        while offset < total {
            try Task.checkCancellation()
            let end = min(offset + chunkSize, total)
            do {
                let chunk = data.subdata(in: (data.startIndex + offset)..<(data.startIndex + end))
                let size = try await putChunk(chunk, to: id, offset: offset)
                guard size > offset, size <= total else { throw SiblingError.badResponse(L("siblingClient.uploadSize", count: size, Localization.number(Double(end)))) }
                offset = size
                failures = 0
                await progress(offset, total)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                failures += 1
                guard failures <= policy.retries, Self.isRetryable(error) else { throw error }
                try await Task.sleep(for: policy.retryDelay * failures)
                if let received = try? await uploadedSize(id), (0...total).contains(received), received != offset {
                    offset = received
                    await progress(offset, total)
                }
            }
        }
    }

    /// `DELETE /api/v1/uploads/{id}`, also from a cancelled task. Errors are ignored: the sibling
    /// throws idle uploads away after an hour anyway.
    public func discardUpload(_ id: String) async {
        await Task { _ = try? await send("DELETE", "/api/v1/uploads/\(Self.segment(id))", timeout: 10) }.value
    }

    /// Worth another try: the connection, a garbled answer, a wrong offset (409, resumed from what
    /// the sibling reports), a timeout or a server error. Not: a missing upload, too large, a full disk.
    static func isRetryable(_ error: Error) -> Bool {
        switch error as? SiblingError {
        case .transport?, .badResponse?: true
        case .refused(let status, _, _)?: [408, 409, 429].contains(status) || ((500...599).contains(status) && status != 507)
        default: false
        }
    }

    // MARK: Steps and the rest

    /// Runs steps as one request: one undo step in the sibling. A step that fails (422 with
    /// `results`) throws `SiblingStepsFailure`, which says what happened to each step.
    ///
    /// `allowUnknownPrice`: sent (as `true`) only when the caller says so, which it does only
    /// after the user's yes to an unknown price for this sibling (`UnknownPriceRule.sibling`).
    /// The field is otherwise not in the body at all, and never without `allowPaid`.
    public func runSteps(documentId: String, _ steps: [SiblingStep], allowPaid: Bool, allowUnknownPrice: Bool = false) async throws -> JSONValue {
        var fields: [String: JSONValue] = [
            "steps": .array(steps.map { .object(["op": .string($0.op), "params": .object($0.params)]) }),
            "allowPaid": .bool(allowPaid),
        ]
        if allowPaid, allowUnknownPrice { fields["allowUnknownPrice"] = true }
        let body: JSONValue = .object(fields)
        let response = try await send("POST", "/api/v1/documents/\(Self.segment(documentId))/steps",
                                      body: AgentHTTPResponse.encodeJSON(body), contentType: "application/json", checkStatus: false)
        if (200..<300).contains(response.status) { return try response.json() }
        let json = try? JSONDecoder().decode(JSONValue.self, from: response.body)
        if case .array(let list)? = json?["results"], case .refused(let status, let code, let message) = Self.refusal(status: response.status, body: response.body) {
            throw SiblingStepsFailure(status: status, code: code, message: message,
                                      step: json?["error"]?["step"]?.doubleValue.map(Int.init), results: list)
        }
        throw Self.refusal(status: response.status, body: response.body)
    }

    /// The rendered document as WAV bytes (dithered below 24 bit).
    public func export(documentId: String, bitDepth: Int = 24) async throws -> Data {
        let body = AgentHTTPResponse.encodeJSON(.object(["format": "wav", "bitDepth": .number(Double(bitDepth)),
                                                         "dither": .bool(bitDepth < 24)]))
        let response = try await send("POST", "/api/v1/documents/\(Self.segment(documentId))/export", body: body,
                                      contentType: "application/json", accept: "audio/wav", timeout: 600)
        guard response.body.count > 12, response.body.prefix(4) == Data("RIFF".utf8) else {
            throw SiblingError.badResponse(L("siblingClient.notWAV"))
        }
        return response.body
    }

    /// Calls an operation that has its own endpoint (`call`), filling `{param}` segments and the
    /// query from the properties marked `x-in`, and the JSON body from the rest. A job (202) is
    /// answered as `{"job": …}`; follow it with `followJob`.
    public func call(_ operation: SiblingOperation, args: [String: JSONValue], allowPaid: Bool = false, allowUnknownPrice: Bool = false) async throws -> JSONValue {
        guard let call = operation.call else { throw SiblingError.badResponse(L("siblingClient.stepNotCall", operation.name)) }
        var path = call.path
        var query: [String: String] = [:]
        var body: [String: JSONValue] = [:]
        for (key, value) in args {
            switch operation.location(of: key) {
            case "path": path = path.replacingOccurrences(of: "{\(key)}", with: Self.segment(Self.text(value)))
            case "query": query[key] = Self.text(value)
            default:
                if call.method == "GET" { query[key] = Self.text(value) } else { body[key] = value }
            }
        }
        // `rationale` goes where the body is not JSON's to carry it: an operation whose other
        // parameters are all in the path or the query (Glimmer's add_image, POST …/layers, whose
        // body is the picture) takes it in the query, also when its schema does not say where.
        if call.method != "GET", let why = body[SiblingSchema.rationale], operation.rationaleInQuery {
            body[SiblingSchema.rationale] = nil
            query[SiblingSchema.rationale] = Self.text(why)
        }
        if path.contains("{") { throw SiblingError.badResponse(L("siblingClient.missingValue", operation.name, path)) }
        if operation.paid, allowPaid, call.method != "GET" { body["allowPaid"] = true }
        // Only for an operation whose price the sibling does not state, and only after the user's yes.
        if operation.hasUnknownPrice, allowPaid, allowUnknownPrice, call.method != "GET" { body["allowUnknownPrice"] = true }
        let response = try await send(call.method, path, query: query,
                                      body: call.method == "GET" ? nil : AgentHTTPResponse.encodeJSON(.object(body)),
                                      contentType: "application/json", accept: "application/json")
        if response.contentType?.hasPrefix("application/json") == false {
            return .object(["contentType": .string(response.contentType ?? ""), "bytes": .number(Double(response.body.count))])
        }
        return try response.json()
    }

    public func job(_ id: String) async throws -> SiblingJob {
        try SiblingJob(try await sendJSON("GET", "/api/v1/jobs/\(Self.segment(id))", timeout: 10))
    }

    /// Polls a job until it is done; throws `.jobFailed` when it failed or was cancelled. When
    /// the task is cancelled, the job is cancelled in the sibling too (`DELETE /api/v1/jobs/{id}`).
    public func followJob(_ id: String, every interval: Duration = .seconds(1), timeout: Duration = .seconds(1800),
                          progress: @Sendable (SiblingJob) async -> Void = { _ in }) async throws -> SiblingJob {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        do {
            while true {
                try Task.checkCancellation()
                let job = try await job(id)
                await progress(job)
                switch job.status {
                case "done": return job
                case "queued", "running":
                    guard clock.now < deadline else { throw SiblingError.jobFailed(code: "timeout", message: L("siblingClient.jobTimeout")) }
                    try await Task.sleep(for: interval)
                case "failed", "canceled", "cancelled":
                    // the series' shared rules: the status is `canceled`; the older spelling is accepted too.
                    throw SiblingError.jobFailed(code: job.error?.code ?? job.status, message: job.error?.message ?? job.status)
                default:
                    // A status this build does not know ends the wait with an error. Waiting on
                    // it would last until the time limit: half an hour of nothing.
                    throw SiblingError.jobFailed(code: job.error?.code ?? "unknown_status",
                                                 message: job.error?.message ?? L("siblingClient.unknownStatus", job.status))
                }
            }
        } catch {
            guard error is CancellationError || Task.isCancelled else { throw error }
            await Task { _ = try? await send("DELETE", "/api/v1/jobs/\(Self.segment(id))", timeout: 10) }.value
            throw CancellationError()
        }
    }

    static func segment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/", "?", "#"])) ?? value
    }

    /// A value as it goes into a path or query: strings as they are, lists comma-separated.
    static func text(_ value: JSONValue) -> String {
        switch value {
        case .string(let s): s
        case .number(let n): n.rounded() == n && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .bool(let b): b ? "true" : "false"
        case .array(let items): items.map(text).joined(separator: ",")
        case .null: ""
        case .object: String(decoding: AgentHTTPResponse.encodeJSON(value), as: UTF8.self)
        }
    }
}

/// An open document of a sibling. `frontmost` marks the one in its frontmost window.
public struct SiblingDocument: Sendable, Hashable {
    public var id: String
    public var name: String
    public var frontmost: Bool
    public init(id: String, name: String, frontmost: Bool) {
        self.id = id
        self.name = name
        self.frontmost = frontmost
    }
}

/// One step of a `steps` request.
public struct SiblingStep: Sendable, Hashable {
    public var op: String
    public var params: [String: JSONValue]
    public init(op: String, params: [String: JSONValue] = [:]) {
        self.op = op
        self.params = params
    }
}

/// The series' job shape: `{"job": {"id", "kind", "status", "progress", "error"?, "result"?}}`.
public struct SiblingJob: Sendable, Hashable {
    public var id: String
    public var status: String
    public var progress: Double
    public var error: (code: String, message: String)?
    public var json: JSONValue

    public init(_ response: JSONValue) throws {
        guard let job = response["job"], let id = job["id"]?.stringValue, let status = job["status"]?.stringValue else {
            throw SiblingError.badResponse(L("siblingClient.noJob"))
        }
        self.id = id
        self.status = status
        progress = job["progress"]?.doubleValue ?? 0
        if let e = job["error"] { error = (e["code"]?.stringValue ?? "", e["message"]?.stringValue ?? "") }
        json = job
    }

    public static func == (a: SiblingJob, b: SiblingJob) -> Bool { a.json == b.json }
    public func hash(into hasher: inout Hasher) { hasher.combine(json) }
}

/// How audio goes to a sibling (Jämmer's guide, "Big files"): one request up to its body limit
/// (256 MB), above it an upload in chunks. Tests inject small numbers.
public struct SiblingUploadPolicy: Sendable, Hashable {
    /// The largest body the sibling takes in one request.
    public var singleRequestLimit: Int
    /// Bytes per `PUT` (Jämmer takes at most 256 MB per chunk).
    public var chunkSize: Int
    /// Further tries for a chunk that failed.
    public var retries: Int
    /// The wait before the first new try; it grows with each one.
    public var retryDelay: Duration

    public static let jammerBodyLimit = 256 * 1024 * 1024

    public init(singleRequestLimit: Int = jammerBodyLimit, chunkSize: Int = 8 * 1024 * 1024, retries: Int = 3,
                retryDelay: Duration = .milliseconds(500)) {
        self.singleRequestLimit = singleRequestLimit
        self.chunkSize = chunkSize
        self.retries = retries
        self.retryDelay = retryDelay
    }
}

/// A `/steps` request the sibling refused at one step (422 `step_failed`). Nothing of the
/// request was applied; `results` has each step's `status`: `reverted` (it had run),
/// `failed` or `skipped`.
public struct SiblingStepsFailure: Error, LocalizedError, Sendable, Equatable {
    public var status: Int
    public var code: String
    public var message: String
    /// The index of the failed step in the request.
    public var step: Int?
    public var results: [JSONValue]

    public var errorDescription: String? { "\(message) (\(code))" }
}
