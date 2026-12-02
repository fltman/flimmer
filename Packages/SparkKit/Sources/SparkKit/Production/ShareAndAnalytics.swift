import Foundation

// MARK: - Sharing

public struct ClientShareLink: Decodable, Sendable {
    public var token: String
    /// Web-app route ("/shared/<token>"); prefix with the web app's origin, not the API.
    public var url: String
    public var expiresAt: Date?
    public var hasPassword: Bool
}

public struct ClientFeedback: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var shareToken: String
    public var shotId: String?
    public var authorName: String
    public var content: String
    public var createdAt: Date
}

// MARK: - Analytics

public struct AnalyticsOverview: Decodable, Sendable {
    public var totalAssets: Int
    public var totalGenerations: Int
    /// The sum of the KNOWN costs: a generation without a known price is not in it.
    public var totalCost: Double
    public var generationsThisWeek: Int
    /// Completed generations whose cost is not known (not in `totalCost`, not counted as 0).
    /// Nil from a server from before the field.
    public var unpricedGenerations: Int? = nil
    /// `atMost`: `totalCost` holds costs that are Flimmer's upper bound (a price per megapixel
    /// whose cost fal did not state): it is at most that. Nil: every cost in it is as logged.
    public var costBound: PriceBound? = nil

    /// "12,34 US$" and, when some generations have no known price, how many: never one number
    /// that looks like the whole cost.
    public static func costText(known: String, unpriced: Int?) -> String {
        guard let unpriced, unpriced > 0 else { return known }
        return L("analytics.cost.unpriced", count: unpriced, known)
    }
}

public struct ModelUsage: Decodable, Sendable, Identifiable, Hashable {
    public var model: String
    public var count: Int
    public var totalCost: Double
    /// `atMost`: `totalCost` holds a cost that is Flimmer's upper bound.
    public var costBound: PriceBound? = nil
    public var id: String { model }
}

public struct UserUsage: Decodable, Sendable, Identifiable, Hashable {
    public var userId: String
    public var name: String?
    /// Nil unless the reader is an administrator of the workspace (or it is their own row).
    public var email: String?
    public var count: Int
    public var totalCost: Double
    /// `atMost`: `totalCost` holds a cost that is Flimmer's upper bound.
    public var costBound: PriceBound? = nil
    public var id: String { userId }
}

/// A logged cost, or a sum of them, that may be Flimmer's upper bound (the server's `costBound:
/// "atMost"`: an image priced per megapixel whose cost fal did not state): "högst 0,52 US$".
public enum LoggedCost {
    /// `amount` as it is, or "högst …" / "at most …" when `bound` is `atMost`.
    public static func text(_ amount: String, bound: PriceBound?) -> String {
        bound == .atMost ? L("cost.logged.atMost", amount) : amount
    }
    /// What "högst" means beside a logged cost, for a note under a view that shows one.
    public static var atMostNote: String { L("cost.logged.atMost.note") }
    /// `atMost` when any of `bounds` is.
    public static func bound(_ bounds: [PriceBound?]) -> PriceBound? { bounds.contains(.atMost) ? .atMost : nil }
}

public struct ActivityEntry: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var action: String
    public var targetType: String?
    public var createdAt: Date
    public var userName: String
    public var metadata: [String: JSONValue]?
}

public struct ActivityPage: Decodable, Sendable {
    public struct Pagination: Decodable, Sendable { public var page: Int; public var totalPages: Int; public var total: Int }
    public var data: [ActivityEntry]
    public var pagination: Pagination
}

public extension APIClient {
    func createShareLink(projectId: String, expiresInDays: Int?, password: String?) async throws -> ClientShareLink {
        struct Body: Encodable { let projectId: String; let expiresInDays: Int?; let password: String? }
        return try await post("/api/share", Body(projectId: projectId, expiresInDays: expiresInDays,
                                                 password: password?.isEmpty == true ? nil : password))
    }

    func clientFeedback(projectId: String) async throws -> [ClientFeedback] {
        try await get("/api/projects/\(projectId)/feedback")
    }

    func analyticsOverview(workspaceId: String) async throws -> AnalyticsOverview {
        try await get("/api/workspaces/\(workspaceId)/analytics/overview")
    }

    func modelUsage(workspaceId: String) async throws -> [ModelUsage] {
        try await get("/api/workspaces/\(workspaceId)/analytics/models")
    }

    func userUsage(workspaceId: String) async throws -> [UserUsage] {
        try await get("/api/workspaces/\(workspaceId)/analytics/users")
    }

    /// Activity log page; pagination sits next to `data`, so this is decoded without unwrapping.
    /// `action` filters on the exact action name (the web offers create, update, delete, upload, generate).
    func activity(workspaceId: String, page: Int = 1, limit: Int = 30, action: String? = nil) async throws -> ActivityPage {
        var query = ["page": "\(page)", "limit": "\(limit)"]
        if let action, !action.isEmpty { query["action"] = action }
        return try await getEnvelope("/api/workspaces/\(workspaceId)/activity", query: query)
    }
}
