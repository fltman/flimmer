import Foundation

// MARK: - Inline comments

/// A comment on a passage of a script (`script_comments`). On the web the passage is a
/// highlight in the text whose mark carries the comment's id; `quotedText` is the passage as
/// it read when the comment was saved. Replies point at their root with `parentId`.
public struct ScriptComment: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var scriptId: String
    public var text: String
    public var quotedText: String
    public var author: String
    public var parentId: String?
    public var createdAt: Date

    /// Ids made by this app start with `native-`; the web's start with `comment-`. A native
    /// comment has no highlight in the text (the bridge cannot write marks).
    public var isNative: Bool { id.hasPrefix(ScriptComment.nativePrefix) }
    static let nativePrefix = "native-"

    public static func newId() -> String { nativePrefix + UUID().uuidString.lowercased() }
}

public struct ScriptCommentThread: Sendable, Identifiable, Hashable {
    public var root: ScriptComment
    public var replies: [ScriptComment]
    public var id: String { root.id }

    /// Roots oldest first with their replies oldest first; replies whose root is gone are dropped
    /// (the server deletes replies with their root, so that only happens mid-delete).
    public static func threads(from comments: [ScriptComment]) -> [ScriptCommentThread] {
        let replies = Dictionary(grouping: comments.filter { $0.parentId != nil }, by: { $0.parentId! })
        return comments.filter { $0.parentId == nil }
            .sorted { $0.createdAt < $1.createdAt }
            .map { ScriptCommentThread(root: $0, replies: (replies[$0.id] ?? []).sorted { $0.createdAt < $1.createdAt }) }
    }

    /// Where the commented passage is in the script now: the first place the quoted text
    /// occurs inside one block (block index and UTF-16 range in the block), or `nil` when the
    /// passage has been rewritten or spans blocks.
    public func location(in blocks: [ScreenplayBlock]) -> (block: Int, range: NSRange)? {
        ScriptCommentThread.locate(root.quotedText, in: blocks)
    }

    public static func locate(_ quoted: String, in blocks: [ScreenplayBlock]) -> (block: Int, range: NSRange)? {
        let needle = quoted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        for (i, block) in blocks.enumerated() {
            let r = (block.text as NSString).range(of: needle)
            if r.location != NSNotFound { return (i, r) }
        }
        // A passage across blocks: point at the block where it starts.
        if let firstLine = needle.components(separatedBy: "\n").first, firstLine != needle, !firstLine.isEmpty {
            for (i, block) in blocks.enumerated() where block.text.hasSuffix(firstLine) {
                let length = (firstLine as NSString).length
                return (i, NSRange(location: (block.text as NSString).length - length, length: length))
            }
        }
        return nil
    }
}

// MARK: - Scene sync

/// What syncing the script's scene headings to a story would do, or did.
public struct SceneSyncPreview: Decodable, Sendable, Hashable {
    public var toCreate: [String]
    public var toUpdate: [String]
    /// Scenes that came from the script but whose heading is gone: kept, moved last, unlinked.
    public var toUnlink: [String]
    /// Scenes never linked to the script: kept, moved after the script's scenes.
    public var toReorder: [String]

    public var isEmpty: Bool { toCreate.isEmpty && toUpdate.isEmpty && toUnlink.isEmpty && toReorder.isEmpty }
}

public struct SceneSyncResult: Decodable, Sendable, Hashable {
    public var created: Int
    public var updated: Int
    public var unlinked: Int
}

// MARK: - API

public extension APIClient {
    func scriptComments(scriptId: String) async throws -> [ScriptComment] {
        try await get("/api/scripts/\(scriptId)/comments")
    }

    /// Creates a comment or reply, or updates the text of one with the same id and author
    /// (ids are chosen by the client).
    @discardableResult
    func saveScriptComment(scriptId: String, id: String = ScriptComment.newId(), text: String, quotedText: String,
                           author: String, parentId: String? = nil) async throws -> ScriptComment {
        struct Body: Encodable { let id: String; let text: String; let quotedText: String; let author: String; let parentId: String? }
        return try await post("/api/scripts/\(scriptId)/comments",
                              Body(id: id, text: text, quotedText: quotedText, author: author, parentId: parentId))
    }

    /// Deletes a comment and its replies.
    func deleteScriptComment(scriptId: String, commentId: String) async throws {
        try await delete("/api/scripts/\(scriptId)/comments/\(commentId)")
    }

    /// Character and location names in the project library.
    func screenplayAutocomplete(projectId: String) async throws -> ScreenplayAutocompleteData {
        try await get("/api/projects/\(projectId)/screenplay/autocomplete")
    }

    /// What a sync would do. Nothing is changed.
    func previewSceneSync(projectId: String, headings: [SceneHeadingSync], storyId: String?) async throws -> SceneSyncPreview {
        try await post("/api/projects/\(projectId)/screenplay/sync-scenes", SceneSyncBody(sceneHeadings: headings, storyId: storyId, dryRun: true))
    }

    /// Creates a scene per new heading, updates and reorders the ones that match by name, and
    /// unlinks scenes whose heading is gone. Without a story the project's first is used
    /// (created as "Main Story" when there is none).
    func syncScenes(projectId: String, headings: [SceneHeadingSync], storyId: String?) async throws -> SceneSyncResult {
        try await post("/api/projects/\(projectId)/screenplay/sync-scenes", SceneSyncBody(sceneHeadings: headings, storyId: storyId, dryRun: false))
    }

    /// Ties a script to a story (`nil` clears it); the story clock and the script list use it.
    @discardableResult
    func assignScript(_ id: String, toStory storyId: String?) async throws -> Script {
        try await patch("/api/scripts/\(id)", AssignStoryBody(storyId: storyId))
    }
}

private struct SceneSyncBody: Encodable {
    let sceneHeadings: [SceneHeadingSync]
    let storyId: String?
    let dryRun: Bool
}

private struct AssignStoryBody: Encodable {
    let storyId: String?
    enum CodingKeys: String, CodingKey { case storyId }
    // `null` must be sent to clear the story; a missing key would leave it unchanged.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(storyId, forKey: .storyId)
    }
}
