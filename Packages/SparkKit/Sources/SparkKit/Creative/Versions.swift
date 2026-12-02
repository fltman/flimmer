import Foundation

// MARK: - Project snapshots

/// A saved copy of the whole project (structure, canvas, screenplays, production data).
public struct ProjectSnapshot: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var description: String?
    public var dataSize: Int
    public var tableRowCounts: [String: Int]?
    public var isAutomatic: Bool
    public var createdAt: Date
}

// MARK: - Script versions

public struct ScriptVersion: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var wordCount: Int?
    public var label: String?
    public var revisionColor: String?
    public var isRevision: Bool?
    public var createdAt: Date
}

public struct ScriptVersionContent: Decodable, Sendable {
    public var content: String
    public var screenplayJson: JSONValue?

    /// The version as editor blocks: from the TipTap JSON when present, else one action per line.
    public var blocks: [ScreenplayBlock] {
        if let json = screenplayJson, let blocks = ScreenplayJSON.blocks(from: json) { return blocks }
        return content.split(separator: "\n", omittingEmptySubsequences: true)
            .map { ScreenplayBlock(type: .action, text: String($0)) }
    }
}

/// Converts TipTap screenplay JSON (`{type:"doc", content:[{type, attrs, content:[{type:"text", text}]}]}`)
/// into the flat block list the native editor and bridge use.
public enum ScreenplayJSON {
    public static func blocks(from json: JSONValue) -> [ScreenplayBlock]? {
        guard case .array(let nodes)? = json["content"] else { return nil }
        return nodes.compactMap { node -> ScreenplayBlock? in
            guard let type = node["type"]?.stringValue else { return nil }
            let element = ScreenplayElement(rawValue: type) ?? .action
            var attrs: [String: JSONValue] = [:]
            if case .object(let a)? = node["attrs"] { attrs = a.filter { !$0.value.isNull } }
            return ScreenplayBlock(type: element, text: text(of: node), attrs: attrs, marks: marks(of: node))
        }
    }

    /// Bold/italic/underline marks of a block's text nodes (other marks, like comments, are skipped).
    static func marks(of node: JSONValue) -> [ScreenplayMark] {
        guard case .array(let children)? = node["content"] else { return [] }
        var out: [ScreenplayMark] = []
        var offset = 0
        for child in children {
            if child["type"]?.stringValue == "hardBreak" { offset += 1; continue }
            let length = (text(of: child) as NSString).length
            if case .array(let marks)? = child["marks"] {
                for mark in marks {
                    if let kind = mark["type"]?.stringValue.flatMap(ScreenplayMark.Kind.init(rawValue:)) {
                        out.append(ScreenplayMark(kind, from: offset, to: offset + length))
                    }
                }
            }
            offset += length
        }
        return out
    }

    static func text(of node: JSONValue) -> String {
        guard case .array(let children)? = node["content"] else { return node["text"]?.stringValue ?? "" }
        return children.map { child in
            child["type"]?.stringValue == "hardBreak" ? "\n" : text(of: child)
        }.joined()
    }
}

/// A line-based diff between two script versions (LCS, unlike the server's index-based diff).
public struct ScriptLineDiff: Sendable {
    public enum Kind: Sendable { case added, removed, unchanged }
    public struct Line: Sendable, Identifiable, Hashable {
        public var id: Int
        public var kind: Kind
        public var text: String
    }
    public var lines: [Line]
    public var added: Int { lines.filter { $0.kind == .added }.count }
    public var removed: Int { lines.filter { $0.kind == .removed }.count }

    public init(old: [String], new: [String]) {
        let diff = new.difference(from: old)
        var removals = Set<Int>(), insertions = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removals.insert(offset)
            case .insert(let offset, _, _): insertions.insert(offset)
            }
        }
        var out: [Line] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count, removals.contains(i) {
                out.append(Line(id: out.count, kind: .removed, text: old[i])); i += 1
            } else if j < new.count, insertions.contains(j) {
                out.append(Line(id: out.count, kind: .added, text: new[j])); j += 1
            } else if i < old.count, j < new.count {
                out.append(Line(id: out.count, kind: .unchanged, text: new[j])); i += 1; j += 1
            } else if i < old.count {
                out.append(Line(id: out.count, kind: .removed, text: old[i])); i += 1
            } else {
                out.append(Line(id: out.count, kind: .added, text: new[j])); j += 1
            }
        }
        lines = out
    }

    /// Screenplay blocks rendered as lines (character cues upper-cased like on the page).
    public static func lines(_ blocks: [ScreenplayBlock]) -> [String] {
        blocks.flatMap { b in
            b.text.split(separator: "\n", omittingEmptySubsequences: false).map {
                b.element == .character || b.element == .sceneHeading ? $0.uppercased() : String($0)
            }
        }
    }
}

// MARK: - Canvas versions (per scene)

public struct CanvasVersionMeta: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var createdAt: Date
    public var nodeCount: Int
    public var thumbnail: String?
}

public struct CanvasVersion: Decodable, Sendable {
    public var id: String
    public var name: String
    public var nodes: [CanvasNode]
}

// MARK: - API

public extension APIClient {
    func snapshots(projectId: String) async throws -> [ProjectSnapshot] {
        try await get("/api/projects/\(projectId)/snapshots")
    }

    func createSnapshot(projectId: String, name: String, description: String? = nil) async throws -> ProjectSnapshot {
        struct Body: Encodable { let name: String; let description: String? }
        return try await post("/api/projects/\(projectId)/snapshots", Body(name: name, description: description))
    }

    /// Restores the project. The server also pushes the restored canvas and screenplays into
    /// the live documents, so connected clients update by themselves.
    func restoreSnapshot(projectId: String, snapshotId: String) async throws {
        struct R: Decodable { let restored: Bool }
        let _: R = try await post("/api/projects/\(projectId)/snapshots/\(snapshotId)/restore")
    }

    func deleteSnapshot(projectId: String, snapshotId: String) async throws {
        try await delete("/api/projects/\(projectId)/snapshots/\(snapshotId)")
    }

    func autoSnapshotInterval(projectId: String) async throws -> Int {
        struct C: Decodable { let intervalMinutes: Int }
        let c: C = try await get("/api/projects/\(projectId)/snapshots/config")
        return c.intervalMinutes
    }

    func setAutoSnapshotInterval(projectId: String, minutes: Int) async throws {
        struct C: Codable { let intervalMinutes: Int }
        let _: C = try await put("/api/projects/\(projectId)/snapshots/config", C(intervalMinutes: minutes))
    }

    func scriptVersions(scriptId: String) async throws -> [ScriptVersion] {
        try await get("/api/scripts/\(scriptId)/versions")
    }

    @discardableResult
    func saveScriptVersion(scriptId: String, label: String?) async throws -> ScriptVersion {
        struct Body: Encodable { let label: String? }
        return try await post("/api/scripts/\(scriptId)/versions", Body(label: label))
    }

    /// Reads a version's content (no side effects on the server).
    func scriptVersionContent(scriptId: String, versionId: String) async throws -> ScriptVersionContent {
        try await post("/api/scripts/\(scriptId)/versions/\(versionId)/restore")
    }

    func canvasVersions(sceneId: String) async throws -> [CanvasVersionMeta] {
        try await get("/api/scenes/\(sceneId)/versions")
    }

    func canvasVersion(sceneId: String, versionId: String) async throws -> CanvasVersion {
        try await get("/api/scenes/\(sceneId)/versions/\(versionId)")
    }

    func saveCanvasVersion(sceneId: String, name: String?, nodes: [CanvasNode]) async throws {
        struct Body: Encodable { let name: String?; let nodes: [CanvasNode] }
        struct R: Decodable { let id: String }
        let _: R = try await post("/api/scenes/\(sceneId)/versions", Body(name: name, nodes: nodes))
    }

    func deleteCanvasVersion(sceneId: String, versionId: String) async throws {
        try await delete("/api/scenes/\(sceneId)/versions/\(versionId)")
    }
}
