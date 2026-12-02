import Foundation

// MARK: - Scene ↔ entity links

/// The linked library row (character, location or prop), only the fields the UI needs.
public struct LinkedEntity: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var description: String?
}

/// An entity state ("blodig skjorta", "natt") a link can pin.
public struct LinkedEntityState: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var label: String
    public var description: String?
}

public struct SceneCharacterLink: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var sceneId: String
    public var characterId: String
    public var entityStateId: String?
    public var costume: String?
    public var costumeAssetIds: [String]?
    public var makeup: String?
    public var notes: String?
    public var sortOrder: Int?
    /// Absent on PATCH responses of some routes; keep the old one then.
    public var character: LinkedEntity?
    public var entityState: LinkedEntityState?
}

public struct SceneLocationLink: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var sceneId: String
    public var locationId: String
    public var entityStateId: String?
    public var setDressing: String?
    public var notes: String?
    public var location: LinkedEntity?
    public var entityState: LinkedEntityState?
}

public struct ScenePropLink: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var sceneId: String
    public var propId: String
    public var entityStateId: String?
    public var quantity: Int?
    public var notes: String?
    public var prop: LinkedEntity?
    public var entityState: LinkedEntityState?
}

/// A character's scenes (`GET /characters/:id/appearances`).
public struct CharacterAppearance: Decodable, Sendable, Identifiable, Hashable {
    public struct SceneInfo: Decodable, Sendable, Hashable { public var id: String; public var name: String }
    public var id: String
    public var sceneId: String
    public var costume: String?
    public var makeup: String?
    public var notes: String?
    public var scene: SceneInfo?
    public var entityState: LinkedEntityState?
}

public struct SceneEntityCounts: Decodable, Sendable, Hashable {
    public var characters: Int
    public var locations: Int
    public var props: Int
}

/// Fields of a character link. A `nil` field is left unchanged on PATCH.
public struct SceneCharacterFields: Encodable, Sendable, Hashable {
    /// Double optional: `.some(nil)` clears the state, `nil` leaves it.
    public var entityStateId: String??
    public var costume: String?
    public var makeup: String?
    public var notes: String?
    public var sortOrder: Int?

    public init(entityStateId: String?? = nil, costume: String? = nil, makeup: String? = nil, notes: String? = nil, sortOrder: Int? = nil) {
        self.entityStateId = entityStateId
        self.costume = costume
        self.makeup = makeup
        self.notes = notes
        self.sortOrder = sortOrder
    }

    enum CodingKeys: String, CodingKey { case entityStateId, costume, makeup, notes, sortOrder }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let state = entityStateId { try c.encode(state, forKey: .entityStateId) }
        try c.encodeIfPresent(costume, forKey: .costume)
        try c.encodeIfPresent(makeup, forKey: .makeup)
        try c.encodeIfPresent(notes, forKey: .notes)
        try c.encodeIfPresent(sortOrder, forKey: .sortOrder)
    }
}

// MARK: - Continuity issues

public struct ContinuityIssue: Decodable, Sendable, Identifiable, Hashable {
    public enum Status: String, Codable, Sendable, CaseIterable, Identifiable {
        case open, resolved, dismissed
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .open: L("continuity.status.open")
            case .resolved: L("continuity.status.resolved")
            case .dismissed: L("continuity.status.dismissed")
            }
        }
    }

    public var id: String
    public var projectId: String
    /// costume, prop, location, timeline, custom.
    public var type: String
    /// error, warning, info.
    public var severity: String
    public var description: String
    public var sceneIds: [String]
    public var entityType: String?
    public var entityId: String?
    public var status: Status
    public var resolvedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, projectId, type, severity, description, sceneIds, entityType, entityId, status, resolvedAt, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        projectId = try c.decode(String.self, forKey: .projectId)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "custom"
        severity = try c.decodeIfPresent(String.self, forKey: .severity) ?? "warning"
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        // LLM-provided and unvalidated: keep only strings.
        sceneIds = ((try? c.decodeIfPresent([JSONValue].self, forKey: .sceneIds)) ?? nil)?.compactMap(\.stringValue) ?? []
        entityType = try c.decodeIfPresent(String.self, forKey: .entityType)
        entityId = try c.decodeIfPresent(String.self, forKey: .entityId)
        status = (try? c.decode(Status.self, forKey: .status)) ?? .open
        resolvedAt = try c.decodeIfPresent(Date.self, forKey: .resolvedAt)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }

    public var typeTitle: String {
        switch type {
        case "costume": L("continuity.type.costume")
        case "prop": L("continuity.type.prop")
        case "location": L("continuity.type.location")
        case "timeline": L("continuity.type.timeline")
        default: L("continuity.type.other")
        }
    }

    public var severityTitle: String {
        switch severity {
        case "error": L("continuity.severity.error")
        case "info": L("continuity.severity.info")
        default: L("continuity.severity.warning")
        }
    }
}

// MARK: - API

public extension APIClient {
    func sceneCharacters(sceneId: String) async throws -> [SceneCharacterLink] {
        try await get("/api/scenes/\(sceneId)/characters")
    }

    func linkCharacter(sceneId: String, characterId: String, fields: SceneCharacterFields = .init()) async throws -> SceneCharacterLink {
        struct Body: Encodable {
            let characterId: String
            let fields: SceneCharacterFields
            func encode(to encoder: Encoder) throws {
                enum K: String, CodingKey { case characterId }
                var c = encoder.container(keyedBy: K.self)
                try c.encode(characterId, forKey: .characterId)
                try fields.encode(to: encoder)
            }
        }
        return try await post("/api/scenes/\(sceneId)/characters", Body(characterId: characterId, fields: fields))
    }

    func updateSceneCharacter(_ id: String, fields: SceneCharacterFields) async throws -> SceneCharacterLink {
        try await patch("/api/scene-characters/\(id)", fields)
    }

    func unlinkSceneCharacter(_ id: String) async throws {
        try await delete("/api/scene-characters/\(id)")
    }

    func sceneLocations(sceneId: String) async throws -> [SceneLocationLink] {
        try await get("/api/scenes/\(sceneId)/locations")
    }

    func linkLocation(sceneId: String, locationId: String, entityStateId: String? = nil,
                      setDressing: String? = nil, notes: String? = nil) async throws -> SceneLocationLink {
        struct Body: Encodable { let locationId: String; let entityStateId: String?; let setDressing: String?; let notes: String? }
        return try await post("/api/scenes/\(sceneId)/locations", Body(locationId: locationId, entityStateId: entityStateId, setDressing: setDressing, notes: notes))
    }

    /// The response has no relations; merge into the old link.
    func updateSceneLocation(_ link: SceneLocationLink, entityStateId: String?? = nil, setDressing: String? = nil,
                             notes: String? = nil) async throws -> SceneLocationLink {
        var updated: SceneLocationLink = try await patch("/api/scene-locations/\(link.id)",
                                                         StateNotesBody(entityStateId: entityStateId, setDressing: setDressing, notes: notes))
        updated.location = updated.location ?? link.location
        if updated.entityStateId == link.entityStateId { updated.entityState = updated.entityState ?? link.entityState }
        return updated
    }

    func unlinkSceneLocation(_ id: String) async throws {
        try await delete("/api/scene-locations/\(id)")
    }

    func sceneProps(sceneId: String) async throws -> [ScenePropLink] {
        try await get("/api/scenes/\(sceneId)/props")
    }

    func linkProp(sceneId: String, propId: String, entityStateId: String? = nil, quantity: Int? = nil,
                  notes: String? = nil) async throws -> ScenePropLink {
        struct Body: Encodable { let propId: String; let entityStateId: String?; let quantity: Int?; let notes: String? }
        return try await post("/api/scenes/\(sceneId)/props", Body(propId: propId, entityStateId: entityStateId, quantity: quantity.map { max(1, $0) }, notes: notes))
    }

    /// The response has no relations; merge into the old link.
    func updateSceneProp(_ link: ScenePropLink, entityStateId: String?? = nil, quantity: Int? = nil,
                         notes: String? = nil) async throws -> ScenePropLink {
        var updated: ScenePropLink = try await patch("/api/scene-props/\(link.id)",
                                                     StateNotesBody(entityStateId: entityStateId, quantity: quantity.map { max(1, $0) }, notes: notes))
        updated.prop = updated.prop ?? link.prop
        if updated.entityStateId == link.entityStateId { updated.entityState = updated.entityState ?? link.entityState }
        return updated
    }

    func unlinkSceneProp(_ id: String) async throws {
        try await delete("/api/scene-props/\(id)")
    }

    func characterAppearances(characterId: String) async throws -> [CharacterAppearance] {
        try await get("/api/characters/\(characterId)/appearances")
    }

    func sceneEntityCounts(projectId: String) async throws -> [String: SceneEntityCounts] {
        try await get("/api/projects/\(projectId)/scene-entity-counts")
    }

    func continuityIssues(projectId: String) async throws -> [ContinuityIssue] {
        try await get("/api/projects/\(projectId)/continuity")
    }

    /// **Paid** (one LLM call). Returns only the newly inserted issues; old ones are never
    /// cleared, so repeated runs add duplicates.
    func runContinuityCheck(projectId: String) async throws -> [ContinuityIssue] {
        try await post("/api/projects/\(projectId)/continuity/check")
    }

    func setContinuityIssueStatus(_ id: String, _ status: ContinuityIssue.Status) async throws -> ContinuityIssue {
        struct Body: Encodable { let status: ContinuityIssue.Status }
        return try await patch("/api/continuity-issues/\(id)", Body(status: status))
    }
}

/// PATCH body for location/prop links (double-optional state so it can be cleared).
struct StateNotesBody: Encodable {
    var entityStateId: String??
    var setDressing: String?
    var quantity: Int?
    var notes: String?

    enum CodingKeys: String, CodingKey { case entityStateId, setDressing, quantity, notes }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let state = entityStateId { try c.encode(state, forKey: .entityStateId) }
        try c.encodeIfPresent(setDressing, forKey: .setDressing)
        try c.encodeIfPresent(quantity, forKey: .quantity)
        try c.encodeIfPresent(notes, forKey: .notes)
    }
}
