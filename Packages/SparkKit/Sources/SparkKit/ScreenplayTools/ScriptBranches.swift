import Foundation

/// A named alternate draft of a script (`script_branches`). The list omits the content.
public struct ScriptBranch: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var parentBranchId: String?
    public var createdAt: Date
    public var updatedAt: Date
}

public struct ScriptBranchDetail: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var scriptId: String
    public var name: String
    public var content: String
    public var screenplayJson: JSONValue?
    public var parentBranchId: String?
    public var createdAt: Date
    public var updatedAt: Date

    /// Editor blocks: TipTap JSON when present, else the text parsed as Fountain.
    public var blocks: [ScreenplayBlock] {
        if let json = screenplayJson, let blocks = ScreenplayJSON.blocks(from: json), !blocks.isEmpty { return blocks }
        return ScreenplayText.blocks(fromFountain: content)
    }

    public var summary: ScriptBranch {
        ScriptBranch(id: id, name: name, parentBranchId: parentBranchId, createdAt: createdAt, updatedAt: updatedAt)
    }
}

/// A snippet put aside for later.
public struct ScriptStashItem: Decodable, Sendable, Identifiable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable, Identifiable {
        case scene, dialogue, action, note
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .scene: L("scriptBranch.stash.scene")
            case .dialogue: L("scriptBranch.stash.dialogue")
            case .action: L("scriptBranch.stash.action")
            case .note: L("scriptBranch.stash.note")
            }
        }
    }

    public var id: String
    public var scriptId: String
    public var text: String
    public var type: String
    public var sceneContext: String
    public var createdAt: Date

    public var kind: Kind { Kind(rawValue: type) ?? .note }

    /// Guesses the kind like the web StashPanel: a heading → scene, a cue + lines → dialogue.
    public static func detectKind(_ blocks: [ScreenplayBlock]) -> Kind {
        if blocks.contains(where: { $0.element == .sceneHeading }) { return .scene }
        if blocks.contains(where: { $0.element == .dialogue || $0.element == .character }) { return .dialogue }
        return blocks.isEmpty ? .note : .action
    }

    /// Client-chosen id (global PK on the server); unique enough to avoid the 500 on collision.
    public static func newId() -> String {
        "stash-\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8).lowercased())"
    }
}

/// `POST /scripts/:s/revisions` response.
public struct ScriptRevision: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var label: String
    public var revisionColor: String
    public var wordCount: Int?
    public var createdAt: Date
}

/// Production revision colors in the order the server assigns them.
public enum RevisionColor {
    public static let order = ["blue", "pink", "yellow", "green", "goldenrod", "salmon", "lavender", "buff"]

    public static func title(_ name: String) -> String {
        switch name {
        case "blue": L("scriptBranch.color.blue")
        case "pink": L("scriptBranch.color.pink")
        case "yellow": L("scriptBranch.color.yellow")
        case "green": L("scriptBranch.color.green")
        case "goldenrod": L("scriptBranch.color.goldenrod")
        case "salmon": L("scriptBranch.color.salmon")
        case "lavender": L("scriptBranch.color.lavender")
        case "buff": L("scriptBranch.color.buff")
        default: name
        }
    }

    /// sRGB components (0–1) used for the chips.
    public static func rgb(_ name: String) -> (Double, Double, Double) {
        switch name {
        case "blue": (0.55, 0.72, 0.95)
        case "pink": (0.96, 0.66, 0.78)
        case "yellow": (0.98, 0.9, 0.45)
        case "green": (0.6, 0.85, 0.6)
        case "goldenrod": (0.85, 0.65, 0.13)
        case "salmon": (0.98, 0.5, 0.45)
        case "lavender": (0.75, 0.68, 0.95)
        case "buff": (0.94, 0.86, 0.51)
        default: (0.7, 0.7, 0.7)
        }
    }
}

// MARK: - API (all free)

public extension APIClient {
    func scriptBranches(scriptId: String) async throws -> [ScriptBranch] {
        try await get("/api/scripts/\(scriptId)/branches")
    }

    /// Copies the script's **stored** content (flush the live editor first).
    func createScriptBranch(scriptId: String, name: String) async throws -> ScriptBranchDetail {
        struct Body: Encodable { let name: String }
        return try await post("/api/scripts/\(scriptId)/branches", Body(name: name))
    }

    func scriptBranch(scriptId: String, branchId: String) async throws -> ScriptBranchDetail {
        try await get("/api/scripts/\(scriptId)/branches/\(branchId)")
    }

    /// Saves blocks into the branch as TipTap JSON + text, so a later merge also refreshes the
    /// live editor document.
    func updateScriptBranch(scriptId: String, branchId: String, blocks: [ScreenplayBlock]) async throws -> ScriptBranchDetail {
        struct Body: Encodable { let content: String; let screenplayJson: JSONValue }
        do {
            return try await patch("/api/scripts/\(scriptId)/branches/\(branchId)",
                                   Body(content: ScreenplayJSON.textContent(of: blocks), screenplayJson: ScreenplayJSON.document(from: blocks)))
        } catch APIError.decoding {
            // The server answers `{data: undefined}` (i.e. `{}`) for an unknown branch.
            throw APIError.server(status: 404, message: L("scriptBranch.gone"))
        }
    }

    /// Snapshots main as a version ("Before merge: …"), then overwrites the script with the
    /// branch. With TipTap JSON on the branch the server also updates open editors.
    @discardableResult
    func mergeScriptBranch(scriptId: String, branchId: String) async throws -> String {
        struct R: Decodable { let merged: String }
        let r: R = try await post("/api/scripts/\(scriptId)/branches/\(branchId)/merge")
        return r.merged
    }

    func deleteScriptBranch(scriptId: String, branchId: String) async throws {
        try await delete("/api/scripts/\(scriptId)/branches/\(branchId)")
    }

    func scriptStash(scriptId: String) async throws -> [ScriptStashItem] {
        try await get("/api/scripts/\(scriptId)/stash")
    }

    func addToStash(scriptId: String, text: String, kind: ScriptStashItem.Kind, sceneContext: String,
                    id: String = ScriptStashItem.newId()) async throws -> ScriptStashItem {
        struct Body: Encodable { let id: String; let text: String; let type: String; let sceneContext: String }
        return try await post("/api/scripts/\(scriptId)/stash", Body(id: id, text: text, type: kind.rawValue, sceneContext: sceneContext))
    }

    func deleteStashItem(scriptId: String, itemId: String) async throws {
        try await delete("/api/scripts/\(scriptId)/stash/\(itemId)")
    }

    /// Production revision of the **stored** script with the next color in the cycle.
    func createScriptRevision(scriptId: String, label: String) async throws -> ScriptRevision {
        struct Body: Encodable { let label: String }
        return try await post("/api/scripts/\(scriptId)/revisions", Body(label: label))
    }
}
