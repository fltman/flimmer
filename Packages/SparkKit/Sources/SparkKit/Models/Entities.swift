import Foundation

public struct User: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var email: String
    public var name: String
    public var avatarUrl: String?
}

struct AuthResponse: Decodable {
    let user: User
    let tokens: AuthTokens
}

public enum WorkspaceRole: String, Codable, Sendable {
    case owner, admin, editor, viewer
}

public struct Workspace: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var slug: String
    public var ownerId: String
    public var role: WorkspaceRole?
}

public enum ProjectRole: String, Codable, Sendable {
    case owner, editor, viewer

    public var canEdit: Bool { self != .viewer }
}

public struct Project: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var workspaceId: String
    public var name: String
    public var description: String?
    public var thumbnailUrl: String?
    public var createdById: String
    public var createdAt: Date
    public var updatedAt: Date
    public var myRole: ProjectRole?
    /// The project's format (`ProjectFormat`): the frame rate as an exact rational and the
    /// frame size. Absent on servers from before the setting (24 fps, 1920×1080).
    public var fpsNum: Int? = nil
    public var fpsDen: Int? = nil
    public var frameWidth: Int? = nil
    public var frameHeight: Int? = nil
    /// How many of the project's originals the server no longer has on its disk
    /// (`MissingMediaText`). Nil from a server that does not say.
    public var missingMediaCount: Int? = nil
}

public struct ProjectScene: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var storyId: String
    public var name: String
    public var description: String?
    public var sortOrder: Int
    /// Tie-breaker for scenes that share a `sortOrder` (new scenes all get 0 on some servers).
    public var createdAt: Date? = nil

    // `yjsDocument` (potentially large base64) is intentionally not decoded.
}

public struct Story: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var projectId: String
    public var name: String
    public var description: String?
    public var sortOrder: Int
    public var scenes: [ProjectScene]?

    /// Scenes in their real order: `sortOrder`, ties in creation order (falling back to the
    /// order the server sent them) – never alphabetical.
    public var sortedScenes: [ProjectScene] {
        (scenes ?? []).enumerated().sorted { a, b in
            if a.element.sortOrder != b.element.sortOrder { return a.element.sortOrder < b.element.sortOrder }
            if let x = a.element.createdAt, let y = b.element.createdAt, x != y { return x < y }
            return a.offset < b.offset
        }.map(\.element)
    }
}

/// `GET /api/projects/:id` — the project with its stories and scenes.
public struct ProjectDetail: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var workspaceId: String
    public var name: String
    public var description: String?
    public var myRole: ProjectRole?
    public var stories: [Story]
    /// See `Project`: the format as the server stores it.
    public var fpsNum: Int? = nil
    public var fpsDen: Int? = nil
    public var frameWidth: Int? = nil
    public var frameHeight: Int? = nil

    /// Stories by `sortOrder`; ties keep the order the server sent them (creation order).
    public var sortedStories: [Story] {
        stories.enumerated().sorted { a, b in
            a.element.sortOrder != b.element.sortOrder ? a.element.sortOrder < b.element.sortOrder : a.offset < b.offset
        }.map(\.element)
    }
}

// MARK: Endpoints

public extension APIClient {
    func me() async throws -> User { try await get("/api/auth/me") }

    func workspaces() async throws -> [Workspace] { try await get("/api/workspaces") }

    /// The projects of the workspace the caller is a member of. A server that says
    /// `workspaceScopedProjects` filters on the workspace itself; an older one answers with every
    /// workspace's projects, so the list is filtered here as well (the fallback, kept on purpose).
    func projects(in workspaceId: String) async throws -> [Project] {
        let listed: [Project] = try await get("/api/workspaces/\(workspaceId)/projects")
        if await scopesProjectsByWorkspace() { return listed }
        return listed.filter { $0.workspaceId == workspaceId }
    }

    /// The server lists a workspace's projects for that workspace only (`ServerInfo.workspaceScopedProjects`).
    /// Asked once per client; an answer that could not be read is asked again next time (and filtered meanwhile).
    func scopesProjectsByWorkspace() async -> Bool {
        if let known = workspaceScopedProjectsKnown { return known }
        guard let account = try? await account() else { return false }
        let known = account.server?.workspaceScopedProjects == true
        workspaceScopedProjectsKnown = known
        return known
    }

    func createProject(in workspaceId: String, name: String, description: String? = nil) async throws -> Project {
        struct Body: Encodable { let name: String; let description: String? }
        return try await post("/api/workspaces/\(workspaceId)/projects", Body(name: name, description: description))
    }

    func project(_ id: String) async throws -> ProjectDetail { try await get("/api/projects/\(id)") }

    func canvasNodes(projectId: String) async throws -> [CanvasNode] {
        try await get("/api/projects/\(projectId)/canvas")
    }

    /// Incremental save (`PATCH`), which never deletes nodes it isn't told about.
    func saveCanvasChanges(projectId: String, upsert: [CanvasNode], remove: [String]) async throws {
        struct Body: Encodable { let upsert: [CanvasNode]; let remove: [String] }
        let _: JSONValue = try await patch("/api/projects/\(projectId)/canvas", Body(upsert: upsert, remove: remove))
    }
}
