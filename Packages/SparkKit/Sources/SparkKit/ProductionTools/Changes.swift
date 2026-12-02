import Foundation

// MARK: - Change propagation (§16)

public struct ChangeEvent: Decodable, Sendable, Identifiable, Hashable {
    public enum SourceType: String, Codable, Sendable, CaseIterable, Identifiable {
        case script, scene, character, location, prop, schedule
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .script: L("changeSource.script")
            case .scene: L("changeSource.scene")
            case .character: L("changeSource.character")
            case .location: L("changeSource.location")
            case .prop: L("changeSource.prop")
            case .schedule: L("changeSource.schedule")
            }
        }
    }
    public enum Status: String, Codable, Sendable, CaseIterable, Identifiable {
        case pending, reviewed, applied, dismissed
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .pending: L("changeStatus.pending")
            case .reviewed: L("changeStatus.reviewed")
            case .applied: L("changeStatus.applied")
            case .dismissed: L("changeStatus.dismissed")
            }
        }
    }
    public struct Affected: Decodable, Sendable, Hashable {
        public var type: String
        public var id: String?
        public var name: String
    }

    public var id: String
    public var projectId: String
    public var sourceType: SourceType
    public var sourceId: String
    /// created | updated | deleted
    public var changeType: String
    public var changeSummary: String
    public var affectedEntities: [Affected]?
    public var propagationStatus: Status
    public var createdAt: Date
    public var updatedAt: Date?

    public var affected: [Affected] { affectedEntities ?? [] }
}

public extension APIClient {
    /// Newest first.
    func changeEvents(projectId: String) async throws -> [ChangeEvent] {
        try await get("/api/projects/\(projectId)/changes")
    }

    /// **Paid (LLM)**: asks the model which characters, locations, props, scenes and shoot days
    /// a change affects. Every run appends new events (duplicates included).
    func propagateChange(projectId: String, sourceType: ChangeEvent.SourceType, sourceId: String,
                         description: String) async throws -> [ChangeEvent] {
        struct Body: Encodable { let sourceType: ChangeEvent.SourceType; let sourceId: String; let description: String }
        return try await post("/api/projects/\(projectId)/changes/propagate",
                              Body(sourceType: sourceType, sourceId: sourceId, description: description))
    }

    /// Marks the event handled. The server performs no downstream edit.
    func markChangeApplied(_ id: String) async throws -> ChangeEvent { try await post("/api/changes/\(id)/apply") }

    func dismissChange(_ id: String) async throws -> ChangeEvent { try await post("/api/changes/\(id)/dismiss") }
}
