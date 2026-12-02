import Foundation

public struct AuthTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String

    public init(accessToken: String, refreshToken: String) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }
}

public enum APIError: Error, LocalizedError, Equatable {
    case unauthorized
    /// The login endpoint rejected the e-mail/password pair (not an expired session).
    case invalidCredentials
    /// The server refused. `message` is the server's own `error` text (English, for agents and
    /// logs); `answer` is its `code` and what came with it, nil from a server older than the
    /// codes. What the user is shown is `errorDescription`: the app's text for the code.
    case server(status: Int, message: String, answer: ServerAnswer? = nil)
    case decoding(String)
    case transport(String)
    /// The server answered with a redirect that was not followed (Networking/SecretSession.swift):
    /// to another host, down to http, or any redirect from the local helper. The login was not
    /// sent there. `to`: the host it pointed at.
    case redirectRefused(to: String)

    public var errorDescription: String? {
        switch self {
        case .unauthorized: L("error.api.unauthorized")
        case .invalidCredentials: L("error.api.invalidCredentials")
        case .server(_, let message, let answer): answer.flatMap { ServerErrorText.text(for: $0, error: message) } ?? message
        case .decoding(let detail): L("error.api.decoding", detail)
        case .transport(let detail): L("error.api.transport", detail)
        case .redirectRefused(let to): L("error.api.redirectRefused", to)
        }
    }
}

/// Persists tokens between launches.
public protocol TokenStore: Sendable {
    func load() -> AuthTokens?
    func save(_ tokens: AuthTokens?)
}

public struct KeychainTokenStore: TokenStore {
    private let keychain: Keychain
    private let account: String

    public init(keychain: Keychain = Keychain(), account: String) {
        self.keychain = keychain
        self.account = account
    }

    public func load() -> AuthTokens? {
        guard let json = keychain.get(account) else { return nil }
        return try? JSONDecoder().decode(AuthTokens.self, from: Data(json.utf8))
    }

    public func save(_ tokens: AuthTokens?) {
        if let tokens, let data = try? JSONEncoder().encode(tokens) {
            try? keychain.set(String(decoding: data, as: UTF8.self), for: account)
        } else {
            keychain.remove(account)
        }
    }
}

/// REST client for the Spark server.
///
/// Mirrors the web client's auth flow: on a 401 it refreshes the token pair once and
/// retries; if refreshing fails the session is cleared and `onSessionExpired` fires.
public actor APIClient {
    public nonisolated let baseURL: URL
    /// Headers every request to this server carries, WebSocket handshakes included. Empty for
    /// a Flimmer server; in local mode the helper's one-time secret (`X-Flimmer-Secret`).
    public nonisolated let extraHeaders: [String: String]
    /// Whether this client talks to Flimmer's own helper on this Mac (`AppMode.local`).
    public nonisolated var isLocal: Bool { !extraHeaders.isEmpty }
    private nonisolated let session: URLSession
    private let tokenStore: TokenStore
    /// The session's media cookie and the Bearer copy for media requests (Networking/MediaCredential.swift).
    public nonisolated let mediaCredential: MediaCredential
    /// Loaded lazily on first use so the Keychain is never read on the main thread.
    private var storedTokens: AuthTokens?
    /// Whether the server has the clip's own mute, once asked (`supportsClipMute`).
    var clipMuteKnown: Bool?
    /// Whether the server has take groups, once asked (`supportsTakeGroups`).
    var takeGroupsKnown: Bool?
    /// Whether the server marks clips made with a cloned voice, once asked (`supportsClonedVoice`).
    var clonedVoiceKnown: Bool?
    /// Whether the server writes several take groups at once, once asked (`supportsTakeGroupBatch`).
    var takeGroupBatchKnown: Bool?
    /// Whether the server lists a workspace's projects for that workspace only, once it has said (`scopesProjectsByWorkspace`).
    var workspaceScopedProjectsKnown: Bool?
    /// True once the server has said that it asks before every listening call of the Copilot (`serverAsksBeforeListening`).
    var audioAnalysisAsksKnown: Bool?
    /// True once the server has said that it keeps Copilot turns by the app's id (`serverKeepsCopilotTurnIds`).
    var copilotTurnIdsKnown: Bool?
    /// True once the server has said that it keeps the screenplay tools' runs by the app's id (`serverKeepsToolRuns`).
    var toolRunIdsKnown: Bool?
    /// True once the server has said that a radio play can be stopped and resumed (`serverResumesRadioPlays`).
    var radioPlayResumeKnown: Bool?
    /// True once the server has said that library entries have a name in the screenplay (`serverKnowsLibraryScriptName`).
    var libraryScriptNameKnown: Bool?
    private var didLoadTokens = false
    private var tokens: AuthTokens? {
        get {
            if !didLoadTokens {
                storedTokens = tokenStore.load()
                didLoadTokens = true
                if !isLocal { mediaCredential.bearer = storedTokens?.accessToken }
            }
            return storedTokens
        }
        set {
            storedTokens = newValue
            didLoadTokens = true
        }
    }
    private var refreshTask: Task<AuthTokens, Error>?
    private var onSessionExpired: (@Sendable () -> Void)?

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            if let date = try? Date(s, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) {
                return date
            }
            if let date = try? Date(s, strategy: .iso8601) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid date \(s)")
        }
        return d
    }()

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    /// `session`: by default the guarded one for this kind of server (Networking/SecretSession.swift):
    /// the local helper's follows no redirect, a server's only on its own host (and keeps no URL
    /// cache when the server is on this Mac: `SecretSession.forServer(at:)`).
    /// `cookieStorage`: where the media cookie goes (the shared store, which AVFoundation reads).
    public init(baseURL: URL, tokenStore: TokenStore, session: URLSession? = nil, extraHeaders: [String: String] = [:],
                cookieStorage: HTTPCookieStorage = .shared) {
        self.baseURL = baseURL
        self.extraHeaders = extraHeaders
        self.tokenStore = tokenStore
        self.mediaCredential = MediaCredential(storage: cookieStorage, server: baseURL)
        self.session = session ?? (extraHeaders.isEmpty ? SecretSession.forServer(at: baseURL) : SecretSession.local)
    }

    /// The session this client's requests go through: the one its WebSockets use as well.
    public nonisolated var secretSession: URLSession { session }

    /// A 3xx that came back as the answer is a redirect the session refused to follow.
    static func refusedRedirect(_ response: URLResponse) -> APIError? {
        SecretSession.isRefusedRedirect(response) ? .redirectRefused(to: SecretSession.redirectTarget(response)) : nil
    }

    public var isAuthenticated: Bool { tokens != nil }
    public var accessToken: String? { tokens?.accessToken }

    public func setSessionExpiredHandler(_ handler: @escaping @Sendable () -> Void) {
        onSessionExpired = handler
    }

    /// The address a stored media reference is fetched from (Networking/OwnMediaAddress.swift):
    /// one of the server's own files (`/uploads/…`, also as an old absolute address on loopback
    /// or on this server's host at another port) is on THIS client's server; any other absolute
    /// address (a provider's CDN) is itself; nil for what must not be fetched. Every place a
    /// media address becomes a request goes through here.
    public nonisolated func resolveMediaURL(_ path: String) -> URL? {
        OwnMediaAddress.resolve(path, server: baseURL)
    }

    /// True when `url` is on this client's own server (same scheme, host and port).
    public nonisolated func isOwnServer(_ url: URL) -> Bool {
        func port(_ u: URL) -> Int { u.port ?? (u.scheme?.lowercased() == "https" ? 443 : 80) }
        return url.scheme?.lowercased() == baseURL.scheme?.lowercased()
            && url.host?.lowercased() == baseURL.host?.lowercased() && port(url) == port(baseURL)
    }

    /// A request for a media URL (as `resolveMediaURL` gives it). On this client's own server it
    /// carries `extraHeaders` (the local helper's secret) and, from a Flimmer server, the session
    /// as `Authorization: Bearer` (block F: `/uploads` needs it); a URL anywhere else never
    /// carries either.
    public nonisolated func mediaRequest(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        guard isOwnServer(url) else { return request }
        prepare(&request)
        if !isLocal, let token = mediaCredential.bearer { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// Adds the headers every request to this server needs (see `extraHeaders`).
    public nonisolated func prepare(_ request: inout URLRequest) {
        for (name, value) in extraHeaders { request.setValue(value, forHTTPHeaderField: name) }
    }

    /// `prepare`, and what an API call tells the server about the app's language: how to name the
    /// tracks it makes (`TimelineTrack.nameHeader`). Not on media requests.
    nonisolated func prepareCall(_ request: inout URLRequest) {
        prepare(&request)
        request.setValue(TimelineTrack.nameHeaderValue, forHTTPHeaderField: TimelineTrack.nameHeader)
        PaidCallTimeout.apply(&request)
    }

    /// WebSocket URL for a server path (http→ws, https→wss).
    public nonisolated func webSocketURL(path: String) -> URL? {
        guard var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        comps.scheme = comps.scheme == "https" ? "wss" : "ws"
        comps.path = path
        return comps.url
    }

    // MARK: Auth

    public func login(email: String, password: String) async throws -> User {
        struct Body: Encodable { let email, password: String }
        let response: AuthResponse
        do {
            response = try await send("POST", "/api/auth/login", body: Body(email: email, password: password),
                                      authorized: false, unwrapData: false)
        } catch APIError.unauthorized {
            // A 401 here means wrong credentials; there is no session that could have expired.
            throw APIError.invalidCredentials
        } catch APIError.server(status: 429, let message, let answer) {
            // Too many attempts, also from a server older than the codes.
            throw APIError.server(status: 429, message: message, answer: answer ?? ServerAnswer(code: ServerErrorCode.tooManyAttempts.rawValue))
        }
        setTokens(response.tokens)
        await refreshMediaCookie()
        return response.user
    }

    /// Local mode: a session for the local owner. There is no account; the helper trusts the
    /// one-time secret this client sends with every request (`extraHeaders`).
    public func localSession() async throws -> User {
        let response: AuthResponse = try await send("POST", "/local/session", body: Optional<Empty>.none,
                                                    authorized: false, unwrapData: false)
        setTokens(response.tokens)
        return response.user
    }

    public func logout() {
        setTokens(nil)
    }

    /// A request outside the `{data}` envelope: account endpoints answer `{user, tokens}` or
    /// `{message}`. `authorized: false` for the ones used before there is a session
    /// (register, forgot/reset password).
    func sendEnvelope<T: Decodable, B: Encodable>(_ method: String, _ path: String, query: [String: String] = [:],
                                                  _ body: B, authorized: Bool) async throws -> T {
        try await send(method, path, query: query, body: body, authorized: authorized, unwrapData: false)
    }

    /// Starts a session from tokens the server handed out (after registering). The media cookie
    /// follows from the caller (`keepMediaCookieFresh`, AppSession), as after a launch.
    func adopt(_ new: AuthTokens) { setTokens(new) }

    private func setTokens(_ new: AuthTokens?) {
        tokens = new
        tokenStore.save(new)
        // A session token is never part of a request to a sibling app.
        SiblingPrivacy.shared.set(new.map { [$0.accessToken, $0.refreshToken] } ?? [], for: "session \(baseURL.absoluteString)")
        guard !isLocal else { return }
        mediaCredential.bearer = new?.accessToken
        if new == nil {
            // Signed out, or the session ended: the media cookie goes, and so do the pictures
            // kept for this account (Networking/MediaCredential.swift).
            mediaCredential.remove()
            MediaCache.clear()
        }
    }

    // MARK: Media cookie (block F)

    struct MediaCookieGrant: Decodable { let value: String; let expiresAt: Date }

    /// Asks the server for the media cookie of this session and puts it in the cookie store
    /// (`MediaCredential`). A server from before block F has no such route: nothing is put
    /// there, and its media need none. Never in local mode (the helper's secret cookie is used).
    public func refreshMediaCookie() async {
        guard !isLocal, tokens != nil else { return }
        do {
            let grant: MediaCookieGrant = try await send("POST", "/api/auth/media-cookie", body: Optional<Empty>.none, retryOn401: false)
            mediaCredential.install(value: grant.value, expiresAt: grant.expiresAt, server: baseURL)
        } catch {
            // Older server (404), or a moment without the server: the next check tries again.
        }
    }

    /// Renews the session and its media cookie BEFORE the cookie expires, when less than
    /// `MediaCredential.refreshMargin` is left (or there is none yet): AVPlayer cannot recover
    /// from a 401 in the middle of a film. The cookie expires with the access token it was made
    /// from, so a cookie near its end means a token near its end: the tokens are refreshed
    /// (which brings a new cookie). `now` is injected by the tests.
    public func keepMediaCookieFresh(now: Date = Date()) async {
        guard !isLocal, let access = tokens?.accessToken else { return }
        if let expiry = mediaCredential.cookieExpiresAt, expiry.timeIntervalSince(now) > MediaCredential.refreshMargin { return }
        if let tokenExpiry = MediaCredential.expiry(ofJWT: access), tokenExpiry.timeIntervalSince(now) <= MediaCredential.refreshMargin {
            _ = try? await refreshTokens()
        } else {
            await refreshMediaCookie()
        }
    }

    private func refreshTokens() async throws -> AuthTokens {
        if let refreshTask { return try await refreshTask.value }
        guard let refreshToken = tokens?.refreshToken else { throw APIError.unauthorized }
        let task = Task<AuthTokens, Error> {
            struct Body: Encodable { let refreshToken: String }
            struct Response: Decodable { let tokens: AuthTokens }
            let r: Response = try await send("POST", "/api/auth/refresh", body: Body(refreshToken: refreshToken),
                                             authorized: false, unwrapData: false, retryOn401: false)
            return r.tokens
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let new = try await task.value
            setTokens(new)
            await refreshMediaCookie()
            return new
        } catch let error as APIError where Self.isTemporary(error) {
            // The server couldn't be reached (or is restarting): keep the session and let
            // the caller retry, instead of logging the user out.
            throw error
        } catch {
            setTokens(nil)
            onSessionExpired?()
            throw APIError.unauthorized
        }
    }

    private static func isTemporary(_ error: APIError) -> Bool {
        switch error {
        case .transport: true
        case .server(let status, _, _): status >= 500
        default: false
        }
    }

    /// Returns a valid access token, refreshing if the server rejected the current one.
    public func freshAccessToken(forceRefresh: Bool = false) async throws -> String {
        if forceRefresh { return try await refreshTokens().accessToken }
        guard let token = tokens?.accessToken else { throw APIError.unauthorized }
        return token
    }

    // MARK: Requests

    /// `timeout`: the request's own time limit (nil: URLSession's).
    public func get<T: Decodable>(_ path: String, query: [String: String] = [:], timeout: TimeInterval? = nil) async throws -> T {
        try await send("GET", path, query: query, body: Optional<Empty>.none, timeout: timeout)
    }

    /// GET that decodes the whole response body (for envelopes with fields beside `data`).
    public func getEnvelope<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try await send("GET", path, query: query, body: Optional<Empty>.none, unwrapData: false)
    }

    public func post<T: Decodable, B: Encodable>(_ path: String, _ body: B) async throws -> T {
        try await send("POST", path, body: body)
    }

    public func post<T: Decodable, B: Encodable>(_ path: String, query: [String: String], _ body: B) async throws -> T {
        try await send("POST", path, query: query, body: body)
    }

    public func patch<T: Decodable, B: Encodable>(_ path: String, _ body: B) async throws -> T {
        try await send("PATCH", path, body: body)
    }

    public func put<T: Decodable, B: Encodable>(_ path: String, _ body: B) async throws -> T {
        try await send("PUT", path, body: body)
    }

    /// POST without a body.
    public func post<T: Decodable>(_ path: String) async throws -> T {
        try await send("POST", path, body: Optional<Empty>.none)
    }

    /// POST without a body that may take up to `timeout` seconds to be answered (the request's
    /// own limit, for a call whose server waits on purpose: `cancelRadioPlay`).
    public func post<T: Decodable>(_ path: String, timeout: TimeInterval) async throws -> T {
        try await send("POST", path, body: Optional<Empty>.none, timeout: timeout)
    }

    /// POST that decodes the whole response body (for responses without the `data` wrapper).
    public func postEnvelope<T: Decodable, B: Encodable>(_ path: String, _ body: B) async throws -> T {
        try await send("POST", path, body: body, unwrapData: false)
    }

    /// DELETE whose `{data}` response is needed (e.g. the remaining tags).
    public func deleteReturning<T: Decodable>(_ path: String) async throws -> T {
        try await send("DELETE", path, body: Optional<Empty>.none)
    }

    /// POST with a JSON body that returns raw bytes (e.g. a PDF).
    public func postForData<B: Encodable>(_ path: String, _ body: B) async throws -> Data {
        try await sendRawData("POST", path, body: Self.encoder.encode(body), contentType: "application/json")
    }

    /// `postForData`, with the response (its headers: `SkippedMedia`).
    func postForDataAnswering<B: Encodable>(_ path: String, _ body: B) async throws -> (Data, HTTPURLResponse?) {
        try await sendRawDataAnswering("POST", path, body: Self.encoder.encode(body), contentType: "application/json")
    }

    public func delete(_ path: String) async throws {
        let _: JSONValue = try await send("DELETE", path, body: Optional<Empty>.none, unwrapData: false)
    }

    /// DELETE whose answer is read (`{"data": …}`).
    public func deleteAnswering<T: Decodable>(_ path: String) async throws -> T {
        try await send("DELETE", path, body: Optional<Empty>.none)
    }

    /// DELETE with query parameters whose answer is read (`{"data": …}`).
    public func deleteAnswering<T: Decodable>(_ path: String, query: [String: String]) async throws -> T {
        try await send("DELETE", path, query: query, body: Optional<Empty>.none)
    }

    /// DELETE with query parameters (and no body).
    public func delete(_ path: String, query: [String: String]) async throws {
        let _: JSONValue = try await send("DELETE", path, query: query, body: Optional<Empty>.none, unwrapData: false)
    }

    struct Empty: Codable {}

    /// Like `sendRaw` but returns the raw response body (for file downloads such as exports).
    func sendRawData(_ method: String, _ path: String, body: Data, contentType: String,
                     retryOn401: Bool = true) async throws -> Data {
        try await sendRawDataAnswering(method, path, body: body, contentType: contentType, retryOn401: retryOn401).0
    }

    /// `sendRawData`, with the response (its headers: `SkippedMedia`).
    func sendRawDataAnswering(_ method: String, _ path: String, body: Data, contentType: String,
                              retryOn401: Bool = true) async throws -> (Data, HTTPURLResponse?) {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        comps.path = path
        var request = URLRequest(url: comps.url!)
        request.httpMethod = method
        prepareCall(&request)
        request.httpBody = body
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        guard let token = tokens?.accessToken else { throw APIError.unauthorized }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: request) } catch {
            throw Self.transportError(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, retryOn401 {
            _ = try await refreshTokens()
            return try await sendRawDataAnswering(method, path, body: body, contentType: contentType, retryOn401: false)
        }
        guard (200..<300).contains(status) else {
            if let refused = Self.refusedRedirect(response) { throw refused }
            throw Self.serverError(data, status: status, isLocal: isLocal)
        }
        return (data, response as? HTTPURLResponse)
    }

    /// Like `sendRawData`, but the response body goes to a temporary file (a large download,
    /// such as an export with its media) and `progress` hears how far it has come: bytes
    /// received, and the total when the server sent a Content-Length. The caller moves or
    /// removes the file. A failed request leaves no file.
    func downloadRaw(_ method: String, _ path: String, body: Data, contentType: String,
                     progress: @escaping @Sendable (_ received: Int64, _ total: Int64?) -> Void,
                     retryOn401: Bool = true) async throws -> URL {
        try await downloadRawAnswering(method, path, body: body, contentType: contentType, progress: progress, retryOn401: retryOn401).0
    }

    /// `downloadRaw`, with the response (its headers: `SkippedMedia`).
    func downloadRawAnswering(_ method: String, _ path: String, body: Data, contentType: String,
                              progress: @escaping @Sendable (_ received: Int64, _ total: Int64?) -> Void,
                              retryOn401: Bool = true) async throws -> (URL, HTTPURLResponse?) {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        comps.path = path
        var request = URLRequest(url: comps.url!)
        request.httpMethod = method
        // A GET (a finished package) has no body.
        if !body.isEmpty {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        // No limit on the whole transfer (a package can take minutes); the request timeout still
        // ends a download that stops moving.
        request.timeoutInterval = 120
        guard let token = tokens?.accessToken else { throw APIError.unauthorized }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let observer = DownloadProgressObserver(progress)
        let (file, response): (URL, URLResponse)
        do { (file, response) = try await session.download(for: request, delegate: observer) } catch {
            throw Self.transportError(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, retryOn401 {
            try? FileManager.default.removeItem(at: file)
            _ = try await refreshTokens()
            return try await downloadRawAnswering(method, path, body: body, contentType: contentType, progress: progress, retryOn401: false)
        }
        guard (200..<300).contains(status) else {
            // An error is a small JSON body, not the file.
            let data = (try? Data(contentsOf: file)) ?? Data()
            try? FileManager.default.removeItem(at: file)
            if let refused = Self.refusedRedirect(response) { throw refused }
            throw Self.serverError(data, status: status, isLocal: isLocal)
        }
        // URLSession removes its file when the task goes away: keep our own.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("flimmer-download-\(UUID().uuidString)")
        do { try FileManager.default.moveItem(at: file, to: kept) } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: kept.path))?[.size] as? NSNumber)?.int64Value ?? 0
        progress(size, size)
        return (kept, response as? HTTPURLResponse)
    }

    /// Sends a file as the body, streamed from disk (a project package can be gigabytes: it is
    /// never read into memory), with the same auth and refresh handling, and gives the answer's
    /// bytes. `progress` hears the bytes sent and the total.
    func uploadFileRaw(_ method: String, _ path: String, query: [String: String] = [:], file: URL, contentType: String,
                       progress: @escaping @Sendable (_ sent: Int64, _ total: Int64) -> Void,
                       headers: [String: String] = [:],
                       retryOn401: Bool = true) async throws -> Data {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        comps.path = path
        if !query.isEmpty { comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: comps.url!)
        request.httpMethod = method
        prepareCall(&request)
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.timeoutInterval = 120
        guard let token = tokens?.accessToken else { throw APIError.unauthorized }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let observer = UploadProgressObserver(progress)
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.upload(for: request, fromFile: file, delegate: observer) } catch {
            throw Self.transportError(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, retryOn401 {
            _ = try await refreshTokens()
            return try await uploadFileRaw(method, path, query: query, file: file, contentType: contentType, progress: progress, headers: headers, retryOn401: false)
        }
        guard (200..<300).contains(status) else {
            if let refused = Self.refusedRedirect(response) { throw refused }
            throw Self.serverError(data, status: status, isLocal: isLocal)
        }
        return data
    }

    /// Sends a pre-encoded body (e.g. multipart) with the same auth/refresh handling.
    func sendRaw<T: Decodable>(_ method: String, _ path: String, body: Data, contentType: String,
                               retryOn401: Bool = true) async throws -> T {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        comps.path = path
        var request = URLRequest(url: comps.url!)
        request.httpMethod = method
        prepareCall(&request)
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let token = tokens?.accessToken else { throw APIError.unauthorized }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.upload(for: request, from: body) } catch {
            throw Self.transportError(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, retryOn401 {
            _ = try await refreshTokens()
            return try await sendRaw(method, path, body: body, contentType: contentType, retryOn401: false)
        }
        guard (200..<300).contains(status) else {
            if let refused = Self.refusedRedirect(response) { throw refused }
            throw Self.serverError(data, status: status, isLocal: isLocal)
        }
        do { return try Self.decoder.decode(DataEnvelope<T>.self, from: data).data } catch {
            throw APIError.decoding("\(method) \(path): \(error)")
        }
    }

    /// A failed request: `CancellationError` when it was cancelled (the view that asked went
    /// away, or the task was cancelled), else `.transport`. A cancelled request is not a server
    /// that cannot be reached, and must not be shown as one ("Kunde inte nå servern").
    static func transportError(_ error: Error) -> Error {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return CancellationError() }
        return APIError.transport(error.localizedDescription)
    }

    private struct DataEnvelope<T: Decodable>: Decodable { let data: T }
    private struct ErrorEnvelope: Decodable {
        let error: String
        let code: String?
        /// With `code: "missing_key"` and `"provider_error"`: the provider.
        let provider: String?
        /// With `code: "not_available"`: the entry of the hidden-until-tried list.
        let id: String?
        /// With `code: "media_format_refused"`: what ffmpeg says the file is.
        let format: String?
        /// With `code: "film_not_readable"`: what is wrong with the file.
        let reason: String?
        /// With `code: "not_found"`: the kind of thing.
        let what: String?
        /// With `code: "internal_error"`: the failure's own words.
        let detail: String?
        /// What is missing, by its id in the register of what may need installing (2026-11-20).
        let requirement: String?
        /// With `code: "not_found"`, `what: "media"`: the request field (a canvas: the place in the node).
        let field: String?
        /// With a canvas save refused for a file the user cannot reach: the first node, and every one.
        let nodeId: String?
        let nodeIds: [String]?

        private enum CodingKeys: String, CodingKey { case error, code, provider, id, format, reason, what, detail, requirement, field, nodeId, nodeIds }

        /// Only `error` has to be there and be a text; a field of another type is left out
        /// (an older server's `error` beside a `reason` that is an object must still be read).
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            error = try c.decode(String.self, forKey: .error)
            func text(_ key: CodingKeys) -> String? { (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil }
            code = text(.code); provider = text(.provider); id = text(.id); format = text(.format)
            reason = text(.reason); what = text(.what); detail = text(.detail); requirement = text(.requirement)
            field = text(.field); nodeId = text(.nodeId)
            nodeIds = (try? c.decodeIfPresent([String].self, forKey: .nodeIds)) ?? nil
        }
    }

    /// A refused request as the error to throw: the server's own `error` text as `message`, and
    /// its `code` with what came beside it as `answer` (nil when the server sent no code).
    ///
    /// `isLocal`: whether the answer is from Flimmer's own helper; a missing key is then added
    /// in the app's settings, otherwise in the workspace's.
    static func serverError(_ data: Data, status: Int, isLocal: Bool = false) -> APIError {
        guard let envelope = try? decoder.decode(ErrorEnvelope.self, from: data) else {
            return .server(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
        }
        let answer = envelope.code.map {
            ServerAnswer(code: $0, isLocal: isLocal, provider: envelope.provider, id: envelope.id, format: envelope.format,
                         reason: envelope.reason, what: envelope.what, detail: envelope.detail, requirement: envelope.requirement,
                         field: envelope.field, nodeId: envelope.nodeId, nodeIds: envelope.nodeIds)
        }
        return .server(status: status, message: envelope.error, answer: answer)
    }

    /// What the user is shown for a refused request: the app's own text for the server's code,
    /// in the app's language, and the server's `error` for an answer without a code or with a
    /// code this version does not know.
    static func errorMessage(_ data: Data, status: Int, isLocal: Bool = false) -> String {
        serverError(data, status: status, isLocal: isLocal).localizedDescription
    }

    private func send<T: Decodable, B: Encodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: B?,
        authorized: Bool = true, unwrapData: Bool = true, retryOn401: Bool = true, timeout: TimeInterval? = nil
    ) async throws -> T {
        #if DEBUG
        // A Debug run with an injected model catalog never starts paid work on the server: the
        // request is not even built (`DebugModelCatalog`).
        if DebugModelCatalog.stops(method: method, path: path) { throw DebugModelCatalog.Stopped() }
        #endif
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        comps.path = path
        if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: comps.url!)
        request.httpMethod = method
        prepareCall(&request)
        if let timeout { request.timeoutInterval = timeout }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.encoder.encode(body)
        }
        if authorized {
            guard let token = tokens?.accessToken else { throw APIError.unauthorized }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.transportError(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 401, authorized, retryOn401 {
            _ = try await refreshTokens()
            return try await send(method, path, query: query, body: body, authorized: true,
                                  unwrapData: unwrapData, retryOn401: false, timeout: timeout)
        }
        guard (200..<300).contains(status) else {
            if status == 401 { throw APIError.unauthorized }
            if let refused = Self.refusedRedirect(response) { throw refused }
            // DELETE /api/assets/:id refused while the asset is used: the uses come along.
            if status == 409, let inUse = AssetInUseError.decode(data) { throw inUse }
            throw Self.serverError(data, status: status, isLocal: isLocal)
        }
        do {
            if unwrapData { return try Self.decoder.decode(DataEnvelope<T>.self, from: data).data }
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding("\(method) \(path): \(error)")
        }
    }
}

/// Reports a download task's progress. Both ways a task can tell are used (the delegate
/// callback and the task's own byte counts), since which one fires depends on how the session
/// was made.
/// The bytes an upload has sent (`uploadFileRaw`), with the same redirect rule as a download.
final class UploadProgressObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Int64, Int64) -> Void

    init(_ report: @escaping @Sendable (Int64, Int64) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        report(totalBytesSent, max(totalBytesExpectedToSend, totalBytesSent))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let sent = task.currentRequest ?? task.originalRequest
        completionHandler(RedirectGuard.refusal(policy: .sameOrigin, sent: sent, to: request.url) == nil ? request : nil)
    }
}

final class DownloadProgressObserver: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let report: @Sendable (Int64, Int64?) -> Void
    private let lock = NSLock()
    private var observation: NSKeyValueObservation?

    init(_ report: @escaping @Sendable (Int64, Int64?) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let observation = task.observe(\.countOfBytesReceived) { [report] task, _ in
            let total = task.countOfBytesExpectedToReceive
            report(task.countOfBytesReceived, total > 0 ? total : nil)
        }
        lock.withLock { self.observation = observation }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        report(totalBytesWritten, totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

    /// A task's own delegate is asked before the session's, so the redirect rule is repeated
    /// here (Networking/SecretSession.swift): a download with the token follows a redirect on
    /// its own host only, and none from the local helper.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let sent = task.currentRequest ?? task.originalRequest
        completionHandler(RedirectGuard.refusal(policy: .sameOrigin, sent: sent, to: request.url) == nil ? request : nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.withLock { observation = nil }
    }
}
