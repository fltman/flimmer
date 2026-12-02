import Foundation

// MARK: - Asset versions (§13)

public struct AssetVersion: Decodable, Sendable, Identifiable, Hashable {
    public enum Status: String, Codable, Sendable {
        case active, promoted, archived
        public var title: String { switch self { case .active: L("assetVersion.status.active"); case .promoted: L("assetVersion.status.promoted"); case .archived: L("assetVersion.status.archived") } }
    }
    public var id: String
    public var assetId: String
    public var version: Int
    public var url: String
    public var thumbnailUrl: String?
    public var width: Double
    public var height: Double
    public var metadata: [String: JSONValue]?
    public var status: Status
    public var createdAt: Date
    public var createdBy: String?

    /// The name a linked app's save gave the version ("Glimmer", "Glimmer 2"), if any.
    public var savedName: String? { metadata?["name"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
}

public extension APIClient {
    /// Ascending by version number.
    func assetVersions(assetId: String) async throws -> [AssetVersion] {
        try await get("/api/assets/\(assetId)/versions")
    }

    /// Records a new version (`version = max + 1`). Nothing is copied: `url` is stored as given.
    func createAssetVersion(assetId: String, url: String, thumbnailUrl: String? = nil, width: Double, height: Double,
                            metadata: [String: JSONValue]? = nil) async throws -> AssetVersion {
        struct Body: Encodable {
            let url: String; let thumbnailUrl: String?; let width: Double; let height: Double; let metadata: [String: JSONValue]?
        }
        return try await post("/api/assets/\(assetId)/versions",
                              Body(url: url, thumbnailUrl: thumbnailUrl, width: max(width, 1), height: max(height, 1), metadata: metadata))
    }

    /// Marks a version as the main one (the previous one goes back to `active`).
    func promoteAssetVersion(assetId: String, versionId: String) async throws -> AssetVersion {
        try await post("/api/assets/\(assetId)/versions/\(versionId)/promote")
    }

    func archiveAssetVersion(assetId: String, versionId: String) async throws -> AssetVersion {
        try await post("/api/assets/\(assetId)/versions/\(versionId)/archive")
    }

    func deleteAssetVersion(assetId: String, versionId: String) async throws {
        try await delete("/api/assets/\(assetId)/versions/\(versionId)")
    }

    /// The real asset id behind a canvas node: `data["assetId"]` if set, otherwise looked up
    /// by the node's URL. (The web client wrongly uses the canvas node id.) Nil if the node
    /// has no URL or the server knows no asset for it.
    func assetId(for node: CanvasNode) async -> String? {
        if let id = node.data["assetId"]?.stringValue, !id.isEmpty { return id }
        guard let url = node.url, !url.hasPrefix("data:") else { return nil }
        return try? await lookupAsset(url: url).id
    }
}

public extension CanvasNode {
    /// The node showing `version` instead of its current image, keeping its width and
    /// rescaling the height to the version's aspect ratio. The previous URL is kept in
    /// `data["previousUrl"]` so the change is easy to inspect; undo works through CanvasModel.
    func showing(_ version: AssetVersion) -> CanvasNode {
        var node = self
        if let current = url { node.data["previousUrl"] = .string(current) }
        node.data["url"] = .string(version.url)
        if let thumb = version.thumbnailUrl { node.data["thumbnailUrl"] = .string(thumb) } else { node.data["thumbnailUrl"] = nil }
        node.data["assetVersion"] = .number(Double(version.version))
        if version.width > 0, version.height > 0, node.width > 0 {
            node.height = node.width * version.height / version.width
        }
        return node
    }
}
