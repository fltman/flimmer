import Foundation
import Network
import Testing
@testable import SparkKit

// A SECRET NEVER FOLLOWS A REDIRECT (Sources/SparkKit/Networking/SecretSession.swift).
//
// Two listeners on 127.0.0.1 with real `URLSession` requests between them, so what is asserted
// is what URLSession really does with a redirect and our delegate: `first` is the server (or
// the local helper) and answers with whatever redirect a test asks for; `second` is the other
// place, and records every request it receives with its headers. "Another host" on one Mac is
// `localhost` against `127.0.0.1`: two names, the same machine. Nothing leaves this Mac and no
// name server is asked.

/// A listener on 127.0.0.1, at a port of its own from TestPorts, that answers every request with `answer`.
/// Every answer carries the server's mark and `Cache-Control: no-store` (TestServerMark).
final class LoopbackListener: @unchecked Sendable {
    struct Seen: Sendable { let method: String; let path: String; let headers: [String: String] }
    typealias Answer = @Sendable (Seen) -> (status: Int, headers: [String: String], body: String)
    /// An answer with a body of bytes (a film, served in ranges).
    typealias BytesAnswer = @Sendable (Seen) -> (status: Int, headers: [String: String], body: Data)

    private let listener: NWListener
    private let lock = NSLock()
    private var requests: [Seen] = []
    let port: Int
    /// What its answers carry in `X-Flimmer-Test-Server`.
    let mark: String
    var seen: [Seen] { lock.withLock { requests } }

    convenience init(_ answer: @escaping Answer) async throws {
        try await self.init(bytes: { seen in let reply = answer(seen); return (reply.status, reply.headers, Data(reply.body.utf8)) })
    }

    init(bytes answer: @escaping BytesAnswer) async throws {
        // The handler reaches self only once init is done: a box it reads at each connection.
        let owner = Owner()
        let id = TestServerMark.nextID()
        let (listener, port) = try await TestPorts.listener { listener in
            listener.newConnectionHandler = { connection in
                connection.start(queue: .global())
                owner.value?.read(connection, Data(), answer)
            }
        }
        self.listener = listener
        self.port = Int(port)
        self.marks = TestServerMark.fields(id: id, port: Int(port))
        self.mark = TestServerMark.value(id: id, port: Int(port))
        owner.value = self
    }

    private let marks: [String: String]

    private final class Owner: @unchecked Sendable {
        private let lock = NSLock()
        private weak var held: LoopbackListener?
        var value: LoopbackListener? {
            get { lock.withLock { held } }
            set { lock.withLock { held = newValue } }
        }
    }

    private func read(_ connection: NWConnection, _ buffer: Data, _ answer: @escaping BytesAnswer) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if complete || error != nil { connection.cancel() } else { self?.read(connection, buffer, answer) }
                return
            }
            let lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let first = lines.first?.split(separator: " ") ?? []
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            let seen = Seen(method: first.first.map(String.init) ?? "", path: first.dropFirst().first.map(String.init) ?? "", headers: headers)
            self?.lock.withLock { self?.requests.append(seen) }
            let reply = answer(seen)
            var text = "HTTP/1.1 \(reply.status) X\r\nContent-Length: \(reply.body.count)\r\nConnection: close\r\n"
            for (name, value) in reply.headers { text += "\(name): \(value)\r\n" }
            for (name, value) in self?.marks ?? [:] where reply.headers[name] == nil { text += "\(name): \(value)\r\n" }
            text += "\r\n"
            // A HEAD answer says the length and carries no body.
            let wire = Data(text.utf8) + (seen.method == "HEAD" ? Data() : reply.body)
            connection.send(content: wire, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    func stop() { listener.cancel() }
}

@Suite struct SecretSessionTests {
    static let token = "session-token-that-must-stay-home-0123456789"
    static let secret = String(repeating: "h", count: 64)
    static let json = ["Content-Type": "application/json"]

    /// The header a test marks its own requests with (`mark`).
    static let markHeader = "X-Flimmer-Test-Mark"

    /// A client with a session token, on the session the app would give it.
    static func client(_ port: Int, local: Bool = false, mark: String? = nil) async -> APIClient {
        var headers = local ? [LocalServerEndpoint.secretHeader: secret] : [:]
        if let mark { headers[markHeader] = mark }
        let api = APIClient(baseURL: URL(string: "http://127.0.0.1:\(port)")!, tokenStore: InMemoryTokenStore(),
                            extraHeaders: headers)
        await api.adopt(AuthTokens(accessToken: token, refreshToken: "refresh-\(token)"))
        return api
    }

    /// Why `first` saw none of the test's requests to `path` (the cache, the mark, the listeners).
    static func explain(_ first: LoopbackListener, _ second: LoopbackListener, _ path: String, _ session: URLSession) -> String {
        TestServerMark.explain(URL(string: "http://127.0.0.1:\(first.port)\(path)")!, session: session, expected: first.mark,
                               ports: [first.port, second.port], what: "SecretSessionTests")
    }

    static func carriesASecret(_ seen: LoopbackListener.Seen) -> Bool {
        let all = seen.headers.map { "\($0.key): \($0.value)" }.joined(separator: "\n") + seen.path
        return all.contains(token) || all.contains(secret) || seen.headers["authorization"] != nil
            || seen.headers["cookie"] != nil || seen.headers["x-flimmer-secret"] != nil
    }

    // MARK: The rule

    @Test func theDecision() {
        func request(_ url: String, _ headers: [String: String] = [:]) -> URLRequest {
            var r = URLRequest(url: URL(string: url)!)
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            return r
        }
        func to(_ s: String) -> URL { URL(string: s)! }
        let bearer = ["Authorization": "Bearer t"]
        let server = request("https://flimmer.example/api/x", bearer)
        // The same host: followed.
        #expect(RedirectGuard.refusal(policy: .sameOrigin, sent: server, to: to("https://flimmer.example/uploads/a.png")) == nil)
        #expect(RedirectGuard.refusal(policy: .sameOrigin, sent: request("http://flimmer.example/api/x", bearer), to: to("https://flimmer.example/api/x")) == nil,
                "up to https on the same host")
        // Another host, a look-alike, a user name trick, a number.
        for other in ["https://evil.example/x", "https://flimmer.example.evil.example/x", "https://flimmer.example@evil.example/x",
                      "https://sub.flimmer.example/x", "https://93.184.216.34/x"] {
            #expect(RedirectGuard.refusal(policy: .sameOrigin, sent: server, to: to(other)) == .otherHost, "\(other)")
        }
        // Down to http.
        #expect(RedirectGuard.refusal(policy: .sameOrigin, sent: server, to: to("http://flimmer.example/api/x")) == .httpsToHttp)
        #expect(RedirectGuard.refusal(policy: .sameOrigin, sent: request("wss://flimmer.example/ws", bearer), to: to("ws://flimmer.example/ws")) == .httpsToHttp)
        // Loopback: another port is another program.
        let dev = request("http://localhost:3001/api/x", bearer)
        #expect(RedirectGuard.refusal(policy: .sameOrigin, sent: dev, to: to("http://localhost:3001/uploads/a.png")) == nil)
        #expect(RedirectGuard.refusal(policy: .sameOrigin, sent: dev, to: to("http://localhost:4000/x")) == .otherLoopbackPort)
        #expect(RedirectGuard.refusal(policy: .sameOrigin, sent: request("http://127.0.0.1:3001/x", bearer), to: to("http://127.0.0.1/x")) == .otherLoopbackPort)
        // The local helper: nothing, whatever the session's policy.
        let helper = request("http://127.0.0.1:5123/api/x", [LocalServerEndpoint.secretHeader: Self.secret])
        for policy in [RedirectPolicy.never, .sameOrigin, .sameOriginWhenSecret] {
            #expect(RedirectGuard.refusal(policy: policy, sent: helper, to: to("http://127.0.0.1:5123/uploads/a.png")) == .localHelper)
        }
        #expect(RedirectGuard.refusal(policy: .never, sent: request("http://127.0.0.1:5123/health"), to: to("http://127.0.0.1:5123/x")) == .policyNever)
        // The media session: a request with nothing of ours may go where it is sent; one with a secret may not.
        #expect(RedirectGuard.refusal(policy: .sameOriginWhenSecret, sent: request("https://pictures.example/a"), to: to("https://cdn.example/a")) == nil)
        #expect(RedirectGuard.refusal(policy: .sameOriginWhenSecret, sent: request("https://flimmer.example/a", bearer), to: to("https://cdn.example/a")) == .otherHost)
        #expect(RedirectGuard.refusal(policy: .sameOriginWhenSecret, sent: request("https://flimmer.example/a", ["Cookie": "x=1"]), to: to("http://flimmer.example/a")) == .httpsToHttp)
        #expect(RedirectGuard.refusal(policy: .sameOrigin, sent: server, to: nil) == .notAnAddress)
    }

    // MARK: A server's session token

    /// Only this test's own requests are counted: each round's client sends a mark header of its
    /// own, and the redirect's target carries the mark in its path (so a followed request is
    /// counted whatever headers URLSession carries on). A request from anything else on the Mac
    /// that reached one of these ports (another test's client, 2026-11-26) is not this test's.
    ///
    /// The request's path is the round's own too (`/api/workspaces/<mark>`): the app's session
    /// keeps a 301 or a 308 in the disk cache for good, and an earlier run's 308 for
    /// http://127.0.0.1:21391/api/workspaces answered this test in a later run, whose server had
    /// the same port and was never asked (flake2, TestServerMark).
    @Test func aRedirectToAnotherHostOrPortIsNotFollowedAndTheTokenStaysHome() async throws {
        let second = try await LoopbackListener { _ in (200, Self.json, #"{"data":[]}"#) }
        defer { second.stop() }
        for (status, host) in [(301, "localhost"), (302, "localhost"), (307, "127.0.0.1"), (308, "127.0.0.1")] {
            let mark = UUID().uuidString
            let target = "http://\(host):\(second.port)/api/x/\(mark)", shown = "\(host):\(second.port)"
            func ours(_ seen: LoopbackListener.Seen) -> Bool { seen.headers[Self.markHeader.lowercased()] == mark || seen.path.contains(mark) }
            let first = try await LoopbackListener { _ in (status, ["Location": target], "") }
            defer { first.stop() }
            let api = await Self.client(first.port, mark: mark)
            let asked = "/api/workspaces/\(mark)"
            await #expect(throws: APIError.redirectRefused(to: shown)) { let _: [String] = try await api.get(asked) }
            let firstSeen = first.seen.filter(ours)
            #expect(firstSeen.count == 1, "\(firstSeen.isEmpty ? Self.explain(first, second, asked, api.secretSession) : "")")
            #expect(firstSeen.first?.headers["authorization"] == "Bearer \(Self.token)")
            #expect(second.seen.filter(ours).isEmpty, "\(status) to \(target): the second place received no request of this test at all")
        }
        #expect(APIError.redirectRefused(to: "evil.example").errorDescription?.contains("evil.example") == true)
    }

    @Test func aRedirectOnTheSameHostIsStillFollowed() async throws {
        let first = try await LoopbackListener { seen in
            seen.path == "/api/assets/a1/file" ? (302, ["Location": "/uploads/a1.json"], "") : (200, Self.json, #"{"data":["the file"]}"#)
        }
        defer { first.stop() }
        let api = await Self.client(first.port)
        let answer: [String] = try await api.get("/api/assets/a1/file")
        #expect(answer == ["the file"])
        #expect(first.seen.map(\.path) == ["/api/assets/a1/file", "/uploads/a1.json"])
        // What the followed request carries is URLSession's own doing; the guard strips nothing.
        // Recorded here so that a change in it is noticed: the token is NOT carried on.
        #expect(first.seen.last?.headers["authorization"] == Self.followedAuthorization)
    }
    /// What URLSession puts in `Authorization` on a same-host redirect (see the test above).
    static let followedAuthorization: String? = nil

    @Test func uploadsDownloadsAndTheChatStreamAreHeldToTheSameRule() async throws {
        let second = try await LoopbackListener { _ in (200, Self.json, "{}") }
        defer { second.stop() }
        let first = try await LoopbackListener { _ in (307, ["Location": "http://localhost:\(second.port)/elsewhere"], "") }
        defer { first.stop() }
        let api = await Self.client(first.port)
        let refused = APIError.redirectRefused(to: "localhost:\(second.port)")
        await #expect(throws: refused) { _ = try await api.sendRawData("POST", "/api/export", body: Data("{}".utf8), contentType: "application/json") }
        await #expect(throws: refused) { _ = try await api.downloadRaw("POST", "/api/export", body: Data("{}".utf8), contentType: "application/json", progress: { _, _ in }) }
        await #expect(throws: refused) { let _: JSONValue = try await api.sendRaw("POST", "/api/assets/upload", body: Data("x".utf8), contentType: "text/plain") }
        await #expect(throws: refused) { for try await _ in api.streamScriptChatMessage(projectId: "p", message: "hej") {} }
        #expect(first.seen.count == 4)
        #expect(second.seen.isEmpty)
    }

    @Test func aWebSocketHandshakeDoesNotFollowARedirectEither() async throws {
        let second = try await LoopbackListener { _ in (200, [:], "") }
        defer { second.stop() }
        let first = try await LoopbackListener { _ in (302, ["Location": "http://localhost:\(second.port)/ws"], "") }
        defer { first.stop() }
        let api = await Self.client(first.port)
        var request = URLRequest(url: try #require(api.webSocketURL(path: "/ws")))
        request.setValue("Bearer \(Self.token)", forHTTPHeaderField: "Authorization")
        let socket = api.secretSession.webSocketTask(with: request)
        socket.resume()
        await #expect(throws: (any Error).self) { _ = try await socket.receive() }
        socket.cancel(with: .goingAway, reason: nil)
        #expect(first.seen.count == 1)
        #expect(second.seen.isEmpty)
    }

    // MARK: The local helper's secret

    @Test func theLocalHelperIsFollowedNowhereNotEvenOnItsOwnAddress() async throws {
        let second = try await LoopbackListener { _ in (200, Self.json, #"{"data":[]}"#) }
        defer { second.stop() }
        // Only this test's requests are counted (as in the test above): the client's carry the
        // round's mark, the redirect targets carry it in the path, and the helper probe's carry
        // the helper's secret, which only this suite's own listeners ever see.
        for path in ["/uploads/elsewhere", "http://127.0.0.1:\(second.port)/x", "http://localhost:\(second.port)/x"] {
            let mark = UUID().uuidString
            let target = "\(path)/\(mark)"
            func ours(_ seen: LoopbackListener.Seen) -> Bool {
                seen.headers[Self.markHeader.lowercased()] == mark || seen.path.contains(mark) || seen.headers["x-flimmer-secret"] == Self.secret
            }
            let first = try await LoopbackListener { _ in (302, ["Location": target], "") }
            defer { first.stop() }
            let api = await Self.client(first.port, local: true, mark: mark)
            // A path of the round's own: no answer kept in the cache from an earlier run can match it.
            let asked = "/api/workspaces/\(mark)"
            await #expect(throws: APIError.self) { let _: [String] = try await api.get(asked) }
            #expect(first.seen.filter(ours).count == 1,
                    "\(target): nothing was asked for after the redirect\(first.seen.filter(ours).isEmpty ? "\n" + Self.explain(first, second, asked, api.secretSession) : "")")
            #expect(first.seen.filter(ours).first?.headers["x-flimmer-secret"] == Self.secret)
            #expect(second.seen.filter(ours).isEmpty)
            // The helper's own probe (health, shutdown, restore) follows none either.
            let before = first.seen.filter(ours).count
            _ = await HTTPHelperProbe().health(LocalServerEndpoint(port: first.port, secret: Self.secret))
            #expect(first.seen.filter(ours).count == before + 1)
            #expect(second.seen.filter(ours).isEmpty)
        }
    }

    // MARK: Media by address

    @Test func theMediaSessionFollowsAPlainRequestButNotOneWithASecret() async throws {
        let second = try await LoopbackListener { _ in (200, ["Content-Type": "text/plain"], "the picture") }
        defer { second.stop() }
        let first = try await LoopbackListener { _ in (302, ["Location": "http://localhost:\(second.port)/picture"], "") }
        defer { first.stop() }
        let url = URL(string: "http://127.0.0.1:\(first.port)/picture")!
        // Nothing of ours on it: followed, and the other place sees a request without any secret.
        let (data, _) = try await SecretSession.media.data(from: url)
        #expect(String(decoding: data, as: UTF8.self) == "the picture")
        #expect(second.seen.count == 1)
        #expect(second.seen.allSatisfy { !Self.carriesASecret($0) })
        // The helper's secret on it (`mediaRequest` for the client's own server): not followed.
        let api = await Self.client(first.port, local: true)
        let (_, response) = try await SecretSession.media.data(for: api.mediaRequest(for: url))
        #expect(SecretSession.isRefusedRedirect(response))
        #expect(TestServerMark.check(response, expected: first.mark, ports: [first.port, second.port], what: "media, helper's secret") == .ours)
        #expect(second.seen.count == 1, "no second request")
        // A session token on it: not followed to another host.
        var withToken = URLRequest(url: url)
        withToken.setValue("Bearer \(Self.token)", forHTTPHeaderField: "Authorization")
        let (_, again) = try await SecretSession.media.data(for: withToken)
        #expect(SecretSession.isRefusedRedirect(again))
        #expect(TestServerMark.check(again, expected: first.mark, ports: [first.port, second.port], what: "media, session token") == .ours)
        #expect(second.seen.count == 1)
    }

    // MARK: The source

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Every session is made in SecretSession.swift: a new `URLSession(configuration:` or a
    /// `URLSession.shared` anywhere else would be a session without the guard.
    @Test func everySessionIsMadeByTheFactory() throws {
        var files = 0, found: [String] = []
        for folder in ["App/Sources", "Packages/SparkKit/Sources"] {
            for url in SourceCorpus.urls(under: folder) where url.lastPathComponent != "SecretSession.swift" {
                files += 1
                let lines = try SourceCorpus.text(at: url).components(separatedBy: "\n")
                for (index, line) in lines.enumerated() {
                    let code = line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line
                    if code.contains("URLSession(") || code.contains("URLSession.shared") || code.contains("URLSession.init(") {
                        found.append("\(url.lastPathComponent):\(index + 1): \(code.trimmingCharacters(in: .whitespaces))")
                    }
                }
            }
        }
        #expect(files > 200, "both source trees were read (\(files) files)")
        #expect(found == [], "a URLSession made outside Networking/SecretSession.swift has no redirect guard")
        let factory = try String(contentsOf: Self.root.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Networking/SecretSession.swift"), encoding: .utf8)
        #expect(factory.contains("URLSession(configuration: configuration, delegate: RedirectGuard(policy: policy), delegateQueue: nil)"))
    }

    /// Block F: a Flimmer server answers `/uploads` only with the session. A session that does not
    /// share the cookie store (`SecretSession.local`, an `.ephemeral` configuration) has no media
    /// cookie, so a file that resolves a media address (`resolveMediaURL(`) and sends it through
    /// such a session builds the request with `mediaRequest(for:` (which adds Bearer); and no
    /// cookieless session is made for media anywhere (`make(.ephemeral`).
    @Test func mediaFromTheOwnServerOnACookielessSessionGoThroughMediaRequest() throws {
        var files = 0, found: [String] = [], users: [String] = []
        for folder in ["App/Sources", "Packages/SparkKit/Sources"] {
            for url in SourceCorpus.urls(under: folder) where url.lastPathComponent != "SecretSession.swift" {
                files += 1
                let code = try SourceCorpus.text(at: url).components(separatedBy: "\n")
                    .map { line in line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line }.joined(separator: "\n")
                let name = url.lastPathComponent
                if code.contains("make(.ephemeral") || code.contains("make(URLSessionConfiguration.ephemeral") { found.append("\(name): makes an ephemeral session") }
                let cookieless = code.contains("SecretSession.local") || code.contains(".ephemeral")
                guard cookieless, code.contains("resolveMediaURL(") else { continue }
                users.append(name)
                if !code.contains("mediaRequest(for") { found.append("\(name): resolves a media address for a cookieless session without mediaRequest(for:)") }
            }
        }
        #expect(files > 200, "both source trees were read (\(files) files)")
        #expect(found == [])
        #expect(users.contains("AgentMedia.swift"), "media.get is one of them (\(users))")
        let watch = try String(contentsOf: Self.root.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Models/SoundFailureWatch.swift"), encoding: .utf8)
        #expect(watch.contains("api?.mediaRequest(for: url)") && !watch.contains(".ephemeral"), "SoundFailureWatch asks with the session")
    }
}
