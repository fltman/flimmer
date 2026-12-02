import Foundation

/// A point cloud as produced by the server's PLY parser / image-to-3D pipeline.
public struct PointCloud: Decodable, Sendable {
    public struct Bounds: Decodable, Sendable { public var min: [Double]; public var max: [Double] }
    public var pointCount: Int
    /// Flat xyz.
    public var positions: [Float]
    /// Flat rgb, 0–1.
    public var colors: [Float]
    public var bounds: Bounds?

    public init(positions: [Float], colors: [Float], bounds: Bounds? = nil) {
        self.positions = positions
        self.colors = colors
        self.pointCount = positions.count / 3
        self.bounds = bounds
    }

    /// Centre and largest extent, for framing a camera.
    public var center: SIMD3<Float> {
        if let b = bounds, b.min.count == 3, b.max.count == 3 {
            return SIMD3(Float((b.min[0] + b.max[0]) / 2), Float((b.min[1] + b.max[1]) / 2), Float((b.min[2] + b.max[2]) / 2))
        }
        guard pointCount > 0 else { return .zero }
        var sum = SIMD3<Float>.zero
        for i in 0..<pointCount { sum += SIMD3(positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2]) }
        return sum / Float(pointCount)
    }

    public var extent: Float {
        if let b = bounds, b.min.count == 3, b.max.count == 3 {
            return Float(zip(b.max, b.min).map { $0 - $1 }.max() ?? 1)
        }
        return 10
    }
}

public struct World3DModel: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var workspaceId: String
    public var originalName: String
    public var url: String
    public var format: String
    public var fileSize: Int
    public var hasSceneData: Bool?
    public var pointCount: Int?
    public var createdAt: Date

    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(id) }
}

/// A model including its point cloud (`GET /api/world3d/models/:id`).
public struct World3DModelDetail: Decodable, Sendable {
    public var id: String
    public var originalName: String
    public var url: String
    public var format: String
    public var sceneData: PointCloud?
}

public struct World3DJob: Decodable, Sendable {
    public var jobId: String
    public var status: String
    public var progress: Int?
    public var sceneData: PointCloud?
    public var error: String?
}

public extension APIClient {
    static let world3dTypes: [String: String] = [
        "ply": "application/octet-stream", "usdz": "model/vnd.usdz+zip", "obj": "text/plain",
        "glb": "model/gltf-binary", "gltf": "model/gltf+json", "splat": "application/octet-stream",
    ]

    func world3dModels(workspaceId: String) async throws -> [World3DModel] {
        try await get("/api/world3d/models", query: ["workspaceId": workspaceId])
    }

    func world3dModel(_ id: String) async throws -> World3DModelDetail { try await get("/api/world3d/models/\(id)") }

    /// Uploads a model to the workspace's 3D library (`POST /api/world3d/upload`, never the
    /// asset upload, which takes pictures and video only). A glTF model that could not be
    /// shown afterwards is refused here, before anything is sent (`GLTFFile.checkUploadable`).
    func uploadWorld3D(_ file: URL, workspaceId: String) async throws -> World3DModelDetail {
        if GLTFFile.isModel(file.path) {
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            try GLTFFile.checkUploadable(file)
        }
        return try await uploadMultipart(path: "/api/world3d/upload", fileField: "file", files: [file],
                                  fields: ["workspaceId": workspaceId], allowedTypes: Self.world3dTypes)
    }

    /// Starts the server's image-to-point-cloud job (`imageUrls` must be absolute).
    func generateWorld3D(imageURL: String, workspaceId: String, projectId: String?) async throws -> String {
        struct Body: Encodable { let imageUrls: [String]; let workspaceId: String; let projectId: String? }
        struct Started: Decodable { let jobId: String }
        let s: Started = try await post("/api/world3d/generate", Body(imageUrls: [imageURL], workspaceId: workspaceId, projectId: projectId))
        return s.jobId
    }

    func world3dJob(_ jobId: String) async throws -> World3DJob { try await get("/api/world3d/status/\(jobId)") }

    /// Polls a generation job until it completes or fails (≤ 2 min).
    func waitForWorld3D(_ jobId: String, progress: @Sendable (Int) async -> Void = { _ in }) async throws -> PointCloud {
        for _ in 0..<240 {
            let job = try await world3dJob(jobId)
            await progress(job.progress ?? 0)
            switch job.status {
            case "completed":
                if let cloud = job.sceneData { return cloud }
                throw APIError.server(status: 500, message: L("world3D.noData"))
            case "failed":
                throw APIError.server(status: 500, message: job.error ?? L("world3D.failed"))
            case "canceled":
                throw World3DCanceled()
            default:
                try await Task.sleep(for: .milliseconds(500))
            }
        }
        throw APIError.server(status: 504, message: L("world3D.timedOut"))
    }
}

/// The 3D world's job was cancelled (`DELETE /api/jobs/:id`) before it was done.
public struct World3DCanceled: Error, Sendable {
    public init() {}
}

/// How Flimmer can show a 3D model: as the server's point cloud, by loading the file itself
/// into SceneKit (USD family and OBJ), through Flimmer's own glTF reader (`GLTFLoader`),
/// or not at all (splats).
public enum World3DViewing: Equatable, Sendable {
    case pointCloud
    case sceneFile
    case gltf
    case unsupported

    /// Formats SceneKit opens directly from a file.
    public static let sceneFormats: Set<String> = ["usdz", "usd", "usda", "usdc", "obj", "dae", "scn", "abc", "stl"]

    public static func of(format: String, hasSceneData: Bool?) -> World3DViewing {
        if hasSceneData == true { return .pointCloud }
        let ext = format.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if GLTFFile.extensions.contains(ext) { return .gltf }
        return sceneFormats.contains(ext) ? .sceneFile : .unsupported
    }
}

public extension APIClient {
    /// Downloads a model file to a temporary location with its own extension (SceneKit picks
    /// the importer from it). The caller removes the file.
    func downloadWorld3DFile(_ model: World3DModel) async throws -> URL {
        guard let remote = resolveMediaURL(model.url) else { throw APIError.transport(L("world3D.invalidModelAddress")) }
        let (data, response) = try await SecretSession.media.data(from: remote)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw APIError.server(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
        }
        let ext = model.format.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let file = FileManager.default.temporaryDirectory.appending(path: "world3d-\(UUID().uuidString).\(ext)")
        try data.write(to: file)
        return file
    }
}
