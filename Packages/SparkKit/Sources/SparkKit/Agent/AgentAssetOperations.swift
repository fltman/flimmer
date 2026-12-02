import Foundation

/// `assets.delete` and `assets.restore` of the agent API: the server's asset trash
/// (`DELETE /api/assets/:id`, `POST /api/assets/:id/restore`), with its refusals as the agent
/// API's errors. 409 `asset_in_use` becomes 422 `unprocessable` with reason `asset_in_use` and
/// the server's `usedBy`.
public enum AgentAssetOperations {
    public static func perform(_ name: String, id: String, api: APIClient) async throws -> JSONValue {
        guard !id.isEmpty else { throw AgentAPIError(.badRequest, "id is required.") }
        switch name {
        case "assets.delete":
            do { try await api.delete("/api/assets/\(id)") } catch { throw agentError(error, id: id, restoring: false) }
            return .object(["deleted": .string(id),
                            "restore": .object(["method": "POST", "path": .string("/api/v1/assets/\(id)/restore")])])
        case "assets.restore":
            do { let _: JSONValue = try await api.post("/api/assets/\(id)/restore") } catch {
                throw agentError(error, id: id, restoring: true)
            }
            return .object(["restored": .string(id)])
        default:
            throw AgentAPIError(.notFound, "\(name) is not an asset operation.")
        }
    }

    /// The agent API's error for a failed trash or restore request.
    public static func agentError(_ error: Error, id: String, restoring: Bool) -> AgentAPIError {
        if let inUse = error as? AssetInUseError {
            let uses: [JSONValue] = inUse.usedBy.map { use in
                var o: [String: JSONValue] = ["kind": .string(use.kind), "id": .string(use.id)]
                if let v = use.projectId { o["projectId"] = .string(v) }
                if let v = use.shotId { o["shotId"] = .string(v) }
                if let v = use.assetId { o["assetId"] = .string(v) }
                if let v = use.name { o["name"] = .string(v) }
                return .object(o)
            }
            return AgentAPIError(.unprocessable,
                                 "The asset is in use (\(inUse.summary)). Remove those uses first; nothing changed.",
                                 reason: "asset_in_use", extra: ["usedBy": .array(uses)])
        }
        if APIClient.isMissingRoute(error) {
            return AgentAPIError(.notAvailable, "This Flimmer server has no asset trash (it is older than this version of Flimmer). Ask the user to update the server.")
        }
        switch error {
        case APIError.server(404, _, _):
            return AgentAPIError(.notFound, restoring ? "No asset with id \(id) in the trash." : "No asset with id \(id) outside the trash.")
        case APIError.server(403, let message, _):
            return AgentAPIError(.notAvailable, "The server refused: \(message)").carrying(error)
        case APIError.server(400, let message, _):
            return AgentAPIError(.badRequest, "The server refused: \(message)").carrying(error)
        case APIError.unauthorized:
            return AgentAPIError.notSignedIn
        default:
            return AgentAPIError(.internal, "The server could not \(restoring ? "restore" : "trash") the asset: \(AgentAPIError.serverWords(error))").carrying(error)
        }
    }
}
