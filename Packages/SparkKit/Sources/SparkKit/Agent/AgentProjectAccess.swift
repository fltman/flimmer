import Foundation

/// What an agent is told when the user no longer reaches the open project (block 403→404).
///
/// The one place every error of an operation passes before it is answered (`refine`, from
/// `AgentController`'s perform, after the operation's own translation): a 404 for the project or
/// a thing in it may be the access, so `ProjectAccess` is asked (its probe, one at a time). Lost:
/// 404 `not_found` with `reason`
///  - `access_removed`: the event or the channel said the user was taken out of the project;
///  - `project_trashed`: the event said it went to the trash;
///  - `no_access_or_gone`: the server answers 404 for the project itself and does not say why;
/// and `projectId`, and `closed` once the window has closed. A thing that is gone from a project
/// that is still reached keeps its 404 as before, without a reason.
///
/// the agent API's check order holds: the schema (400), then what is missing (409 `noProject`, with `closed`),
/// then the price (402), and only then the operation, whose server 404 and this probe come last.
/// The policy answers before the route, so nothing paid reaches a provider.
public enum AgentProjectAccess {
    /// The 404 for a project the user no longer reaches.
    public static func lost(_ reason: ProjectAccess.Reason, projectId: String, closed: ProjectAccessLoss? = nil) -> AgentAPIError {
        let message: String
        switch reason {
        case .removed: message = "The user was removed from the open project and no longer has access to it. Stop working on it; do not retry or recreate it."
        case .trashed: message = "The open project was put in the trash. Stop working on it; do not retry or recreate it."
        case .unknown: message = "The server no longer gives the user this project: it is in the trash, or the user was removed from it. Stop working on it; do not retry or recreate it."
        }
        var error = AgentAPIError(.notFound, message, reason: reason.agentReason)
        error.fields["projectId"] = .string(projectId)
        if let closed { error.fields["closed"] = closed.agentJSON }
        return error
    }

    /// `noProject` (409 `not_available`, `requirement: openProject`), with `closed` while the
    /// notice of a project closed for its access is there.
    public static func noProject(closed: ProjectAccessLoss?) -> AgentAPIError {
        var error = AgentAPIError.noProject
        if let closed { error.fields["closed"] = closed.agentJSON }
        return error
    }

    /// Whether `error` is a 404 that may be the access (the server's, passed on by an operation).
    public static func mayBeAccess(_ error: Error) -> Bool {
        if let agent = error as? AgentAPIError {
            if agent.reason != nil, agent.code == .notFound, agent.fields["projectId"] != nil { return false } // ours already
            if agent.serverStatus == 404 { return true }
            if agent.serverStatus == 403, agent.serverCode == ServerErrorCode.notAMember.rawValue { return true }
            return agent.code == .notFound && agent.serverStatus == nil && agent.reason == nil
        }
        return ProjectAccess.classify(error) != .other
    }

    /// The error to answer: `error` itself, or the lost project's 404 when `access` (the open
    /// project's) is lost or its probe finds it so.
    @MainActor
    public static func refine(_ error: Error, access: ProjectAccess?, projectId: String?, closed: ProjectAccessLoss? = nil) async -> Error {
        guard let access, let projectId else { return error }
        if let reason = access.reason { return lost(reason, projectId: projectId, closed: closed) }
        guard mayBeAccess(error) else { return error }
        guard await access.report(.thingNotFound), let reason = access.reason else { return error }
        return lost(reason, projectId: projectId, closed: closed)
    }
}
