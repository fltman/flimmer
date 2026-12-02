import Foundation

/// `share.list` and `share.revoke` of the agent API: the open project's share links (the links
/// a client reviews the storyboard through), listed and taken back.
///
/// A LINK IS ITS TOKEN: whoever has the token can open the project's share page, or pass it on.
/// So nothing here ever answers with a token or a link, in any field, under any flag: not the
/// listing, not the answer to a revoke, not an error. A link is named by an `id`: the first 8
/// characters of its token (longer only when two links of the project share them), which is
/// enough to tell the project's links apart and far from enough to open one. The app resolves
/// the id to the token itself when it revokes.
///
/// There is no operation that CREATES a link: publishing a project outside its members is a
/// person's decision, made in the sheet "Dela med kund".
public enum AgentShareOperations {
    /// The shortest id an agent is given, and the longest: an id never grows towards the token.
    static let idLength = 8
    static let longestID = 16

    /// One link as the agent API names it.
    public struct Listed: Sendable, Equatable {
        public var id: String
        public var link: ProjectShareLink
        public var revocable: Bool
    }

    /// The project's links with their ids, newest first. Two links whose tokens start alike get
    /// longer ids until they differ; a link that could not be told apart within `longestID`
    /// characters gets no id and is left out (two random tokens never share that much).
    public static func listed(_ links: [ProjectShareLink], isOwner: Bool) -> [Listed] {
        let tokens = links.map(\.token)
        var rows: [Listed] = []
        for link in links.sorted(by: { $0.createdAt > $1.createdAt }) {
            var length = idLength
            while length <= longestID, tokens.filter({ $0.hasPrefix(link.token.prefix(length)) }).count > 1 { length += 1 }
            guard length <= longestID, link.token.count > longestID else { continue }
            rows.append(Listed(id: String(link.token.prefix(length)), link: link, revocable: link.mine || isOwner))
        }
        return rows
    }

    static func date(_ date: Date?) -> JSONValue {
        guard let date else { return .null }
        return .string(date.formatted(Date.ISO8601FormatStyle()))
    }

    /// One row of `share.list`: never the token, never the link.
    static func json(_ row: Listed) -> JSONValue {
        .object([
            "id": .string(row.id),
            "createdAt": date(row.link.createdAt),
            "expiresAt": date(row.link.expiresAt),
            "expired": .bool(row.link.expired),
            "hasPassword": .bool(row.link.hasPassword),
            "createdByName": row.link.createdByName.map(JSONValue.string) ?? .null,
            "mine": .bool(row.link.mine),
            "revocable": .bool(row.revocable),
        ])
    }

    /// The server's list for the signed-in user, or the agent API's error for why there is none.
    static func links(projectId: String, role: ProjectRole?, api: APIClient) async throws -> [Listed] {
        guard role != .viewer else {
            throw AgentAPIError(.notAvailable, "Only the project's owner and editors can see its share links; the user may only view this project.")
        }
        let links: [ProjectShareLink]?
        do { links = try await api.shareLinks(projectId: projectId) } catch { throw agentError(error, tokens: []) }
        guard let links else {
            throw AgentAPIError(.notAvailable, "This Flimmer server cannot list a project's share links (it is older than this version of Flimmer). Ask the user to update the server.")
        }
        return listed(links, isOwner: role == .owner)
    }

    /// `share.list`: `{"links": […], "canSeeAll": …}`.
    public static func list(projectId: String, role: ProjectRole?, api: APIClient) async throws -> JSONValue {
        let rows = try await links(projectId: projectId, role: role, api: api)
        return .object(["links": .array(rows.map(json)), "canSeeAll": .bool(role == .owner)])
    }

    /// `share.revoke`: takes back ONE link, named by its `id`, and only when `confirm` is the
    /// same id again. Cannot be undone: a new link has a new address.
    public static func revoke(id: String, confirm: String?, projectId: String, role: ProjectRole?, api: APIClient) async throws -> JSONValue {
        guard let confirm, !confirm.isEmpty, confirm == id else {
            throw AgentAPIError(.badRequest, "Revoking a share link cannot be undone: the link stops working at once for everybody who has it, and a new link has a new address. Send \"confirm\": \"\(safeID(id))\" (the same id again) to revoke it. Nothing was revoked.")
        }
        let rows = try await links(projectId: projectId, role: role, api: api)
        guard let row = rows.first(where: { $0.id == id }) else {
            // What was sent is not echoed: where an id belongs somebody may have sent a whole token.
            throw AgentAPIError(.notFound, "No share link with that id among the open project's links that the user can see. GET /api/v1/share/links lists them with their ids.")
        }
        guard row.revocable else {
            throw AgentAPIError(.notAvailable, "The user may not revoke this link: only the person who made it and the project's owner can. Nothing was revoked.")
        }
        do { try await api.revokeShareLink(token: row.link.token) } catch { throw agentError(error, tokens: rows.map(\.link.token)) }
        return .object(["revoked": .object([
            "id": .string(row.id),
            "createdAt": date(row.link.createdAt),
            "createdByName": row.link.createdByName.map(JSONValue.string) ?? .null,
            "hasPassword": .bool(row.link.hasPassword),
        ])])
    }

    /// An id as it may be echoed in a message: only what an id can be (never a whole token that
    /// was sent where an id belongs).
    static func safeID(_ id: String) -> String {
        String(id.unicodeScalars.filter { CharacterSet(charactersIn: "0123456789abcdefABCDEF-").contains($0) }.prefix(longestID))
    }

    /// The agent API's error for a failed request. A message never carries a token: whatever
    /// the server or the transport said is passed on with every known token cut out.
    static func agentError(_ error: Error, tokens: [String]) -> AgentAPIError {
        func scrubbed(_ text: String) -> String {
            tokens.reduce(text) { $0.replacingOccurrences(of: $1, with: "…") }
        }
        if let known = error as? AgentAPIError { return known }
        guard case APIError.server(let status, let message, _) = error else {
            return AgentAPIError(.internal, scrubbed("The server did not answer: \(error.localizedDescription)"))
        }
        let passedOn: AgentAPIError = switch status {
        case 403: AgentAPIError(.notAvailable, "The user may not do this with the project's share links: \(scrubbed(message)). Nothing was changed.")
        case 404: AgentAPIError(.notFound, "The server has no such share link (it may have been revoked or have run out).")
        default: AgentAPIError(.internal, scrubbed("The server refused (\(status)): \(message)"))
        }
        return passedOn.carrying(error)
    }
}
