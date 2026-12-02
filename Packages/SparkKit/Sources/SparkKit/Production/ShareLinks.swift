import Foundation

// THE SHARE LINKS OF A PROJECT, AND TAKING ONE BACK.
//
// A link could only run out: there was no way to revoke one, and the sheet listed only the
// links made on this Mac. The server now lists a project's links (`GET
// /api/projects/:id/share-links`: all of them for the project's owner, an editor's own) and
// revokes one (`DELETE /api/share/:token`: its maker or the project's owner). A revoked link
// answers as a link that never existed.

/// One link of a project, as the server lists it. Never carries a password.
public struct ProjectShareLink: Decodable, Sendable, Identifiable, Hashable {
    public var token: String
    /// Web-app route ("/shared/<token>").
    public var url: String
    public var createdAt: Date
    public var expiresAt: Date?
    public var expired: Bool
    public var hasPassword: Bool
    public var createdByName: String?
    /// Made by the signed-in user.
    public var mine: Bool
    public var id: String { token }

    public init(token: String, url: String, createdAt: Date, expiresAt: Date? = nil, expired: Bool = false,
                hasPassword: Bool = false, createdByName: String? = nil, mine: Bool = true) {
        self.token = token
        self.url = url
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.expired = expired
        self.hasPassword = hasPassword
        self.createdByName = createdByName
        self.mine = mine
    }
}

public extension APIClient {
    /// The project's links. Nil from a server that cannot list them (an older one: 404).
    func shareLinks(projectId: String) async throws -> [ProjectShareLink]? {
        do { return try await get("/api/projects/\(projectId)/share-links") }
        catch APIError.server(status: 404, _, _) { return nil }
    }

    /// Revokes one link. The link stops working at once, for everybody who has it.
    func revokeShareLink(token: String) async throws {
        try await delete("/api/share/\(token)")
    }

    // EVERY LINK AT ONCE (the workspace's owner or an administrator). A share token is stored
    // on the server as it is (the app shows a link again to the one who made it), so this is
    // how a workspace takes every link back, for instance when a backup of the server has been
    // somewhere it should not (videoproducer `docs/SECRETS.md`, "Share link tokens"). Not in
    // the agent API: an agent revokes one link at a time, by id.

    /// How many links there are in the workspace, per project: numbers and names, never a
    /// token. Nil from a server that cannot say (an older one: 404).
    func shareLinkSummary(workspaceId: String) async throws -> ShareLinkSummary? {
        do { return try await get("/api/workspaces/\(workspaceId)/share-links/summary") }
        catch APIError.server(status: 404, _, _) { return nil }
    }

    /// Revokes every link of one project. Returns how many went.
    @discardableResult
    func revokeAllShareLinks(projectId: String) async throws -> Int {
        struct Answer: Decodable { var revoked: Int }
        let answer: Answer = try await deleteAnswering("/api/projects/\(projectId)/share-links")
        return answer.revoked
    }

    /// Revokes every link of every project of the workspace. Returns how many went.
    @discardableResult
    func revokeAllShareLinks(workspaceId: String) async throws -> Int {
        struct Answer: Decodable { var revoked: Int }
        let answer: Answer = try await deleteAnswering("/api/workspaces/\(workspaceId)/share-links")
        return answer.revoked
    }
}

/// `GET /workspaces/:id/share-links/summary`.
public struct ShareLinkSummary: Decodable, Sendable, Hashable {
    public struct Project: Decodable, Sendable, Hashable, Identifiable {
        public var projectId: String
        public var name: String
        public var links: Int
        public var id: String { projectId }
    }
    public var total: Int
    public var projects: [Project]

    public init(total: Int, projects: [Project] = []) {
        self.total = total
        self.projects = projects
    }

    /// The number of links of one project (0 when it has none).
    public func links(ofProject id: String) -> Int { projects.first { $0.projectId == id }?.links ?? 0 }
}

/// "Dra tillbaka alla länkar": what is asked before, and what is said after. The question
/// always says HOW MANY links go.
public enum ShareRevokeAll {
    public enum Scope: Sendable, Equatable { case project, workspace }

    /// Nil when there is nothing to revoke: then nothing is asked (`nothing` is said instead).
    public static func title(_ scope: Scope, count: Int) -> String? {
        guard count > 0 else { return nil }
        switch scope {
        case .project: return L("shareLinks.revokeAll.title.project", count: count)
        case .workspace: return L("shareLinks.revokeAll.title.workspace", count: count)
        }
    }

    public static var message: String { L("shareLinks.revokeAll.message") }
    public static var nothing: String { L("shareLinks.revokeAll.none") }
    public static func done(_ count: Int) -> String { count > 0 ? L("shareLinks.revokeAll.done", count: count) : nothing }
    /// The line in the workspace's settings: how many links there are.
    public static func count(_ count: Int) -> String { count > 0 ? L("shareLinks.count", count: count) : nothing }

    /// How many links the sheet "Dela med kund" counts for "Dra tillbaka alla länkar…". The
    /// count was read once, when the sheet opened, so the button stayed grey after "Skapa länk"
    /// until the sheet was opened again. Now a link made or revoked in the sheet counts at once,
    /// and the sheet then reads the server's number again (`read`).
    public struct ProjectCount: Equatable, Sendable {
        /// Nil when the user may not take every link back (the server answers only the
        /// workspace's owner or an administrator; an older server nobody): no button then.
        public private(set) var links: Int?

        public init(links: Int? = nil) { self.links = links }

        /// The server's number for the project (nil: no summary, so no button).
        public mutating func read(_ summary: ShareLinkSummary?, project: String) {
            links = summary?.links(ofProject: project)
        }
        /// A link was made in the sheet.
        public mutating func made() { if let n = links { links = n + 1 } }
        /// A link was revoked in the sheet.
        public mutating func revoked() { if let n = links { links = max(0, n - 1) } }

        /// Whether the button is there at all.
        public var isOffered: Bool { links != nil }
        /// Whether it can be clicked: there is something to revoke.
        public var canRevokeAll: Bool { (links ?? 0) > 0 }
    }
}

/// What the sheet "Dela med kund" shows, and what it lets the user do with each link.
public enum ShareLinkList {
    /// A row of the sheet.
    public struct Row: Identifiable, Hashable, Sendable {
        public var token: String
        public var path: String
        public var createdAt: Date
        public var expiresAt: Date?
        public var hasPassword: Bool
        /// Somebody else's link (only the project's owner sees those): who made it.
        public var madeBy: String?
        /// Whether the signed-in user may revoke it.
        public var revocable: Bool
        public var id: String { token }

        public func isExpired(now: Date = Date()) -> Bool { expiresAt.map { $0 < now } ?? false }
        /// What a script finds the row by: the start of the token, never the whole of it (the
        /// token IS the link).
        public var identifier: String { String(token.prefix(8)) }
    }

    /// A link remembered on this Mac (older versions listed only these).
    public struct Remembered: Codable, Hashable, Sendable {
        public var token: String
        public var path: String
        public var expiresAt: Date?
        public var hasPassword: Bool
        public var createdAt: Date

        public init(token: String, path: String, expiresAt: Date?, hasPassword: Bool, createdAt: Date) {
            self.token = token
            self.path = path
            self.expiresAt = expiresAt
            self.hasPassword = hasPassword
            self.createdAt = createdAt
        }
    }

    /// The rows, newest first.
    ///
    /// - `server` non-nil: the server's list is the truth. A link remembered here that the
    ///   server does not list no longer exists (revoked, or removed when it ran out) and is
    ///   not shown; `forget` names those, so that the caller drops them from what it remembers.
    ///   Every listed link may be revoked by the project's owner; anybody else's list has only
    ///   their own, which they may revoke.
    /// - `server` nil (a server that cannot list links): the remembered links, none revocable.
    public static func rows(server: [ProjectShareLink]?, remembered: [Remembered], isOwner: Bool) -> (rows: [Row], forget: Set<String>) {
        guard let server else {
            let rows = remembered.map { Row(token: $0.token, path: $0.path, createdAt: $0.createdAt, expiresAt: $0.expiresAt,
                                            hasPassword: $0.hasPassword, madeBy: nil, revocable: false) }
            return (rows.sorted { $0.createdAt > $1.createdAt }, [])
        }
        let listed = Set(server.map(\.token))
        let rows = server.map { link in
            Row(token: link.token, path: link.url, createdAt: link.createdAt, expiresAt: link.expiresAt, hasPassword: link.hasPassword,
                madeBy: link.mine ? nil : (link.createdByName ?? L("shareLinks.someoneElse")), revocable: link.mine || isOwner)
        }
        return (rows.sorted { $0.createdAt > $1.createdAt }, Set(remembered.map(\.token)).subtracting(listed))
    }

    /// The question before a link is revoked.
    public static var revokeTitle: String { L("shareLinks.revoke.title") }
    public static func revokeMessage(_ row: Row) -> String {
        row.madeBy.map { L("shareLinks.revoke.message.by", $0) } ?? L("shareLinks.revoke.message")
    }
}
