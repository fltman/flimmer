import Foundation

// MARK: - AI shot suggestions (§14)

public struct ShotSuggestion: Codable, Sendable, Identifiable, Hashable {
    public enum Severity: String, Codable, Sendable, CaseIterable, Comparable {
        case high, medium, low
        public var title: String { switch self { case .high: L("suggestionSeverity.high"); case .medium: L("suggestionSeverity.medium"); case .low: L("suggestionSeverity.low") } }
        private var rank: Int { switch self { case .high: 0; case .medium: 1; case .low: 2 } }
        public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
    }

    /// `'sug-1'`, … (not stable between analyses).
    public var id: String
    /// missing_shot | transition | coverage_gap | pacing | continuity
    public var type: String
    public var severity: Severity
    public var title: String
    public var description: String
    public var sceneId: String?
    public var afterShotId: String?
    public var suggestedShotType: String?
    public var suggestedCameraMovement: String?
    public var suggestedDescription: String?

    public init(id: String, type: String, severity: Severity, title: String, description: String, sceneId: String? = nil,
                afterShotId: String? = nil, suggestedShotType: String? = nil, suggestedCameraMovement: String? = nil,
                suggestedDescription: String? = nil) {
        self.id = id; self.type = type; self.severity = severity; self.title = title; self.description = description
        self.sceneId = sceneId; self.afterShotId = afterShotId; self.suggestedShotType = suggestedShotType
        self.suggestedCameraMovement = suggestedCameraMovement; self.suggestedDescription = suggestedDescription
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "missing_shot"
        // The LLM sometimes invents severities; treat unknown ones as medium.
        severity = (try? c.decodeIfPresent(Severity.self, forKey: .severity)) ?? .medium
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        sceneId = try c.decodeIfPresent(String.self, forKey: .sceneId)
        afterShotId = try c.decodeIfPresent(String.self, forKey: .afterShotId)
        suggestedShotType = try c.decodeIfPresent(String.self, forKey: .suggestedShotType)
        suggestedCameraMovement = try c.decodeIfPresent(String.self, forKey: .suggestedCameraMovement)
        suggestedDescription = try c.decodeIfPresent(String.self, forKey: .suggestedDescription)
    }

    public var typeTitle: String {
        switch type {
        case "missing_shot": L("suggestionType.missingShot")
        case "transition": L("suggestionType.transition")
        case "coverage_gap": L("suggestionType.coverageGap")
        case "pacing": L("suggestionType.pacing")
        case "continuity": L("suggestionType.continuity")
        default: type
        }
    }

    public var icon: String {
        switch type {
        case "missing_shot": "plus.rectangle.on.rectangle"
        case "transition": "arrow.left.arrow.right"
        case "coverage_gap": "camera.metering.unknown"
        case "pacing": "metronome"
        case "continuity": "link"
        default: "lightbulb"
        }
    }

    /// Only suggestions with a scene can be turned into a shot.
    public var canApply: Bool { sceneId != nil }
}

public extension APIClient {
    /// **Paid (LLM)**: one call over the given scenes (all scenes if nil). Keep the results
    /// client-side. `clientRunId` (`PaidRunIds`) is sent only to a server that keeps
    /// the answer under it (`ServerRunFlags.suggestionRunIds`; an older one refuses the field):
    /// the same id again then gets the saved answer, and the model is not paid twice.
    func analyzeShotSuggestions(projectId: String, sceneIds: [String]? = nil, clientRunId: String? = nil) async throws -> [ShotSuggestion] {
        struct Body: Encodable { let sceneIds: [String]?; let clientRunId: String? }
        var runId: String?
        if let clientRunId, await serverKeepsSuggestionRuns() { runId = clientRunId }
        return try await post("/api/projects/\(projectId)/suggestions/analyze", Body(sceneIds: sceneIds, clientRunId: runId))
    }

    /// Inserts the suggested shot after `afterShotId` (or at the end of the scene). Free.
    func applyShotSuggestion(projectId: String, _ suggestion: ShotSuggestion) async throws -> Shot {
        struct Body: Encodable { let suggestion: ShotSuggestion }
        return try await post("/api/projects/\(projectId)/suggestions/apply", Body(suggestion: suggestion))
    }
}
