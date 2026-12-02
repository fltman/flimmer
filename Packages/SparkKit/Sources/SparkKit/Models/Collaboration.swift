import Foundation

public struct CommentEntry: Codable, Sendable, Identifiable, Hashable {
    public struct Author: Codable, Sendable, Hashable {
        public var name: String
        public var email: String?
        public var avatarUrl: String?
    }
    public var id: String
    public var targetType: String
    public var targetId: String
    public var userId: String
    public var content: String
    public var pinX: Double?
    public var pinY: Double?
    public var parentId: String?
    public var resolved: Bool
    public var createdAt: Date
    public var user: Author?
}

/// Top-level comments with their replies, newest thread first, replies oldest first.
public struct CommentThread: Identifiable, Sendable, Hashable {
    public var root: CommentEntry
    public var replies: [CommentEntry]
    public var id: String { root.id }

    public static func build(_ comments: [CommentEntry]) -> [CommentThread] {
        let replies = Dictionary(grouping: comments.filter { $0.parentId != nil }, by: { $0.parentId! })
        return comments.filter { $0.parentId == nil }
            .sorted { $0.createdAt > $1.createdAt }
            .map { CommentThread(root: $0, replies: (replies[$0.id] ?? []).sorted { $0.createdAt < $1.createdAt }) }
    }
}

public struct PresenceUser: Codable, Sendable, Identifiable, Hashable {
    public var userId: String
    public var userName: String
    public var userAvatar: String?
    public var status: String
    public var currentPage: String?
    public var currentPageLabel: String?
    public var id: String { userId }
}

public extension APIClient {
    func comments(targetType: String, targetId: String) async throws -> [CommentEntry] {
        try await get("/api/comments", query: ["targetType": targetType, "targetId": targetId])
    }

    func addComment(targetType: String, targetId: String, content: String, parentId: String? = nil,
                    workspaceId: String?) async throws -> CommentEntry {
        struct Body: Encodable {
            let targetType: String; let targetId: String; let content: String
            let parentId: String?; let workspaceId: String?
        }
        return try await post("/api/comments", Body(targetType: targetType, targetId: targetId, content: content,
                                                    parentId: parentId, workspaceId: workspaceId))
    }

    func resolveComment(_ id: String) async throws {
        struct Empty: Encodable {}
        let _: JSONValue = try await post("/api/comments/\(id)/resolve", Empty())
    }

    func deleteComment(_ id: String) async throws { try await delete("/api/comments/\(id)") }

    @discardableResult
    func presenceHeartbeat(workspaceId: String, page: String, label: String?, userName: String?) async throws -> [PresenceUser] {
        struct Body: Encodable { let workspaceId: String; let currentPage: String; let currentPageLabel: String?; let userName: String? }
        return try await post("/api/presence/heartbeat", Body(workspaceId: workspaceId, currentPage: page,
                                                              currentPageLabel: label, userName: userName))
    }

    func presence(workspaceId: String) async throws -> [PresenceUser] {
        try await get("/api/workspaces/\(workspaceId)/presence")
    }
}
