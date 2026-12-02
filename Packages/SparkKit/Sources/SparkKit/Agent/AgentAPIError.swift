import Foundation

/// An error from the local agent API, sent as `{"error":{"code","message","step"?,"reason"?}}`.
public struct AgentAPIError: Error, Sendable, Equatable {
    public enum Code: String, Sendable, CaseIterable {
        /// 400: the request or its parameters are wrong.
        case badRequest = "bad_request"
        /// 402: a paid operation without `"allowPaid": true`.
        case paidNotAllowed = "paid_not_allowed"
        /// 403: refused for security (Host, Origin, missing `X-Flimmer-Agent` header).
        case forbidden
        /// 404: no such route, project, node, shot, script or command.
        case notFound = "not_found"
        /// 409: nobody is signed in, no project is open, or the project is read-only.
        case notAvailable = "not_available"
        /// 422: a batch step failed; `step` is its index.
        case stepFailed = "step_failed"
        /// 422: a valid request that cannot be carried out (nothing to do, or the target is in a
        /// state where the operation makes no sense); `reason` says which.
        case unprocessable
        /// 500: something went wrong inside Flimmer or on its server.
        case `internal`
        /// 413: an upload (or one chunk of it) over the limits in `GET /api/v1/operations` (`uploads`).
        case tooLarge = "too_large"
        /// 415: an upload that is not a WAV Flimmer takes (decided by its content).
        case unsupportedMedia = "unsupported_media"
        /// 507: the disk Flimmer writes to is too full.
        case noSpace = "no_space"

        public var status: Int {
            switch self {
            case .badRequest: 400
            case .paidNotAllowed: 402
            case .forbidden: 403
            case .notFound: 404
            case .notAvailable: 409
            case .stepFailed, .unprocessable: 422
            case .internal: 500
            case .tooLarge: 413
            case .unsupportedMedia: 415
            case .noSpace: 507
            }
        }
    }

    public var code: Code
    public var message: String
    /// The index of the batch step this error is about.
    public var step: Int?
    /// A stable snake_case reason for `unprocessable` (`nothing_to_change`, `node_locked`, …).
    public var reason: String?
    /// The HTTP status; the code's own unless overridden (413/431 for oversized requests).
    public var status: Int
    /// More top-level fields beside `error` (a batch's completed steps).
    public var extra: [String: JSONValue]
    /// The Flimmer server's own code for the refusal this error passes on (`not_found`,
    /// `read_only`, `provider_error` …; videoproducer `server/src/lib/error-codes.json`), when
    /// the server gave one. Beside `code` and `message`, which are the agent API's own.
    public var serverCode: String?
    /// The HTTP status of the server's answer this error came from (`carrying`), if any.
    public var serverStatus: Int?
    /// More fields INSIDE the error object (`item`: the index of the plan item it is about;
    /// `expected`: what Flimmer has).
    public var fields: [String: JSONValue] = [:]

    /// The index into a sibling plan's `items` this error is about (`error.item`).
    public var item: Int? {
        get { fields["item"]?.doubleValue.map { Int($0) } }
        set { fields["item"] = newValue.map { .number(Double($0)) } }
    }

    public init(_ code: Code, _ message: String, step: Int? = nil, reason: String? = nil, status: Int? = nil,
                extra: [String: JSONValue] = [:]) {
        self.code = code
        self.message = message
        self.step = step
        self.reason = reason
        self.status = status ?? code.status
        self.extra = extra
    }

    public var json: JSONValue {
        var error: [String: JSONValue] = ["code": .string(code.rawValue), "message": .string(message)]
        if let step { error["step"] = .number(Double(step)) }
        if let reason { error["reason"] = .string(reason) }
        if let serverCode { error["serverCode"] = .string(serverCode) }
        for (key, value) in fields where error[key] == nil { error[key] = value }
        var object = extra
        object["error"] = .object(error)
        return .object(object)
    }

    /// This error with the server's own code of `error`, when `error` is a server refusal that
    /// has one, and what is missing (`requirement`: an id in `GET /api/v1/requirements`) when the
    /// server named it. The message is not touched.
    public func carrying(_ error: Error) -> AgentAPIError {
        guard case APIError.server(let status, _, let answer) = error else { return self }
        var copy = self
        // The server's status, for `AgentProjectAccess` (a 404 may be the access, block 403→404).
        copy.serverStatus = status
        guard let answer else { return copy }
        copy.serverCode = answer.code
        if let requirement = answer.requirement, !requirement.isEmpty { copy.fields["requirement"] = .string(requirement) }
        return copy
    }

    /// What `error` says, for an agent: the server's own English `error` text for a server
    /// refusal, never the app's text for its code (which is in the user's language).
    public static func serverWords(_ error: Error) -> String {
        if case APIError.server(_, let message, _) = error { return message }
        return error.localizedDescription
    }

    /// 422 `unprocessable`: the request is valid but cannot be carried out, for `reason`.
    public static func unprocessable(_ reason: String, _ message: String) -> AgentAPIError {
        AgentAPIError(.unprocessable, message, reason: reason)
    }

    /// `projects.open` for an id that is not in the project list: 409 `not_available`
    /// (reason `projects_loading`) until the list has been read, so that an
    /// agent waits instead of believing the project does not exist (4 s after launch the answer
    /// was a wrong `not_found`); 404 `not_found` once the list is loaded. Nil when the id is known.
    public static func projectLookup(id: String, known: [String], listLoaded: Bool) -> AgentAPIError? {
        if known.contains(id) { return nil }
        guard listLoaded else {
            return AgentAPIError(.notAvailable, "The project list is loading: Flimmer has not read it yet. Wait a second and send the request again.",
                                 reason: "projects_loading")
        }
        return AgentAPIError(.notFound, "No project with id \(id) in the open workspace (see GET /api/v1/projects).")
    }

    /// `projects.open` for a project the account can reach, but in ANOTHER workspace than the
    /// one Flimmer's window shows: 409 `not_available`, reason `other_workspace`, with the
    /// workspace beside `error`. It is not a 404 (the project exists and the account may open
    /// it), and Flimmer does not switch workspace for an agent: the user does that.
    public static func projectInOtherWorkspace(id: String, workspaceId: String, workspaceName: String?) -> AgentAPIError {
        let name = (workspaceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let said = name.isEmpty ? "another workspace (\(workspaceId))" : "the workspace \"\(name)\""
        return AgentAPIError(.notAvailable,
                             "The project \(id) is in \(said), not in the workspace open in Flimmer's window. Flimmer does not switch workspace for an agent: ask the user to switch to it, then send the request again.",
                             reason: "other_workspace",
                             extra: ["workspace": .object(["id": .string(workspaceId), "name": name.isEmpty ? .null : .string(name)])])
    }

    // Common errors.
    // What is missing names itself (`requirement`): the two states of the window an operation's
    // `requires` asks for, beside the ids of GET /api/v1/requirements.
    public static let notSignedIn = AgentAPIError(.notAvailable, "Nobody is signed in to Flimmer. Ask the user to sign in, then try again.")
        .requiring("signedIn")
    public static let noProject = AgentAPIError(.notAvailable,
        "No project is open in Flimmer. Open one with POST /api/v1/projects/{id}/open (ids from GET /api/v1/projects).")
        .requiring("openProject")

    /// This error with what is missing named (`error.requirement`).
    public func requiring(_ requirement: String) -> AgentAPIError {
        var copy = self
        copy.fields["requirement"] = .string(requirement)
        return copy
    }
}
