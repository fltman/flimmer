import Foundation

// MARK: - ComfyUI bridge (§17)

/// The server's single, global bridge (shared by every user of the server).
public struct ComfyUIStatus: Decodable, Sendable, Hashable {
    public var connected: Bool
    public var url: String?
    public var queueRemaining: Int?
    public var queueRunning: Int?
    public var currentPromptId: String?
    /// Whether the signed-in user may connect or disconnect the bridge, and when not, why:
    /// `not_server_admin` or `no_server_admins`. Nil from a server older than 2026-11-16, which
    /// let any workspace owner or admin change it.
    public var canChange: Bool?
    public var changeRefusal: String?

    public init(connected: Bool, url: String? = nil, queueRemaining: Int? = nil, queueRunning: Int? = nil, currentPromptId: String? = nil,
                canChange: Bool? = nil, changeRefusal: String? = nil) {
        self.connected = connected; self.url = url; self.queueRemaining = queueRemaining
        self.queueRunning = queueRunning; self.currentPromptId = currentPromptId
        self.canChange = canChange; self.changeRefusal = changeRefusal
    }

    /// Who may change the bridge, as the panel shows it.
    public enum BridgeChange: Sendable, Equatable {
        /// This user may connect and disconnect (or the server is too old to say).
        case allowed
        /// The server has administrators (`SERVER_ADMIN_EMAILS`), and this user is not one.
        case notServerAdmin
        /// The server names no administrators: the bridge is set where the server is started.
        case setOnServer

        /// The reason shown in place of the control; nil when the control is shown.
        public var reason: String? {
            switch self {
            case .allowed: nil
            case .notServerAdmin: L("comfyUI.bridge.notServerAdmin")
            case .setOnServer: L("comfyUI.bridge.setOnServer")
            }
        }
    }

    public var bridgeChange: BridgeChange {
        guard canChange == false else { return .allowed }
        return changeRefusal == "no_server_admins" ? .setOnServer : .notServerAdmin
    }
}

/// A saved workflow (ComfyUI API-format JSON), scoped to a workspace. Custom workflows can
/// use `__IMAGE_URL__` and `__NODE_ID__` placeholders.
public struct ComfyUIWorkflow: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var workspaceId: String?
    public var name: String
    public var description: String?
    public var workflow: [String: JSONValue]
    public var createdAt: Date?
    public var updatedAt: Date?
}

public struct ComfyUIQueued: Decodable, Sendable, Hashable {
    public var promptId: String
    public var number: Int?

    enum CodingKeys: String, CodingKey { case promptId, prompt_id, number }
    public init(promptId: String, number: Int?) { self.promptId = promptId; self.number = number }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // `send` answers {promptId}, `queue` passes ComfyUI's raw {prompt_id} through.
        if let id = try c.decodeIfPresent(String.self, forKey: .promptId) { promptId = id }
        else { promptId = try c.decode(String.self, forKey: .prompt_id) }
        number = try c.decodeIfPresent(Int.self, forKey: .number)
    }
}

public struct ComfyUIHistory: Decodable, Sendable, Hashable {
    public struct Image: Decodable, Sendable, Hashable { public var filename: String; public var subfolder: String?; public var type: String? }
    public struct Output: Decodable, Sendable, Hashable { public var images: [Image]? }
    public struct Status: Decodable, Sendable, Hashable {
        public var statusStr: String?
        public var completed: Bool?
        enum CodingKeys: String, CodingKey { case statusStr = "status_str", completed }
    }
    public var outputs: [String: Output]
    public var status: Status?

    public var imageCount: Int { outputs.values.reduce(0) { $0 + ($1.images?.count ?? 0) } }
    public var isComplete: Bool { status?.completed == true || status?.statusStr == "success" }
    public var isError: Bool { status?.statusStr == "error" }
}

public struct ComfyUIImport: Decodable, Sendable, Hashable {
    public struct ImportedAsset: Decodable, Sendable, Hashable, Identifiable {
        public var id: String
        /// `/uploads/generated/…` on current servers; older servers return a `data:` URL.
        public var url: String
        public var filename: String
        public var width: Double?
        public var height: Double?

        /// True when the server saved the image as a file (no re-upload needed).
        public var isStoredFile: Bool { !url.hasPrefix("data:") }

        /// Image bytes and a file extension decoded from the `data:` URL, or nil.
        public var decodedImage: (data: Data, fileExtension: String)? {
            ComfyUIImport.decodeDataURL(url)
        }
    }
    public var imported: Int
    public var assets: [ImportedAsset]

    public static func decodeDataURL(_ url: String) -> (data: Data, fileExtension: String)? {
        guard url.hasPrefix("data:"), let comma = url.firstIndex(of: ",") else { return nil }
        let header = url[url.index(url.startIndex, offsetBy: 5)..<comma]
        guard header.hasSuffix(";base64"), let data = Data(base64Encoded: String(url[url.index(after: comma)...])) else { return nil }
        let mime = header.dropLast(";base64".count)
        let ext = switch mime {
        case "image/jpeg": "jpg"
        case "image/webp": "webp"
        case "image/gif": "gif"
        default: "png"
        }
        return (data, ext)
    }
}

/// A `comfyui:*` workspace event. EventSocket currently forwards these as `.other(type:)`;
/// `ComfyUIEvent.decode(_:)` parses the raw frame (see the integration notes).
public enum ComfyUIEvent: Sendable, Hashable {
    case executionStart(promptId: String, nodeId: String?)
    /// `node` is the ComfyUI graph node being executed (nil when the run finished).
    case progress(promptId: String, node: String?, nodeId: String?)
    case stepProgress(promptId: String, value: Double, max: Double, nodeId: String?)
    case completed(promptId: String, nodeId: String?)
    case failed(promptId: String, error: String, nodeId: String?)

    public var promptId: String {
        switch self {
        case .executionStart(let p, _), .progress(let p, _, _), .stepProgress(let p, _, _, _), .completed(let p, _), .failed(let p, _, _): p
        }
    }

    /// The canvas node the prompt was sent from, if any.
    public var canvasNodeId: String? {
        switch self {
        case .executionStart(_, let n), .progress(_, _, let n), .stepProgress(_, _, _, let n), .completed(_, let n), .failed(_, _, let n): n
        }
    }

    /// Parses a `{type, payload}` frame; nil for anything that isn't a `comfyui:*` event.
    public static func decode(_ data: Data) -> ComfyUIEvent? {
        struct Frame: Decodable {
            struct Payload: Decodable {
                let promptId: String
                let nodeId: String?
                let node: JSONValue?
                let value: Double?
                let max: Double?
                let error: JSONValue?
            }
            let type: String
            let payload: Payload?
        }
        guard let frame = try? JSONDecoder().decode(Frame.self, from: data), frame.type.hasPrefix("comfyui:"),
              let p = frame.payload else { return nil }
        switch frame.type {
        case "comfyui:execution_start": return .executionStart(promptId: p.promptId, nodeId: p.nodeId)
        case "comfyui:progress":
            let node: String? = switch p.node {
            case .string(let s): s
            case .number(let n): String(Int(n))
            default: nil
            }
            return .progress(promptId: p.promptId, node: node, nodeId: p.nodeId)
        case "comfyui:step_progress":
            return .stepProgress(promptId: p.promptId, value: p.value ?? 0, max: p.max ?? 0, nodeId: p.nodeId)
        case "comfyui:execution_complete": return .completed(promptId: p.promptId, nodeId: p.nodeId)
        case "comfyui:execution_error":
            let message: String = switch p.error {
            case .string(let s): s
            case .some(let v) where !v.isNull: (try? String(decoding: JSONEncoder().encode(v), as: UTF8.self)) ?? L("comfyUI.error.unknown")
            default: L("comfyUI.error.unknown")
            }
            return .failed(promptId: p.promptId, error: message, nodeId: p.nodeId)
        default: return nil
        }
    }
}

/// One prompt queued from this client, folded from `ComfyUIEvent`s.
public struct ComfyUIJob: Sendable, Hashable, Identifiable {
    public enum State: Sendable, Hashable { case queued, running, completed, failed(String) }
    public var promptId: String
    public var canvasNodeId: String?
    public var label: String
    public var state: State = .queued
    /// 0–1 within the current ComfyUI node (step progress), nil if unknown.
    public var fraction: Double?
    public var currentNode: String?
    public var importedAssetIds: [String] = []
    public var queuedAt: Date
    public var id: String { promptId }

    public init(promptId: String, canvasNodeId: String?, label: String, queuedAt: Date = Date()) {
        self.promptId = promptId; self.canvasNodeId = canvasNodeId; self.label = label; self.queuedAt = queuedAt
    }

    public var isFinished: Bool { if case .running = state { return false }; if case .queued = state { return false }; return true }

    public mutating func apply(_ event: ComfyUIEvent) {
        guard event.promptId == promptId else { return }
        switch event {
        case .executionStart: state = .running; fraction = nil
        case .progress(_, let node, _):
            if node == nil { state = .completed; fraction = 1 } else { state = .running; currentNode = node; fraction = nil }
        case .stepProgress(_, let value, let max, _):
            state = .running
            fraction = max > 0 ? min(value / max, 1) : nil
        case .completed: state = .completed; fraction = 1
        case .failed(_, let error, _): state = .failed(error)
        }
    }

    /// Fallback when events were missed: completion from `history/:promptId`.
    public mutating func apply(_ history: ComfyUIHistory) {
        if history.isError { state = .failed(L("comfyUI.error.reported")) }
        else if history.isComplete { state = .completed; fraction = 1 }
    }
}

public extension APIClient {
    func comfyUIStatus() async throws -> ComfyUIStatus { try await get("/api/comfyui/status") }

    /// Repoints the **server-wide** bridge (needs admin on the server; host allow-listed there).
    func connectComfyUI(url: String?) async throws -> ComfyUIStatus {
        struct Body: Encodable { let url: String? }
        let trimmed = url?.trimmingCharacters(in: .whitespaces)
        return try await post("/api/comfyui/connect", Body(url: trimmed?.isEmpty == false ? trimmed : nil))
    }

    func disconnectComfyUI() async throws -> ComfyUIStatus { try await post("/api/comfyui/disconnect") }

    func comfyUIWorkflows(workspaceId: String) async throws -> [ComfyUIWorkflow] {
        try await get("/api/comfyui/workflows", query: ["workspaceId": workspaceId])
    }

    /// Creates, or replaces when `id` is given.
    func saveComfyUIWorkflow(workspaceId: String, id: String? = nil, name: String, description: String = "",
                             workflow: [String: JSONValue]) async throws -> ComfyUIWorkflow {
        struct Body: Encodable {
            let id: String?; let workspaceId: String; let name: String; let description: String; let workflow: [String: JSONValue]
        }
        return try await post("/api/comfyui/workflows", Body(id: id, workspaceId: workspaceId, name: name,
                                                             description: String(description.prefix(1000)), workflow: workflow))
    }

    func deleteComfyUIWorkflow(_ id: String) async throws {
        let _: JSONValue = try await deleteReturning("/api/comfyui/workflows/\(id)")
    }

    /// Sends an image (absolute URL that ComfyUI can fetch) through a saved workflow, raw
    /// workflow JSON, or the server's default img2img template.
    func sendToComfyUI(imageURL: String, nodeId: String, workspaceId: String, workflowId: String? = nil,
                       workflowJSON: [String: JSONValue]? = nil) async throws -> ComfyUIQueued {
        struct Body: Encodable {
            let imageUrl: String; let nodeId: String; let workspaceId: String; let workflowId: String?; let workflowJson: [String: JSONValue]?
        }
        return try await post("/api/comfyui/send", Body(imageUrl: imageURL, nodeId: nodeId, workspaceId: workspaceId,
                                                        workflowId: workflowId, workflowJson: workflowJSON))
    }

    /// Queues raw workflow JSON (no image).
    func queueComfyUI(workflow: [String: JSONValue], workspaceId: String) async throws -> ComfyUIQueued {
        struct Body: Encodable { let workflow: [String: JSONValue]; let workspaceId: String }
        return try await post("/api/comfyui/queue", Body(workflow: workflow, workspaceId: workspaceId))
    }

    func comfyUIHistory(promptId: String) async throws -> ComfyUIHistory {
        try await get("/api/comfyui/history/\(promptId)")
    }

    /// Copies the prompt's output images into workspace assets (as `data:` URLs).
    func importComfyUI(promptId: String, workspaceId: String, projectId: String?) async throws -> ComfyUIImport {
        struct Body: Encodable { let workspaceId: String; let projectId: String? }
        return try await post("/api/comfyui/import/\(promptId)", Body(workspaceId: workspaceId, projectId: projectId))
    }
}

public extension JSONValue {
    /// Parses user-pasted workflow JSON; nil unless it is a JSON object.
    static func object(parsing text: String) -> [String: JSONValue]? {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)), case .object(let o) = value else { return nil }
        return o
    }
}
