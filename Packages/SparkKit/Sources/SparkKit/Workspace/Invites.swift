import Foundation

// MARK: - The link

/// An invite link to a workspace on a Flimmer server (videoproducer
/// docs/api-reference.md "Invite links"):
///
///     flimmer://invite?server=https%3A%2F%2Fflimmer.example.com&token=<43 characters>
///
/// The token is 256 bits written as base64url; only the server's SHA-256 of it is stored there,
/// and Flimmer never writes it to a log. The server address must be `https`, except
/// `http://127.0.0.1` in a Debug build (a test server on this Mac). Opening a link never does
/// anything by itself: `InviteSheetModel` shows the server, the workspace, the role and who
/// invited, and the user decides.
///
/// THE SCHEME FOLLOWS THE SORT OF BUILD (the series' shared rules): only a release registers `flimmer://`;
/// a Debug build registers `flimmer-debug://` and its guest copy `flimmer-guest://` (project.yml
/// per configuration; Tools/guest-copy.sh for the guest). A build opens only its own sort's links
/// and says so for another's (`InviteLinkProblem.otherKind`). A link is made with the scheme of
/// the sort the server expects (`linkScheme`): `flimmer://`, except from a Debug build or its
/// guest to a test server on `http://127.0.0.1`, which only that sort can reach.
public struct InviteLink: Equatable, Sendable {
    /// The server, as `scheme://host[:port]` (no path, no query).
    public let server: URL
    public let token: String

    /// The release's scheme: what an invite link normally is.
    public static let scheme = "flimmer"
    public static let host = "invite"

    /// The scheme a build of `kind` registers and opens.
    public static func scheme(for kind: SiblingKind) -> String {
        switch kind {
        case .release: scheme
        case .debug: "flimmer-debug"
        case .guest: "flimmer-guest"
        }
    }

    /// Every sort's scheme: a link in any of them is an invite link, opened only by its own sort.
    public static let schemes: [String] = SiblingKind.allCases.map { scheme(for: $0) }

    /// The scheme of a link to `server` made by a build of `kind`: the sort the server expects.
    /// A real server (`https`) is used by release builds, so `flimmer://`; a test server on
    /// `http://127.0.0.1` only by the Debug build (or its guest) on this Mac, so that sort's own.
    public static func linkScheme(server: URL, kind: SiblingKind = .current) -> String {
        guard kind != .release, server.scheme?.lowercased() == "http", server.host(percentEncoded: false) == "127.0.0.1" else { return scheme }
        return scheme(for: kind)
    }

    /// `http://127.0.0.1` is taken only in a Debug build.
    public static var loopbackAllowed: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    /// The server's host as the user should read it: `flimmer.example.com`, with `:port` when it has one.
    public var hostLabel: String { InviteLink.hostLabel(server) }

    public static func hostLabel(_ url: URL) -> String {
        let host = url.host(percentEncoded: false) ?? url.absoluteString
        return url.port.map { "\(host):\($0)" } ?? host
    }

    /// Whether a link can point to this server at all: `https`, or `http://127.0.0.1` in a Debug
    /// build. Asked before an invite is made, so that no token is made that cannot be handed on.
    public static func canPoint(to server: URL, allowsLoopbackHTTP: Bool = loopbackAllowed) -> Bool {
        if case .success = serverAddress(server.absoluteString, allowsLoopbackHTTP: allowsLoopbackHTTP) { return true }
        return false
    }

    /// The link for a token the server handed out, or nil when the server address cannot carry one.
    public static func make(server: URL, token: String, allowsLoopbackHTTP: Bool = loopbackAllowed, kind: SiblingKind = .current) -> URL? {
        guard case .success(let base) = serverAddress(server.absoluteString, allowsLoopbackHTTP: allowsLoopbackHTTP), isToken(token) else { return nil }
        var comps = URLComponents()
        comps.scheme = linkScheme(server: base, kind: kind)
        comps.host = host
        // `URLComponents` would leave ":" and "/" in a query value as they are; the server's own
        // address is encoded whole so that the link reads as one value. The token is base64url.
        comps.percentEncodedQuery = "server=\(percentEncoded(base.absoluteString))&token=\(token)"
        return comps.url
    }

    /// Reads a link: from a URL Flimmer was asked to open, or text pasted on the sign-in card
    /// (spaces and line breaks around it are ignored).
    /// Only a link in the scheme of this build's own sort (`kind`) is read; one in another sort's is
    /// `otherKind`, whatever else it says.
    public static func parse(_ text: String, allowsLoopbackHTTP: Bool = loopbackAllowed, kind: SiblingKind = .current) -> Result<InviteLink, InviteLinkProblem> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed), let linkScheme = comps.scheme?.lowercased(), schemes.contains(linkScheme) else {
            return .failure(.notAnInviteLink)
        }
        let own = scheme(for: kind)
        guard linkScheme == own else { return .failure(.otherKind(link: linkScheme, own: own)) }
        guard comps.host?.lowercased() == host, comps.path.isEmpty || comps.path == "/",
              comps.user == nil, comps.password == nil, comps.port == nil, comps.fragment == nil else {
            return .failure(.notAnInviteLink)
        }
        let items = comps.queryItems ?? []
        let servers = items.filter { $0.name == "server" }
        let tokens = items.filter { $0.name == "token" }
        guard servers.count == 1, let serverText = servers[0].value, !serverText.isEmpty else { return .failure(.noServer) }
        guard tokens.count == 1, let token = tokens[0].value, !token.isEmpty else { return .failure(.noToken) }
        guard items.allSatisfy({ ["server", "token"].contains($0.name) }) else { return .failure(.notAnInviteLink) }
        guard isToken(token) else { return .failure(.malformedToken) }
        switch serverAddress(serverText, allowsLoopbackHTTP: allowsLoopbackHTTP) {
        case .success(let server): return .success(InviteLink(server: server, token: token))
        case .failure(let problem): return .failure(problem)
        }
    }

    /// Whether a text looks like an invite link at all (the sign-in card asks before it reads one).
    public static func looksLikeInviteLink(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return schemes.contains { lower.hasPrefix("\($0)://\(host)") }
    }

    /// Whether a URL Flimmer was asked to open is an invite link of any sort (its own, or one it
    /// will refuse with `otherKind`), by its scheme alone.
    public static func isInviteScheme(_ url: URL) -> Bool { schemes.contains(url.scheme?.lowercased() ?? "") }

    /// base64url, 43 characters (256 bits) up to the server's longest.
    static func isToken(_ token: String) -> Bool {
        (43...200).contains(token.count) && token.unicodeScalars.allSatisfy { CharacterSet.base64URL.contains($0) }
    }

    /// The server's address from the link, reduced to `scheme://host[:port]`.
    static func serverAddress(_ text: String, allowsLoopbackHTTP: Bool) -> Result<URL, InviteLinkProblem> {
        guard let comps = URLComponents(string: text), let scheme = comps.scheme?.lowercased(),
              let host = comps.host?.lowercased(), !host.isEmpty,
              comps.user == nil, comps.password == nil, comps.query == nil, comps.fragment == nil,
              comps.path.isEmpty || comps.path == "/" else {
            return .failure(.badServer)
        }
        switch scheme {
        case "https": break
        case "http":
            guard host == "127.0.0.1" else { return .failure(.notHTTPS) }
            guard allowsLoopbackHTTP else { return .failure(.notHTTPS) }
        default: return .failure(.badServer)
        }
        var clean = URLComponents()
        clean.scheme = scheme
        clean.host = host
        clean.port = comps.port
        guard let url = clean.url else { return .failure(.badServer) }
        return .success(url)
    }

    private static func percentEncoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? text
    }
}

private extension CharacterSet {
    static let base64URL = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
}

/// Why a link cannot be used. Never says anything of the token itself.
public enum InviteLinkProblem: Error, Equatable, Sendable, LocalizedError {
    /// Not `flimmer://invite?server=…&token=…`.
    case notAnInviteLink
    case noServer
    case noToken
    case malformedToken
    /// The server's address is not one (or has a path, a query, a user).
    case badServer
    /// The server is reached over plain `http` (only `http://127.0.0.1` in a Debug build).
    case notHTTPS
    /// A link of another sort of build (`flimmer-debug://` in a release, `flimmer://` in a Debug
    /// build …): `link` is its scheme, `own` this build's.
    case otherKind(link: String, own: String)

    public var errorDescription: String? {
        switch self {
        case .notAnInviteLink, .noServer, .noToken, .malformedToken, .badServer: L("invite.link.malformed")
        case .notHTTPS: L("invite.link.notHTTPS")
        case .otherKind(let link, let own): L("invite.link.otherKind", link, own)
        }
    }
}

// MARK: - Which servers the user has used

/// The servers this Mac has signed in to or registered on, as `scheme://host[:port]`, so that an
/// invite link to a new one can say so. Kept in the defaults; never a token or an address with a path.
public struct KnownServers {
    public static let key = "knownServers"
    private let defaults: UserDefaults

    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    public static func identity(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : scheme == "http" ? 80 : nil)
        return "\(scheme)://\(host)\(port.map { ":\($0)" } ?? "")"
    }

    public var all: [String] { defaults.stringArray(forKey: Self.key) ?? [] }

    public func isKnown(_ url: URL) -> Bool {
        guard let id = Self.identity(url) else { return false }
        return all.contains(id)
    }

    public func remember(_ url: URL) {
        guard let id = Self.identity(url), !all.contains(id) else { return }
        defaults.set((all + [id]).suffix(50).map { $0 }, forKey: Self.key)
    }
}

// MARK: - What the server says

/// The roles an invite can give: never admin or owner.
public enum InviteRole: String, CaseIterable, Codable, Sendable, Identifiable {
    case editor, viewer
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .editor: L("invite.role.editor")
        case .viewer: L("invite.role.viewer")
        }
    }

    /// The role's name for a role the server sent (also one this app does not offer).
    public static func title(of raw: String) -> String {
        InviteRole(rawValue: raw)?.title ?? raw
    }
}

/// `POST /api/invites/preview`: what a link is for, before anything is used.
public struct InvitePreview: Decodable, Equatable, Sendable {
    public struct Named: Decodable, Equatable, Sendable { public var id: String?; public var name: String }
    public var workspace: Named
    public var role: String
    public var invitedBy: Named
    public var expiresAt: Date?
    /// The address the link is locked to, or nil: anybody with the link.
    public var email: String?

    public init(workspace: Named, role: String, invitedBy: Named, expiresAt: Date? = nil, email: String? = nil) {
        self.workspace = workspace; self.role = role; self.invitedBy = invitedBy; self.expiresAt = expiresAt; self.email = email
    }
}

/// One invite of a workspace (`GET /api/workspaces/:id/invites`). Never a token.
public struct WorkspaceInvite: Decodable, Equatable, Sendable, Identifiable {
    public struct Person: Decodable, Equatable, Sendable { public var id: String; public var name: String }
    public var id: String
    public var role: String
    public var email: String?
    /// `open`, `used`, `expired` or `revoked`.
    public var state: String
    public var createdAt: Date?
    public var expiresAt: Date?
    public var createdBy: Person?
    public var usedBy: Person?

    public var isOpen: Bool { state == "open" }
}

/// The answer that made an invite: the invite, and its token, once.
public struct CreatedInvite: Sendable {
    public var invite: WorkspaceInvite
    public var token: String
}

/// What a registration or an acceptance with a link joined.
public struct InviteJoin: Decodable, Equatable, Sendable {
    public var workspace: InvitePreview.Named
    public var role: String
}

public extension APIClient {
    /// Makes an invite (the workspace's owner or an administrator). The token is in this answer only.
    func createInvite(_ workspaceId: String, role: InviteRole, email: String?, expiresInHours: Int? = nil) async throws -> CreatedInvite {
        struct Body: Encodable { let role: String; let email: String?; let expiresInHours: Int? }
        struct R: Decodable { let data: WorkspaceInvite; let token: String }
        let trimmed = email?.trimmingCharacters(in: .whitespaces)
        let r: R = try await sendEnvelope("POST", "/api/workspaces/\(workspaceId)/invites",
                                          Body(role: role.rawValue, email: trimmed?.isEmpty == false ? trimmed : nil, expiresInHours: expiresInHours),
                                          authorized: true)
        return CreatedInvite(invite: r.data, token: r.token)
    }

    func invites(_ workspaceId: String) async throws -> [WorkspaceInvite] {
        try await get("/api/workspaces/\(workspaceId)/invites")
    }

    func revokeInvite(_ workspaceId: String, inviteId: String) async throws {
        try await delete("/api/workspaces/\(workspaceId)/invites/\(inviteId)")
    }

    /// What a link is for. Needs no session and sends none.
    func previewInvite(token: String) async throws -> InvitePreview {
        struct Body: Encodable { let token: String }
        struct R: Decodable { let data: InvitePreview }
        let r: R = try await sendEnvelope("POST", "/api/invites/preview", Body(token: token), authorized: false)
        return r.data
    }

    /// The signed-in account joins the workspace.
    func acceptInvite(token: String) async throws -> InviteJoin {
        struct Body: Encodable { let token: String }
        return try await post("/api/invites/accept", Body(token: token))
    }

    /// Makes an account with an invite link (also when the server's registration is closed) and signs in.
    func register(email: String, password: String, name: String, inviteToken: String) async throws -> (user: User, joined: InviteJoin?) {
        struct Body: Encodable { let email, password, name, inviteToken: String }
        struct R: Decodable { let user: User; let tokens: AuthTokens; let invite: InviteJoin? }
        do {
            let r: R = try await sendEnvelope("POST", "/api/auth/register", query: ["lang": Localization.language],
                                              Body(email: email, password: password, name: name, inviteToken: inviteToken),
                                              authorized: false)
            adopt(r.tokens)
            return (r.user, r.invite)
        } catch APIError.server(status: 409, _, let answer) where answer?.code == "email_taken" {
            throw AccountError.emailTaken
        }
    }
}

// MARK: - The sheet a link opens

/// What the sheet shows for a link, and what it offers. Decided from state alone (testable);
/// the view in the app only draws it. Nothing is sent but the preview until the user acts.
public struct InviteSheetModel: Equatable, Sendable {
    /// Where the app is when the link is opened.
    public enum Situation: Equatable, Sendable {
        /// Working on this Mac: no server, no accounts.
        case local
        case signedOut
        /// Signed in to `server` (`scheme://host[:port]`).
        case signedIn(server: URL)
    }

    public enum Loading: Equatable, Sendable {
        case loading
        case ready(InvitePreview)
        case failed(String)
    }

    /// What the user can do now.
    public enum Offer: Equatable, Sendable {
        /// Nothing yet: the preview is not there, or it failed.
        case none
        /// Local mode: switch to a server first (Settings › Way of Working).
        case switchToServerMode
        /// Signed in to another server: sign out first.
        case signOutFirst(otherHost: String)
        /// Signed in to the link's server: join with this account.
        case join
        /// Signed out: make an account with the link, or sign in and join.
        case createAccountOrSignIn
    }

    public let link: InviteLink
    public let situation: Situation
    /// Whether this Mac has used the link's server before (`KnownServers`).
    public let serverIsKnown: Bool
    public var loading: Loading

    public init(link: InviteLink, situation: Situation, serverIsKnown: Bool, loading: Loading = .loading) {
        self.link = link; self.situation = situation; self.serverIsKnown = serverIsKnown; self.loading = loading
    }

    /// Shown first, before anything else: the server's host.
    public var host: String { link.hostLabel }

    public var preview: InvitePreview? {
        if case .ready(let preview) = loading { return preview }
        return nil
    }

    /// "Du ansluter till en server du inte använt förut: <värd>. …", or nil for a known server.
    public var newServerWarning: String? {
        serverIsKnown ? nil : L("invite.newServer", host)
    }

    public var workspaceName: String? { preview?.workspace.name }
    public var roleTitle: String? { preview.map { InviteRole.title(of: $0.role) } }
    public var invitedBy: String? { preview?.invitedBy.name }
    /// The address an account must have, when the link is locked to one.
    public var lockedEmail: String? { preview?.email }

    public var offer: Offer {
        guard preview != nil else { return .none }
        switch situation {
        case .local: return .switchToServerMode
        case .signedOut: return .createAccountOrSignIn
        case .signedIn(let server):
            return KnownServers.identity(server) == KnownServers.identity(link.server) ? .join : .signOutFirst(otherHost: InviteLink.hostLabel(server))
        }
    }
}

/// A client that holds no session: the preview of an invite link is asked without one, so the
/// user's own session (for whatever server) never goes to the link's server.
public struct NoTokenStore: TokenStore {
    public init() {}
    public func load() -> AuthTokens? { nil }
    public func save(_ tokens: AuthTokens?) {}
}
