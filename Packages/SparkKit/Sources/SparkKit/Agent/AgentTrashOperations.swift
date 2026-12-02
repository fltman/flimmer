import Foundation

/// Who is calling the agent API, for the operations that show it. Set around each request by
/// the app (`AgentController`) from the `X-Sibling` header; nil for a plain agent.
public enum AgentCaller {
    /// The sibling app's slug (`jammer`), exactly as its header said it.
    @TaskLocal public static var sibling: String?
    /// The file an upload's body was streamed to (`AgentHTTPRequest.bodyFile`), for this request only.
    @TaskLocal public static var bodyFile: URL?
}

/// `trash.list`, `stories.restore`, `scenes.restore` and `shots.restore` of the agent API: the
/// project's trash for stories, scenes and shots (`GET /api/projects/:id/trash`,
/// `POST /api/stories|scenes|shots/:id/restore`), with the server's refusals as the agent API's
/// errors. There is no operation that deletes a story or a scene: that is the user's to do.
public enum AgentTrashOperations {
    /// What `trash.list` answers: the server's lists as they are, and `projects`: the whole
    /// projects in the trash of the open project's arbetsyta (`workspaceId`), which this API
    /// only LISTS. It never puts a project there and never restores one.
    public static func list(projectId: String, workspaceId: String? = nil, api: APIClient) async throws -> JSONValue {
        do {
            let trash: JSONValue = try await api.get("/api/projects/\(projectId)/trash")
            return .object([
                "stories": trash["stories"] ?? .array([]),
                "scenes": trash["scenes"] ?? .array([]),
                "shots": trash["shots"] ?? .array([]),
                "projects": await trashedProjects(workspaceId: workspaceId, api: api),
            ])
        } catch {
            throw agentError(error, item: nil)
        }
    }

    /// The arbetsyta's projects in the trash that the user may see (their own; all of them for
    /// an administrator), newest first: `id`, `name`, `deletedAt`, `deletedByName` and what
    /// each holds. Empty when there are none, and against a server without that trash.
    static func trashedProjects(workspaceId: String?, api: APIClient) async -> JSONValue {
        guard let workspaceId, !workspaceId.isEmpty,
              let list: JSONValue = try? await api.get("/api/workspaces/\(workspaceId)/trash/projects"),
              case .array(let rows) = list else { return .array([]) }
        return .array(rows.map { row in
            .object(["id": row["id"] ?? .null, "name": row["name"] ?? .null, "deletedAt": row["deletedAt"] ?? .null,
                     "deletedByName": row["deletedByName"] ?? .null, "contents": row["contents"] ?? .object([:])])
        })
    }

    /// The trash item an operation names, or nil for another operation.
    public static func item(_ operation: String, id: String) -> ProjectStore.TrashItem? {
        switch operation {
        case "stories.restore": .story(id)
        case "scenes.restore": .scene(id)
        case "shots.restore": .shot(id)
        default: nil
        }
    }

    /// Restores `item` as one undo step in Flimmer and answers `{"restored": id, "kind": …}`.
    /// A request from a sibling app is shown as "Requested by …" like every other change a
    /// sibling asks for: by the agent API itself (`AgentAPI.performed`), not here.
    @MainActor
    public static func restore(_ item: ProjectStore.TrashItem, editor: StructureTrashEditor,
                               undoManager: UndoManager?) async throws -> JSONValue {
        let (kind, id) = parts(item)
        guard !id.isEmpty else { throw AgentAPIError(.badRequest, "id is required.") }
        do {
            try await editor.restore(item, undoManager: undoManager)
        } catch {
            throw agentError(error, item: item)
        }
        return .object(["restored": .string(id), "kind": .string(kind)])
    }

    /// The name the trash gives `item` (for the notice), when it is listed.
    public static func name(of item: ProjectStore.TrashItem, in trash: ProjectTrash) -> String? {
        switch item {
        case .story(let id): trash.stories.first { $0.id == id }?.name
        case .scene(let id): trash.scenes.first { $0.id == id }?.name
        case .shot(let id): trash.shots.first { $0.id == id }?.name
        }
    }

    static func parts(_ item: ProjectStore.TrashItem) -> (kind: String, id: String) {
        switch item {
        case .story(let id): ("story", id)
        case .scene(let id): ("scene", id)
        case .shot(let id): ("shot", id)
        }
    }

    /// The agent API's error for a refused restore (`item`) or trash listing (nil).
    public static func agentError(_ error: Error, item: ProjectStore.TrashItem?) -> AgentAPIError {
        if let error = error as? AgentAPIError { return error }
        let noTrash = "This Flimmer server has no trash for stories and scenes (it is older than this version of Flimmer). Ask the user to update the server."
        guard let item else {
            if APIClient.isMissingRoute(error) { return AgentAPIError(.notAvailable, noTrash) }
            if case APIError.unauthorized = error { return .notSignedIn }
            return AgentAPIError(.internal, "The server could not list the trash: \(AgentAPIError.serverWords(error))").carrying(error)
        }
        let (kind, id) = parts(item)
        switch error {
        case _ where APIClient.isMissingRoute(error):
            return AgentAPIError(.notAvailable, noTrash)
        case APIError.server(404, _, _):
            return AgentAPIError(.notFound, "No \(kind) with id \(id) in the trash of the open project.")
        case APIError.server(409, _, _):
            // What it sits in is in the trash too: nothing was restored.
            let outer = switch item {
            case .shot: "The shot's scene is in the trash, so the shot cannot be restored on its own. Restore the scene with POST /api/v1/scenes/{id}/restore (GET /api/v1/trash lists it; if it went with its story, restore the story): the shots that went with it come back with it. Nothing was restored."
            case .scene: "The scene's story is in the trash, so the scene cannot be restored on its own. Restore the story with POST /api/v1/stories/{id}/restore (GET /api/v1/trash lists it). Nothing was restored."
            case .story: "The server refused to restore the story. Nothing was restored."
            }
            return AgentAPIError(.notAvailable, outer)
        case APIError.server(403, let message, _):
            return AgentAPIError(.notAvailable, "The server refused: \(message)").carrying(error)
        case APIError.server(400, let message, _):
            return AgentAPIError(.badRequest, "The server refused: \(message)").carrying(error)
        case APIError.unauthorized:
            return .notSignedIn
        default:
            return AgentAPIError(.internal, "The server could not restore the \(kind): \(AgentAPIError.serverWords(error))").carrying(error)
        }
    }
}
