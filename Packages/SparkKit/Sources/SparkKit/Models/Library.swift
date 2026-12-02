import Foundation

/// A character, location or prop from the project library.
public struct LibraryEntity: Codable, Sendable, Identifiable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case character, location, prop

        var path: String {
            switch self {
            case .character: "characters"
            case .location: "locations"
            case .prop: "props"
            }
        }
    }

    public struct State: Codable, Sendable, Identifiable, Hashable {
        public var id: String
        public var label: String
        public var description: String?
        public var referenceAssetIds: [String]
        public var sortOrder: Int?

        public init(id: String, label: String, description: String? = nil, referenceAssetIds: [String] = [],
                    sortOrder: Int? = nil) {
            self.id = id; self.label = label; self.description = description
            self.referenceAssetIds = referenceAssetIds; self.sortOrder = sortOrder
        }

        enum CodingKeys: String, CodingKey { case id, label, description, referenceAssetIds, sortOrder }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            label = try c.decode(String.self, forKey: .label)
            description = try c.decodeIfPresent(String.self, forKey: .description)
            referenceAssetIds = try c.decodeIfPresent([String].self, forKey: .referenceAssetIds) ?? []
            sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder)
        }
    }

    /// States in the server's order (`sortOrder`, then label).
    public var sortedStates: [State] {
        (states ?? []).sorted {
            ($0.sortOrder ?? 0, $0.label.lowercased()) < ($1.sortOrder ?? 0, $1.label.lowercased())
        }
    }

    public var id: String
    public var name: String
    public var description: String?
    public var referenceAssetIds: [String]
    public var states: [State]?
    /// Namn i manuset (`scriptName`): the name the screenplay uses for the entry, the cue
    /// ("COBRA" for Otávio "O Cobra" Valente) or a heading's location ("SUPPER CLUB – ROOFTOP").
    /// The screenplay's cast matches it before the name (`ScreenplayCast.NameIndex`). Nil when the
    /// entry has none, and always from a server before the field (`ServerInfo.libraryScriptName`).
    /// Not unique: two entries may share one, and then neither is picked.
    public var scriptName: String?
    /// Set client-side after decoding (the server returns each kind from its own endpoint).
    public var kind: Kind = .character

    enum CodingKeys: String, CodingKey { case id, name, description, referenceAssetIds, states, scriptName }

    public init(id: String, name: String, description: String? = nil, referenceAssetIds: [String] = [],
                states: [State]? = nil, scriptName: String? = nil, kind: Kind = .character) {
        self.id = id
        self.name = name
        self.description = description
        self.referenceAssetIds = referenceAssetIds
        self.states = states
        self.scriptName = scriptName
        self.kind = kind
    }

    /// The name in the screenplay when it has one (not empty after trimming).
    public var screenplayName: String? {
        let trimmed = scriptName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The longest name in the screenplay the server takes (videoproducer `lib/script-name.ts`).
    public static let scriptNameMaxLength = 200

    /// What is sent for a typed name in the screenplay: trimmed, every run of white space (a
    /// pasted line break or tab too) one space, since the server takes one line only. An empty
    /// result is `""`, which clears the field on the server (a nil would not be sent at all).
    public static func normalizedScriptName(_ typed: String) -> String {
        typed.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }
}

public extension APIClient {
    /// All characters, locations and props of a project.
    func library(projectId: String) async throws -> [LibraryEntity] {
        async let characters = entities(.character, projectId: projectId)
        async let locations = entities(.location, projectId: projectId)
        async let props = entities(.prop, projectId: projectId)
        return try await characters + locations + props
    }

    private func entities(_ kind: LibraryEntity.Kind, projectId: String) async throws -> [LibraryEntity] {
        let items: [LibraryEntity] = try await get("/api/projects/\(projectId)/\(kind.path)")
        return items.map { var e = $0; e.kind = kind; return e }
    }
}

public extension APIClient {
    /// `scriptName` is sent only to a server that knows the field (`serverKnowsLibraryScriptName`);
    /// an older one would refuse the whole request with 400 `unknown_field`. Nil or empty: none.
    func createEntity(_ kind: LibraryEntity.Kind, projectId: String, name: String, description: String?,
                      referenceAssetIds: [String], scriptName: String? = nil) async throws -> LibraryEntity {
        struct Body: Encodable { let name: String; let description: String?; let referenceAssetIds: [String]; let scriptName: String? }
        let typed = scriptName.map(LibraryEntity.normalizedScriptName) ?? ""
        var sent: String?
        if !typed.isEmpty, await serverKnowsLibraryScriptName() { sent = typed }
        var e: LibraryEntity = try await post("/api/projects/\(projectId)/\(kind.path)",
                                              Body(name: name, description: description, referenceAssetIds: referenceAssetIds,
                                                   scriptName: sent))
        e.kind = kind
        return e
    }

    /// Nil leaves a field as it is. `scriptName: ""` clears the name in the screenplay (the
    /// synthesized encoding leaves a nil out, so a clear must be the empty string); it is sent
    /// only to a server that knows the field and is otherwise left out of the request.
    func updateEntity(_ entity: LibraryEntity, name: String? = nil, description: String? = nil,
                      referenceAssetIds: [String]? = nil, scriptName: String? = nil) async throws -> LibraryEntity {
        struct Body: Encodable { let name: String?; let description: String?; let referenceAssetIds: [String]?; let scriptName: String? }
        var sent: String?
        if let scriptName, await serverKnowsLibraryScriptName() { sent = LibraryEntity.normalizedScriptName(scriptName) }
        var e: LibraryEntity = try await patch("/api/\(entity.kind.path)/\(entity.id)",
                                               Body(name: name, description: description, referenceAssetIds: referenceAssetIds,
                                                    scriptName: sent))
        e.kind = entity.kind
        e.states = e.states ?? entity.states
        return e
    }

    /// The server knows the library's name in the screenplay (`ServerInfo.libraryScriptName`). A
    /// yes is remembered for the client; a no is asked again next time, as `serverKeepsToolRuns`.
    func serverKnowsLibraryScriptName() async -> Bool {
        if libraryScriptNameKnown == true { return true }
        guard let account = try? await account() else { return false }
        let knows = account.server?.libraryScriptName == true
        if knows { libraryScriptNameKnown = true }
        return knows
    }

    func deleteEntity(_ entity: LibraryEntity) async throws {
        try await delete("/api/\(entity.kind.path)/\(entity.id)")
    }

    // MARK: States (a character's costume, a location by night, a damaged prop…)

    func createEntityState(for entity: LibraryEntity, label: String, description: String? = nil,
                           referenceAssetIds: [String] = []) async throws -> LibraryEntity.State {
        struct Body: Encodable { let label: String; let description: String?; let referenceAssetIds: [String] }
        return try await post("/api/\(entity.kind.path)/\(entity.id)/states",
                              Body(label: label, description: description, referenceAssetIds: referenceAssetIds))
    }

    func updateEntityState(_ id: String, label: String? = nil, description: String? = nil,
                           referenceAssetIds: [String]? = nil) async throws -> LibraryEntity.State {
        struct Body: Encodable { let label: String?; let description: String?; let referenceAssetIds: [String]? }
        return try await patch("/api/entity-states/\(id)",
                               Body(label: label, description: description, referenceAssetIds: referenceAssetIds))
    }

    func deleteEntityState(_ id: String) async throws { try await delete("/api/entity-states/\(id)") }

    /// Finds the asset row for a media URL (relative or absolute).
    func lookupAsset(url: String) async throws -> Asset {
        try await get("/api/assets/lookup", query: ["url": url])
    }
}
