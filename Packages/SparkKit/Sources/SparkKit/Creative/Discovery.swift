import Foundation

// MARK: - Search

public struct SearchHit: Decodable, Sendable, Identifiable, Hashable {
    public struct Creator: Decodable, Sendable, Hashable { public var id: String?; public var name: String }
    public var id: String
    public var name: String?
    public var url: String
    public var thumbnailUrl: String?
    public var type: String
    public var tags: [String]
    public var creator: Creator?
    public var createdAt: Date
    public var metadata: [String: JSONValue]?

    public var prompt: String? { metadata?["prompt"]?.stringValue }
}

public struct SearchPage: Decodable, Sendable {
    public struct Pagination: Decodable, Sendable { public var page: Int; public var total: Int; public var totalPages: Int }
    public var data: [SearchHit]
    public var pagination: Pagination
}

public struct TagCount: Decodable, Sendable, Identifiable, Hashable {
    public var name: String
    public var count: Int
    public var id: String { name }
}

public struct AssetSearchQuery: Sendable, Equatable {
    public var text = ""
    public var type: String?          // image | video | reference | 3d_model
    public var tags: [String] = []
    public var page = 1
    /// Inclusive day range (`dateFrom` / `dateTo`, yyyy-MM-dd in the server's reading).
    public var from: Date?
    public var to: Date?
    public init(text: String = "", type: String? = nil, tags: [String] = [], page: Int = 1,
                from: Date? = nil, to: Date? = nil) {
        self.text = text; self.type = type; self.tags = tags; self.page = page; self.from = from; self.to = to
    }

    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    var items: [String: String] {
        var q = ["page": "\(page)", "limit": "40"]
        let t = text.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { q["q"] = t }
        if let type { q["type"] = type }
        if !tags.isEmpty { q["tags"] = tags.joined(separator: ",") }
        if let from { q["dateFrom"] = Self.day(from) }
        if let to { q["dateTo"] = Self.day(to) }
        return q
    }
}

// MARK: - Notifications

public struct AppNotification: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var workspaceId: String?
    public var type: String
    public var title: String
    public var message: String?
    public var read: Bool
    public var createdAt: Date
    public var metadata: [String: JSONValue]?
    /// A web path the notification points at (`/project/<id>`), when the server set one.
    public var link: String?

    /// The project a notification leads to: from its link, or from `metadata.projectId`.
    public var linkedProjectId: String? {
        if let id = metadata?["projectId"]?.stringValue, !id.isEmpty { return id }
        return link.flatMap(ProjectLink.projectId(in:))
    }

    public var icon: String {
        switch type {
        case "comment": "bubble.left"
        case "mention": "at"
        case "generation_complete": "checkmark.seal"
        case "generation_failed": StatusKind.errorSymbol
        case "share": "person.badge.shield.checkmark"
        case "assignment": "person.crop.circle.badge.checkmark"
        default: "bell"
        }
    }
}

public struct NotificationPage: Decodable, Sendable {
    public var data: [AppNotification]
    public var unreadCount: Int
}

// MARK: - Team chat

public struct TeamChatMessage: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var projectId: String
    public var userId: String
    public var content: String
    public var isAlert: Bool
    public var createdAt: Date
    public var userName: String
    public var userAvatar: String?

    enum CodingKeys: String, CodingKey { case id, projectId, userId, content, isAlert, createdAt, userName, userAvatar, user }
    struct User: Decodable { let name: String?; let avatarUrl: String? }

    /// Accepts both the GET shape (flat `userName`) and the POST/WS shape (`user{}`).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        projectId = try c.decode(String.self, forKey: .projectId)
        userId = try c.decode(String.self, forKey: .userId)
        content = try c.decode(String.self, forKey: .content)
        isAlert = try c.decodeIfPresent(Bool.self, forKey: .isAlert) ?? false
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        let user = try c.decodeIfPresent(User.self, forKey: .user)
        userName = try c.decodeIfPresent(String.self, forKey: .userName) ?? user?.name ?? L("billing.unknownUser")
        userAvatar = try c.decodeIfPresent(String.self, forKey: .userAvatar) ?? user?.avatarUrl
    }
}

// MARK: - API

public extension APIClient {
    func searchAssets(workspaceId: String, _ query: AssetSearchQuery) async throws -> SearchPage {
        try await getEnvelope("/api/workspaces/\(workspaceId)/search", query: query.items)
    }

    func workspaceTags(workspaceId: String) async throws -> [TagCount] {
        struct R: Decodable { let tags: [TagCount] }
        let r: R = try await getEnvelope("/api/workspaces/\(workspaceId)/tags")
        return r.tags
    }

    /// Adds tags; returns all tags of the asset.
    func addTags(assetId: String, _ tags: [String]) async throws -> [String] {
        struct Body: Encodable { let tags: [String] }
        return try await post("/api/assets/\(assetId)/tags", Body(tags: tags))
    }

    func removeTag(assetId: String, _ tag: String) async throws -> [String] {
        let escaped = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? tag
        return try await deleteReturning("/api/assets/\(assetId)/tags/\(escaped)")
    }

    func notifications(workspaceId: String, unreadOnly: Bool = false) async throws -> NotificationPage {
        try await getEnvelope("/api/workspaces/\(workspaceId)/notifications",
                              query: ["limit": "50", "unreadOnly": unreadOnly ? "true" : "false"])
    }

    func markNotificationRead(_ id: String) async throws {
        let _: AppNotification = try await post("/api/notifications/\(id)/read")
    }

    func markAllNotificationsRead(workspaceId: String) async throws {
        struct Body: Encodable { let workspaceId: String }
        struct R: Decodable { let marked: Int }
        let _: R = try await post("/api/notifications/read-all", Body(workspaceId: workspaceId))
    }

    func deleteNotification(_ id: String) async throws {
        try await delete("/api/notifications/\(id)")
    }

    /// The newest `limit` messages, oldest first; `before` pages further back in time.
    func teamChat(projectId: String, limit: Int = 100, before: Date? = nil) async throws -> [TeamChatMessage] {
        var query = ["limit": "\(limit)"]
        if let before { query["before"] = before.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
        return try await get("/api/projects/\(projectId)/chat", query: query)
    }

    func sendTeamChat(projectId: String, content: String, isAlert: Bool = false) async throws -> TeamChatMessage {
        struct Body: Encodable { let content: String; let isAlert: Bool }
        return try await post("/api/projects/\(projectId)/chat", Body(content: content, isAlert: isAlert))
    }

    /// Storyboard PDF (A4 landscape) rendered by the server, with how many shots' pictures it
    /// left out (`SkippedMedia`).
    func storyboardPDF(projectId: String, title: String?, includeDialogue: Bool, includeShotDetails: Bool,
                       columns: Int, sceneIds: [String]?) async throws -> StoryboardPDFExport {
        struct Body: Encodable {
            let title: String?; let includeDialogue: Bool; let includeShotDetails: Bool; let columns: Int; let sceneIds: [String]?
        }
        let (data, response) = try await postForDataAnswering("/api/projects/\(projectId)/storyboard/pdf",
                                                              Body(title: title, includeDialogue: includeDialogue, includeShotDetails: includeShotDetails,
                                                                   columns: columns, sceneIds: sceneIds))
        return StoryboardPDFExport(data: data, skippedPictures: SkippedMedia.count(in: response))
    }
}
