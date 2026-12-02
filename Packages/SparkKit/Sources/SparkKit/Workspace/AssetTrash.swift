import Foundation

// MARK: - The asset trash on the server

/// One thing that uses an asset, from the server's `409 {"error":"asset_in_use","usedBy":[…]}`
/// (`server/src/services/asset-usage.ts`): what it is (`kind`) and its id, with where it is.
public struct AssetUse: Codable, Sendable, Hashable {
    public var kind: String
    public var id: String
    public var projectId: String?
    public var shotId: String?
    public var assetId: String?
    public var name: String?

    public init(kind: String, id: String, projectId: String? = nil, shotId: String? = nil, assetId: String? = nil, name: String? = nil) {
        self.kind = kind; self.id = id; self.projectId = projectId; self.shotId = shotId; self.assetId = assetId; self.name = name
    }

    /// The kind with its count ("2 noder på canvas"); a kind this version does not know is named as the server names it.
    static func counted(_ kind: String, _ n: Int) -> String {
        switch kind {
        case "canvasNode": L("assetUse.canvasNode", count: n)
        case "take": L("assetUse.take", count: n)
        case "shotReference": L("assetUse.shotReference", count: n)
        case "projectImage": L("assetUse.projectImage", count: n)
        case "shot": L("assetUse.shot", count: n)
        case "character": L("assetUse.character", count: n)
        case "location": L("assetUse.location", count: n)
        case "prop": L("assetUse.prop", count: n)
        case "entityState": L("assetUse.entityState", count: n)
        case "moodBoard": L("assetUse.moodBoard", count: n)
        case "sceneCostume": L("assetUse.sceneCostume", count: n)
        case "scoutReport": L("assetUse.scoutReport", count: n)
        case "radioPlay": L("assetUse.radioPlay", count: n)
        case "animatic": L("assetUse.animatic", count: n)
        case "assetVersion": L("assetUse.assetVersion", count: n)
        default: "\(n) \(kind)"
        }
    }
}

/// `DELETE /api/assets/:id` refused: something still uses the asset. There is no way to force
/// it; the uses have to go first.
public struct AssetInUseError: Error, LocalizedError, Sendable, Equatable {
    public var usedBy: [AssetUse]
    public init(usedBy: [AssetUse]) { self.usedBy = usedBy }

    /// "Används av: 2 noder på canvas, 1 take", the kinds in the order they first appear.
    public var summary: String {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for use in usedBy {
            if counts[use.kind] == nil { order.append(use.kind) }
            counts[use.kind, default: 0] += 1
        }
        let parts = order.map { AssetUse.counted($0, counts[$0] ?? 0) }
        return L("assetUse.list", parts.joined(separator: ", "))
    }

    public var errorDescription: String? { summary }

    /// The 409 body, or nil when `data` is another error.
    static func decode(_ data: Data) -> AssetInUseError? {
        struct Body: Decodable { let error: String; let usedBy: [AssetUse]? }
        guard let body = try? JSONDecoder().decode(Body.self, from: data), body.error == "asset_in_use" else { return nil }
        return AssetInUseError(usedBy: body.usedBy ?? [])
    }
}

/// What a trash or restore request did.
public enum AssetTrashOutcome: Sendable, Equatable {
    /// The asset is in the trash (trash) or out of it (restore), also when it already was.
    case done
    /// The server has no asset trash (one from before it): nothing happened.
    case unsupported
}

/// Putting an asset in the server's trash and taking it out again. `APIClient` does it; tests
/// use fakes.
public protocol AssetTrashing: Sendable {
    /// `DELETE /api/assets/:id`. Throws `AssetInUseError` while something uses the asset.
    func trashAsset(_ assetId: String) async throws -> AssetTrashOutcome
    /// `POST /api/assets/:id/restore`.
    func restoreAsset(_ assetId: String) async throws -> AssetTrashOutcome
}

/// A trashed asset (`GET /api/workspaces/:id/assets/trash`), for the browser's trash view.
public struct TrashedAsset: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var type: String
    public var url: String
    public var thumbnailUrl: String?
    public var filename: String?
    public var projectId: String?
    public var deletedAt: Date
    public var title: String { filename ?? L("asset.untitled") }
}

extension APIClient: AssetTrashing {
    /// A server from before the trash has no such route: its policy answers every unknown route
    /// with 404 `Not found`. The trash's own 404s name the asset.
    static func isMissingRoute(_ error: Error) -> Bool {
        if case APIError.server(404, let message, _) = error { return message == "Not found" } // i18n:ok the server's own English words, exactly
        return false
    }

    public func trashAsset(_ assetId: String) async throws -> AssetTrashOutcome {
        do {
            try await delete("/api/assets/\(assetId)")
            return .done
        } catch let error where Self.isMissingRoute(error) {
            return .unsupported
        } catch APIError.server(404, _, _) {
            return .done   // already in the trash (or gone)
        }
    }

    public func restoreAsset(_ assetId: String) async throws -> AssetTrashOutcome {
        do {
            let _: JSONValue = try await post("/api/assets/\(assetId)/restore")
            return .done
        } catch let error where Self.isMissingRoute(error) {
            return .unsupported
        } catch APIError.server(404, _, _) {
            return .done   // not in the trash: already restored
        }
    }

    /// The workspace's trash, most recently trashed first. Throws a 404 `Not found` on a server
    /// without the trash (`isMissingRoute`).
    public func trashedAssets(workspaceId: String) async throws -> [TrashedAsset] {
        try await get("/api/workspaces/\(workspaceId)/assets/trash")
    }
}
