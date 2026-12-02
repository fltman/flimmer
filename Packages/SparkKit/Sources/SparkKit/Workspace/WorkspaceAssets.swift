import Foundation

/// A row of the arbetsyta-wide asset list (`GET /workspaces/:id/assets`).
public struct WorkspaceAsset: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var type: String
    public var url: String
    public var thumbnailUrl: String?
    public var filename: String?
    public var width: Double?
    public var height: Double?
    public var mimeType: String?
    public var createdAt: Date
    public var metadata: [String: JSONValue]?
    public var projectId: String?
    public var projectName: String?
    public var createdByName: String?
    /// True when the server knows the original is not on its disk (`MediaAvailability`); nil
    /// from a server that does not say.
    public var fileMissing: Bool?
    public var thumbnailMissing: Bool?
    /// Nil when the file is there, or when the server did not say.
    public var availability: MediaAvailability? {
        MediaAvailability(fileMissing: fileMissing, thumbnailMissing: thumbnailMissing, thumbnailUrl: thumbnailUrl == url ? nil : thumbnailUrl)
    }

    public var prompt: String? { metadata?["prompt"]?.stringValue }
    public var aiDescription: String? { metadata?["aiDescription"]?.stringValue }
    public var model: String? { metadata?["model"]?.stringValue }
    public var title: String { filename ?? prompt ?? L("asset.untitled") }
    public var dimensions: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(Int(width)) × \(Int(height))"
    }
}

public struct WorkspaceAssetPage: Decodable, Sendable {
    public var data: [WorkspaceAsset]
    /// `createdAt` of the last row; pass it back as `cursor` for the next page.
    public var nextCursor: String?
    public var hasMore: Bool
}

public struct WorkspaceAssetQuery: Sendable, Equatable {
    public var text = ""
    /// nil = all types.
    public var type: String?
    /// nil = all projects.
    public var projectId: String?
    public init(text: String = "", type: String? = nil, projectId: String? = nil) {
        self.text = text; self.type = type; self.projectId = projectId
    }

    func items(cursor: String?, limit: Int) -> [String: String] {
        var q = ["limit": "\(limit)"]
        let t = text.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { q["q"] = t }
        if let type { q["type"] = type }
        if let projectId { q["projectId"] = projectId }
        if let cursor { q["cursor"] = cursor }
        return q
    }
}

/// The browser's list: pages are appended as the user scrolls, and a moved asset is patched
/// in place.
public struct WorkspaceAssetList: Sendable, Equatable {
    public private(set) var assets: [WorkspaceAsset] = []
    public private(set) var nextCursor: String?
    public private(set) var hasMore = false
    public init() {}

    /// Replaces the list (first page of a new query) or appends a further page, skipping
    /// rows already present (the server dedupes per page only).
    public mutating func apply(_ page: WorkspaceAssetPage, reset: Bool) {
        if reset { assets = [] }
        let known = Set(assets.map(\.id))
        assets += page.data.filter { !known.contains($0.id) }
        nextCursor = page.nextCursor
        hasMore = page.hasMore && page.nextCursor != nil
    }

    /// Takes an asset out of the list (it went to the trash).
    public mutating func trashed(_ assetId: String) {
        assets.removeAll { $0.id == assetId }
    }

    /// Reflects a move; when the list is filtered to another project the row leaves it.
    public mutating func moved(_ assetId: String, to project: (id: String, name: String)?, filter projectId: String?) {
        guard let i = assets.firstIndex(where: { $0.id == assetId }) else { return }
        if let projectId, projectId != project?.id { assets.remove(at: i); return }
        assets[i].projectId = project?.id
        assets[i].projectName = project?.name
    }
}

public extension APIClient {
    func workspaceAssets(workspaceId: String, _ query: WorkspaceAssetQuery, cursor: String? = nil,
                         limit: Int = 60) async throws -> WorkspaceAssetPage {
        try await getEnvelope("/api/workspaces/\(workspaceId)/assets", query: query.items(cursor: cursor, limit: limit))
    }

    /// Moves an asset to another project in the arbetsyta (nil detaches it from any project).
    func moveAsset(_ assetId: String, toProject projectId: String?) async throws {
        struct Body: Encodable { let projectId: String? }
        let _: JSONValue = try await patch("/api/assets/\(assetId)/project", Body(projectId: projectId))
    }
}
