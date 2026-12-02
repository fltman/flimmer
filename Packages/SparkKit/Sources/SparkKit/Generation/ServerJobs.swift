import Foundation

/// A job as the server remembers it (`GET /api/projects/:id/jobs`): upscales and 3D builds
/// from its job table, plus running image/video generations. Only the caller's own jobs.
public struct ServerJob: Decodable, Sendable, Identifiable, Equatable {
    public var id: String
    /// `upscale`, `world3d`, `image` or `video`.
    public var kind: String
    public var status: String
    public var progress: Double?
    public var resultUrl: String?
    public var error: String?
    public var metadata: JSONValue?
    public var createdAt: Date

    public init(id: String, kind: String, status: String, progress: Double? = nil, resultUrl: String? = nil,
                error: String? = nil, metadata: JSONValue? = nil, createdAt: Date = .now) {
        self.id = id
        self.kind = kind
        self.status = status
        self.progress = progress
        self.resultUrl = resultUrl
        self.error = error
        self.metadata = metadata
        self.createdAt = createdAt
    }

    public var isRunning: Bool { status == "pending" || status == "processing" }
    /// Upscale: the canvas node the result replaces.
    public var nodeId: String? { metadata?["nodeId"]?.stringValue }
    /// Upscale: the image that was sent (absolute URL).
    public var sourceImageUrl: String? { metadata?["imageUrl"]?.stringValue }
    public var scale: Int? { metadata?["scale"]?.doubleValue.map { Int($0) } }
    public var prompt: String? { metadata?["prompt"]?.stringValue }
    public var requestedSize: (width: Double, height: Double)? {
        guard let w = metadata?["width"]?.doubleValue, let h = metadata?["height"]?.doubleValue, w > 0, h > 0 else { return nil }
        return (w, h)
    }
}

/// `GET /api/ai/upscale/:jobId/status`.
public struct UpscaleStatus: Decodable, Sendable {
    public struct Result: Decodable, Sendable {
        public var url: String
        public var width: Double?
        public var height: Double?
    }
    public var status: String
    public var progress: Double?
    public var result: Result?
    public var error: String?
}

public extension APIClient {
    /// The caller's running jobs in the project; `recentSeconds` adds jobs that finished
    /// within that time, so results that arrived while the app was away can be applied.
    func jobs(projectId: String, recentSeconds: Int = 0) async throws -> [ServerJob] {
        try await get("/api/projects/\(projectId)/jobs", query: recentSeconds > 0 ? ["recent": String(recentSeconds)] : [:])
    }

    func upscaleStatus(_ jobId: String, timeout: TimeInterval? = nil) async throws -> UpscaleStatus {
        try await get("/api/ai/upscale/\(jobId)/status", timeout: timeout)
    }

    /// Cancels the caller's own running job: a generation (its `generationId`), an upscale or a
    /// 3D world (its `jobId`). 409 `job_finished` when it has finished or is storing its result.
    func cancelJob(_ id: String) async throws -> JobCanceled {
        try await deleteAnswering("/api/jobs/\(id)")
    }
}

/// `DELETE /api/jobs/:id`: what the server did, and what is known of the cost.
public struct JobCanceled: Decodable, Sendable, Equatable {
    public var id: String
    public var kind: String
    public var status: String
    /// Something the provider may charge for had been sent.
    public var providerSent: Bool
    /// `removed`, `requested`, `too_late`, `not_found`, `failed` or `none`.
    public var providerCancel: String
    /// True unless it is known that nothing was charged.
    public var mayHaveBeenCharged: Bool

    public init(id: String, kind: String, status: String = "canceled", providerSent: Bool, providerCancel: String, mayHaveBeenCharged: Bool) {
        self.id = id
        self.kind = kind
        self.status = status
        self.providerSent = providerSent
        self.providerCancel = providerCancel
        self.mayHaveBeenCharged = mayHaveBeenCharged
    }
}
