import Foundation

// A WHOLE PROJECT IN THE TRASH (the arbetsyta's trash), as the app asks for it and says it.
//
// The server: `DELETE /api/projects/:id` puts the project in the trash and revokes its share
// links for good; `POST /api/projects/:id/restore` takes it out;
// `GET /api/projects/:id/delete-preview` says what goes with it;
// `GET /api/workspaces/:id/trash/projects` lists the trash. Only the project's owner and an
// administrator (or the owner) of the arbetsyta may do any of it.
//
// The agent API never puts a project in the trash and never restores one (`AgentOperations`
// has no such operation, and a test fails if one is added); `trash.list` lists them.

/// What goes to the trash with a project (the server's `contents`).
public struct ProjectTrashContents: Decodable, Sendable, Hashable {
    public var stories: Int
    public var scenes: Int
    public var shots: Int
    public var assets: Int
    /// Share links that have not run out. In the preview: the ones that will be revoked.
    public var shareLinks: Int
    public var members: Int

    public init(stories: Int = 0, scenes: Int = 0, shots: Int = 0, assets: Int = 0, shareLinks: Int = 0, members: Int = 0) {
        self.stories = stories; self.scenes = scenes; self.shots = shots
        self.assets = assets; self.shareLinks = shareLinks; self.members = members
    }

    /// "3 berättelser, 12 scener, 41 shots och 214 tillgångar"; every count is said, also 0,
    /// so that nobody has to wonder whether a number was left out.
    public var summary: String {
        Localization.list([ProjectTrash.stories(stories), ProjectTrash.scenes(scenes), ProjectTrash.shots(shots), ProjectTrash.assets(assets)])
    }
}

/// `GET /api/projects/:id/delete-preview`: what the question before the trash is built from.
public struct ProjectDeletePreview: Decodable, Sendable, Hashable {
    public struct Retention: Decodable, Sendable, Hashable {
        /// False: nothing empties the trash by itself.
        public var automaticEmptying: Bool
        public init(automaticEmptying: Bool = false) { self.automaticEmptying = automaticEmptying }
    }

    public var id: String
    public var name: String
    public var contents: ProjectTrashContents
    /// The share links that stop working, for good. Nil from a server from before the field
    /// (there the links came back with a restore; the question then says what is known).
    public var revokesShareLinks: Int?
    /// How long it stays in the trash, as the server states it; nil when it does not say.
    public var trash: Retention?

    public init(id: String, name: String, contents: ProjectTrashContents, revokesShareLinks: Int? = nil, trash: Retention? = nil) {
        self.id = id; self.name = name; self.contents = contents
        self.revokesShareLinks = revokesShareLinks; self.trash = trash
    }
}

/// A project in the arbetsyta's trash (`GET /api/workspaces/:id/trash/projects`, and the
/// answer of the delete, which also says how many share links it revoked).
public struct TrashedProject: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var workspaceId: String
    public var deletedAt: Date
    public var deletedById: String?
    public var deletedByName: String?
    public var contents: ProjectTrashContents
    /// Only in the answer of the delete.
    public var revokedShareLinks: Int?

    public init(id: String, name: String, workspaceId: String, deletedAt: Date, deletedById: String? = nil, deletedByName: String? = nil,
                contents: ProjectTrashContents = ProjectTrashContents(), revokedShareLinks: Int? = nil) {
        self.id = id; self.name = name; self.workspaceId = workspaceId; self.deletedAt = deletedAt
        self.deletedById = deletedById; self.deletedByName = deletedByName; self.contents = contents
        self.revokedShareLinks = revokedShareLinks
    }

    /// "Anna · 16 nov. 2026 21:04 · 3 berättelser, 12 scener, 41 shots och 214 tillgångar".
    public func detail(locale: Locale = Localization.locale, timeZone: TimeZone = .current) -> String {
        var format = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
        format.timeZone = timeZone
        let who = (deletedByName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(who.isEmpty ? L("projectTrash.deletedBy.unknown") : who) · \(deletedAt.formatted(format)) · \(contents.summary)"
    }
}

public extension APIClient {
    /// What goes with the project, counted now. Nothing is changed.
    func projectDeletePreview(_ projectId: String) async throws -> ProjectDeletePreview {
        try await get("/api/projects/\(projectId)/delete-preview")
    }

    /// Puts the project in the trash (and revokes its share links for good).
    @discardableResult
    func trashProject(_ projectId: String) async throws -> TrashedProject {
        try await deleteReturning("/api/projects/\(projectId)")
    }

    /// Takes the project out of the trash.
    func restoreProject(_ projectId: String) async throws {
        let _: JSONValue = try await post("/api/projects/\(projectId)/restore")
    }

    /// The arbetsyta's trash of projects: all of them for its administrator, else the caller's own.
    func trashedProjects(workspaceId: String) async throws -> [TrashedProject] {
        try await get("/api/workspaces/\(workspaceId)/trash/projects")
    }
}

/// Who is offered "Lägg i papperskorgen…" for a project, and what the question says.
public enum ProjectTrashQuestion {
    /// Only the project's owner and an administrator (or the owner) of the arbetsyta, as the
    /// server decides it; and only against a server that has the trash for projects
    /// (`ServerInfo.projectTrash`), because an older one answers 404 to the delete.
    public static func offered(projectRole: ProjectRole?, workspaceRole: WorkspaceRole?, serverHasProjectTrash: Bool) -> Bool {
        guard serverHasProjectTrash else { return false }
        return projectRole == .owner || workspaceRole == .owner || workspaceRole == .admin
    }

    public static func title(_ name: String) -> String { L("projectTrash.confirm.title", name) }
    public static var confirm: String { L("structureDelete.action.toTrash") }

    /// What goes with it.
    public static func contents(_ preview: ProjectDeletePreview) -> String {
        L("projectTrash.confirm.contents", preview.contents.summary)
    }

    /// How long it stays: nothing empties the trash by itself. Said only as the server states
    /// it; a server that does not say gets the sentence without the claim.
    public static func retention(_ preview: ProjectDeletePreview) -> String {
        guard let trash = preview.trash else { return L("projectTrash.back") }
        return trash.automaticEmptying ? L("projectTrash.back.automatic") : L("projectTrash.back.manual")
    }

    /// The share links: revoked, and NOT back after a restore. Nil when there are none.
    public static func shareLinks(_ preview: ProjectDeletePreview) -> String? {
        if let revoked = preview.revokesShareLinks {
            guard revoked > 0 else { return nil }
            return L("projectTrash.shareLinks.revoked", count: revoked)
        }
        // A server from before the links were revoked: say only what is true there.
        guard preview.contents.shareLinks > 0 else { return nil }
        let n = preview.contents.shareLinks
        return L("projectTrash.shareLinks.stop", count: n)
    }

    /// The trash sheet's footer.
    public static var trashFooter: String { L("projectTrash.footer") }
}
