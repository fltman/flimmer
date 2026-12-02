import Foundation

// WHO MAY CHANGE A WORKSPACE'S SETTINGS AND KEYS: ONE ANSWER, FROM ONE PLACE.
//
// The settings sheet decided it from the workspace as the server lists it (`role`, `ownerId`)
// and was right. The prompt bar and the paid questions decided it again from the settings
// answer's member list and the signed-in user's id, and when either was not there yet the
// answer fell to "no": a workspace's OWNER was told "Be arbetsytans ägare lägga till en nyckel"
// and got no button. Now everyone asks here, the workspace's own role comes first (it needs
// no user id), and "not known" is its own answer, never "no".

public enum WorkspaceAccess {
    /// Whether the user may change the workspace's settings and keys: its owner or an
    /// administrator. Nil when nothing says (no workspace answer, no role, no user id).
    public static func canManage(workspace: Workspace?, settings: WorkspaceSettings? = nil, userId: String?) -> Bool? {
        if let workspace {
            if workspace.role == .owner || workspace.role == .admin { return true }
            if let userId, workspace.ownerId == userId { return true }
            if workspace.role != nil { return false }
        }
        guard let settings, let userId else { return nil }
        if settings.ownerId == userId { return true }
        guard let role = settings.members?.first(where: { $0.userId == userId })?.role else { return nil }
        return role == WorkspaceRole.owner.rawValue || role == WorkspaceRole.admin.rawValue
    }
}

public extension WorkspaceAccess {
    /// Whether the user may CREATE things in the workspace (a project, from scratch or from a
    /// template): everyone but a reader (`viewer`), as the server's policy has it (`write` in
    /// a workspace: owner, admin, editor). An unknown role is not a "no": the server decides.
    static func canCreateProjects(role: WorkspaceRole?) -> Bool { role != .viewer }

    /// What the start page offers for a role: a reader of the workspace is not shown "Nytt
    /// projekt" (the server refuses it) and not the box about API keys (a reader cannot add a
    /// key and cannot generate). They are shown what they can do instead.
    struct StartOffer: Sendable, Equatable {
        public var newProject: Bool
        public var keyNotice: Bool
        /// The line that says what a reader can do here.
        public var readerNote: Bool
    }

    /// Whether the numbers PER PERSON (who generated how much, at what cost) are for this role:
    /// not for a reader. The server refuses `analytics/users` and `costs/per-user` for a
    /// `viewer` (403 `read_only`), so the app does not ask and shows no such section.
    static func seesPerPersonNumbers(role: WorkspaceRole?) -> Bool { role != .viewer }

    static func startOffer(role: WorkspaceRole?) -> StartOffer {
        let reader = !canCreateProjects(role: role)
        return StartOffer(newProject: !reader, keyNotice: !reader, readerNote: reader)
    }
}

public extension APIClient {
    /// The same answer for a workspace id, asked of the server: its list of the user's
    /// workspaces (what the settings sheet goes by), then the settings answer if given.
    func canManageWorkspace(_ workspaceId: String, settings: WorkspaceSettings? = nil, userId: String?) async -> Bool? {
        let workspace = (try? await workspaces())?.first { $0.id == workspaceId }
        return WorkspaceAccess.canManage(workspace: workspace, settings: settings, userId: userId)
    }
}
