import Foundation

// MARK: - Project templates (§10)

public struct ProjectTemplateSummary: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var description: String?
    public var category: String?
    /// Seconds.
    public var estimatedDuration: Double?
    public var storyCount: Int?
    public var sceneCount: Int?
    public var shotCount: Int?

    public var icon: String {
        switch category {
        case "commercial": "megaphone"
        case "music": "music.note"
        case "film", "narrative": "film"
        case "documentary": "video"
        case "animation": "sparkles"
        default: id == "blank" ? "doc" : "rectangle.stack"
        }
    }
}

public struct ProjectTemplate: Decodable, Sendable, Identifiable, Hashable {
    public struct TemplateShot: Decodable, Sendable, Hashable {
        public var description: String?
        public var shotType: String?
        public var cameraMovement: String?
        public var duration: Double?
    }
    public struct TemplateScene: Decodable, Sendable, Hashable {
        public var name: String
        public var description: String?
        public var shots: [TemplateShot]
    }
    public struct TemplateStory: Decodable, Sendable, Hashable {
        public var name: String
        public var scenes: [TemplateScene]
    }

    public var id: String
    public var name: String
    public var description: String?
    public var category: String?
    public var estimatedDuration: Double?
    public var stories: [TemplateStory]
}

public extension ProjectTemplate {
    /// The language template content is asked for in: the app's UI language (`Localization.language`).
    /// The server answers `?lang=sv` in Swedish and `en` (or no `lang`) in English; an older
    /// server ignores it and answers in English.
    static var contentLanguage: String { Localization.language }

    /// The new project's name: what was typed, else the template's (suggested) name.
    static func projectName(typed: String, suggested: String) -> String {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? suggested.trimmingCharacters(in: .whitespacesAndNewlines) : typed
    }
}

public extension APIClient {
    func projectTemplates(lang: String = ProjectTemplate.contentLanguage) async throws -> [ProjectTemplateSummary] {
        try await get("/api/templates", query: ["lang": lang])
    }

    func projectTemplate(_ id: String, lang: String = ProjectTemplate.contentLanguage) async throws -> ProjectTemplate {
        try await get("/api/templates/\(id)", query: ["lang": lang])
    }

    /// Creates a project with the template's stories, scenes and shots (the caller becomes owner),
    /// written in `lang`.
    func applyTemplate(_ id: String, workspaceId: String, projectName: String,
                       lang: String = ProjectTemplate.contentLanguage) async throws -> Project {
        struct Body: Encodable { let workspaceId: String; let projectName: String }
        return try await post("/api/templates/\(id)/apply", query: ["lang": lang],
                              Body(workspaceId: workspaceId, projectName: projectName))
    }
}
