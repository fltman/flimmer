import Foundation

// MARK: - Mood boards and style references

public struct MoodBoard: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var imageAssetIds: [String]
    public var visualDescription: String?
    public var editedDescription: String?
    public var analysisStatus: String
    public var createdAt: Date

    /// What generation uses: the user's edit if any, else the AI analysis.
    public var description: String? { editedDescription ?? visualDescription }
}

public struct MoodAnalysis: Decodable, Sendable {
    public var combinedDescription: String?
}

public struct StyleReference: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var moodBoardId: String?
    public var name: String
    public var promptFragment: String
    public var isActive: Bool
    public var createdAt: Date
}

// MARK: - Palettes

public struct PaletteColor: Decodable, Sendable, Hashable {
    public var hex: String
    public var percentage: Int?
    public var name: String?
}

public struct PaletteSuggestion: Decodable, Sendable, Hashable, Identifiable {
    public var name: String
    public var colors: [String]
    public var id: String { name }
}

public struct Palette: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var colors: [String]
    public var sceneId: String?
    public var type: String
    public var createdAt: Date
}

// MARK: - Reference pins (per shot)

public struct ReferencePin: Decodable, Sendable, Identifiable, Hashable {
    public struct Position: Decodable, Sendable, Hashable { public var column: Int; public var order: Int }
    public enum Kind: String, Codable, Sendable, CaseIterable { case image, url, note }
    public var id: String
    public var shotId: String
    public var type: Kind
    public var url: String?
    public var thumbnailUrl: String?
    public var title: String
    public var description: String?
    public var tags: [String]?
    public var color: String?
    public var position: Position
    public var createdAt: Date
}

// MARK: - API

public extension APIClient {
    func moodBoards(projectId: String) async throws -> [MoodBoard] {
        try await get("/api/projects/\(projectId)/mood-boards")
    }

    func createMoodBoard(projectId: String, name: String, imageAssetIds: [String]) async throws -> MoodBoard {
        struct Body: Encodable { let name: String; let imageAssetIds: [String] }
        return try await post("/api/projects/\(projectId)/mood-boards", Body(name: name, imageAssetIds: Array(imageAssetIds.prefix(4))))
    }

    func updateMoodBoard(_ id: String, name: String? = nil, imageAssetIds: [String]? = nil,
                         editedDescription: String? = nil) async throws -> MoodBoard {
        struct Body: Encodable { let name: String?; let imageAssetIds: [String]?; let editedDescription: String? }
        return try await patch("/api/mood-boards/\(id)", Body(name: name, imageAssetIds: imageAssetIds.map { Array($0.prefix(4)) },
                                                              editedDescription: editedDescription))
    }

    func deleteMoodBoard(_ id: String) async throws { try await delete("/api/mood-boards/\(id)") }

    /// **Paid**: a vision model describes the board's images.
    func analyzeMoodBoard(_ id: String) async throws -> MoodBoard {
        struct R: Decodable { let moodBoard: MoodBoard }
        let r: R = try await post("/api/mood-boards/\(id)/analyze")
        return r.moodBoard
    }

    func createStyleReference(fromMoodBoard id: String) async throws -> StyleReference {
        try await post("/api/mood-boards/\(id)/create-style-ref")
    }

    func styleReferences(projectId: String) async throws -> [StyleReference] {
        try await get("/api/projects/\(projectId)/style-references")
    }

    func updateStyleReference(_ id: String, name: String? = nil, promptFragment: String? = nil,
                              isActive: Bool? = nil) async throws -> StyleReference {
        struct Body: Encodable { let name: String?; let promptFragment: String?; let isActive: Bool? }
        return try await patch("/api/style-references/\(id)", Body(name: name, promptFragment: promptFragment, isActive: isActive))
    }

    func deleteStyleReference(_ id: String) async throws { try await delete("/api/style-references/\(id)") }

    /// Dominant colors (k-means on the server, free). `imageURL` may be relative (`/uploads/...`).
    func extractPalette(imageURL: String, colors: Int = 5) async throws -> [PaletteColor] {
        struct Body: Encodable { let imageUrl: String; let numColors: Int }
        struct R: Decodable { let colors: [PaletteColor] }
        let r: R = try await postEnvelope("/api/palette/extract", Body(imageUrl: imageURL, numColors: colors))
        return r.colors
    }

    func suggestPalettes(mood: String) async throws -> [PaletteSuggestion] {
        struct Body: Encodable { let mood: String }
        return try await post("/api/palette/suggest", Body(mood: mood))
    }

    func palettes(projectId: String) async throws -> [Palette] {
        try await get("/api/projects/\(projectId)/palettes")
    }

    func savePalette(projectId: String, name: String, colors: [String], type: String, sceneId: String? = nil) async throws -> Palette {
        struct Body: Encodable { let name: String; let colors: [String]; let type: String; let sceneId: String? }
        return try await post("/api/projects/\(projectId)/palette", Body(name: name, colors: Array(colors.prefix(10)), type: type, sceneId: sceneId))
    }

    func deletePalette(projectId: String, id: String) async throws {
        try await delete("/api/projects/\(projectId)/palette/\(id)")
    }

    func referencePins(shotId: String) async throws -> [ReferencePin] {
        try await get("/api/shots/\(shotId)/references")
    }

    /// `url` must be absolute for image/url pins (resolve `/uploads/...` against the server first).
    func addReferencePin(shotId: String, type: ReferencePin.Kind, title: String, url: String?, description: String?) async throws -> ReferencePin {
        struct Body: Encodable { let type: ReferencePin.Kind; let title: String; let url: String?; let description: String? }
        return try await post("/api/shots/\(shotId)/references", Body(type: type, title: title, url: url, description: description))
    }

    func deleteReferencePin(shotId: String, id: String) async throws {
        try await delete("/api/shots/\(shotId)/references/\(id)")
    }

    func reorderReferencePins(shotId: String, ids: [String]) async throws -> [ReferencePin] {
        struct Body: Encodable { let pinIds: [String] }
        return try await post("/api/shots/\(shotId)/references/reorder", Body(pinIds: ids))
    }
}

// MARK: - Editing pins, hand-made palettes, mood boards from a script

/// What `POST …/mood-boards/generate-from-script` gives back: an (image-less) board that
/// carries the tonality, plus image prompts to generate its pictures from.
public struct ScriptMoodBoard: Decodable, Sendable, Hashable {
    public var moodBoard: MoodBoard
    public var prompts: [String]
    public var tonality: String
    public var colorPalette: String
}

/// Hex colours as the palette endpoints want them: `#RRGGBB`, upper case.
public enum PaletteHex {
    public static func normalized(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if t.hasPrefix("#") { t.removeFirst() }
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        guard t.count == 6, t.allSatisfy(\.isHexDigit) else { return nil }
        return "#" + t
    }

    /// Splits "a, b c" into valid colours, dropping duplicates and anything that is not a hex colour.
    public static func list(from text: String) -> [String] {
        var seen: [String] = []
        for part in text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }) {
            if let hex = normalized(String(part)), !seen.contains(hex) { seen.append(hex) }
        }
        return seen
    }

    /// Tags typed as "natt, regn,  neon" → ["natt", "regn", "neon"].
    public static func tags(from text: String) -> [String] {
        var seen: [String] = []
        for part in text.split(separator: ",") {
            let t = part.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, !seen.contains(t) { seen.append(t) }
        }
        return seen
    }
}

public extension APIClient {
    /// Changes a reference pin. `nil` leaves a field as it is; send `""` to clear a description.
    /// Only non-nil fields are sent; `.clear` removes the description or the mood colour.
    func updateReferencePin(shotId: String, id: String, title: String? = nil, description: PatchField<String>? = nil,
                            tags: [String]? = nil, color: PatchField<String>? = nil, url: String? = nil) async throws -> ReferencePin {
        struct Body: Encodable {
            let title: String?; let description: PatchField<String>?; let tags: [String]?; let color: PatchField<String>?; let url: String?
        }
        return try await put("/api/shots/\(shotId)/references/\(id)",
                             Body(title: title, description: description, tags: tags, color: color, url: url))
    }

    /// **Paid**: the workspace's script model reads the screenplay (first 30 000 characters)
    /// and proposes a tonality and four image prompts. The board it creates has no images yet.
    func moodBoardFromScript(projectId: String, content: String, name: String?) async throws -> ScriptMoodBoard {
        struct Body: Encodable { let content: String; let boardName: String? }
        return try await post("/api/projects/\(projectId)/mood-boards/generate-from-script",
                              Body(content: String(content.prefix(100_000)), boardName: name))
    }

    /// Deletes every prompt in the user's history that is not a favourite.
    func clearUnfavoritedPrompts(workspaceId: String) async throws {
        try await delete("/api/workspaces/\(workspaceId)/prompt-history/unfavorited")
    }
}
