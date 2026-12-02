import Foundation
import Testing
@testable import SparkKit

// Siblings never talk to Flimmer's local helper. In local mode Flimmer fetches media from the
// helper itself (with the one-time secret) and hands Glimmer and Jämmer the bytes; nothing it
// sends them holds the helper's address, the secret or a session token.
//
// The helper here is a fake on a loopback port that guards its routes as the real one does
// (videoproducer `server/src/local/security.ts`); Jämmer is the fake from SiblingTests. Nothing
// reaches the real apps or a server, and no request carries allowPaid: true.

/// A local helper on a free loopback port: every request needs the secret in `X-Flimmer-Secret`
/// (or, for GET/HEAD of media, the cookie), and one with `Origin` is refused.
final class FakeLocalHelper: Sendable {
    static let accessToken = "access-token-of-the-local-session-0123456789"
    static let refreshToken = "refresh-token-of-the-local-session-0123456789"

    actor State {
        var uploads: [(fields: [String: String], fileName: String, bytes: Data)] = []
        var patches: [String: [JSONValue]] = [:]
        var refused: [AgentHTTPRequest] = []
        func upload(_ part: (fields: [String: String], fileName: String, file: Data)) -> Int {
            uploads.append((part.fields, part.fileName, part.file))
            return uploads.count
        }
        func patch(_ id: String, _ body: JSONValue) { patches[id, default: []].append(body) }
        func refuse(_ r: AgentHTTPRequest) { refused.append(r) }
    }

    let server: AgentHTTPServer
    let endpoint: LocalServerEndpoint
    let log: RequestLog
    let state: State

    private init(server: AgentHTTPServer, endpoint: LocalServerEndpoint, log: RequestLog, state: State) {
        self.server = server
        self.endpoint = endpoint
        self.log = log
        self.state = state
    }

    static func start(secret: String = LocalServer.makeSecret(), media: [String: Data]) async throws -> FakeLocalHelper {
        let log = RequestLog()
        let state = State()
        let refusal: @Sendable (Int, String) -> AgentHTTPResponse = { status, code in
            .json(.object(["error": "refused", "code": .string(code)]), status: status)
        }
        let server = AgentHTTPServer(handler: TestServerMark.marking { r, _ in
            await log.add(r)
            // The guard, as in the real helper.
            if r.header("origin") != nil { await state.refuse(r); return refusal(403, "web_origin") }
            let isMedia = (r.method == "GET" || r.method == "HEAD") && (r.target.hasPrefix("/uploads/") || r.target.hasPrefix("/api/assets/"))
            let cookie = r.header("cookie")?.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                .first { $0.hasPrefix("\(LocalServerEndpoint.secretCookie)=") }?.dropFirst(LocalServerEndpoint.secretCookie.count + 1)
            guard r.header("x-flimmer-secret") == secret || (isMedia && cookie.map(String.init) == secret) else {
                await state.refuse(r)
                return refusal(401, "bad_secret")
            }
            let json = (try? JSONDecoder().decode(JSONValue.self, from: r.body)) ?? .null
            switch (r.method, r.path) {
            case ("POST", "/local/session"):
                return .json(.object(["user": .object(["id": "u1", "email": "local@flimmer.local", "name": "Jag"]),
                                      "tokens": .object(["accessToken": .string(accessToken), "refreshToken": .string(refreshToken)])]))
            case ("GET", let path) where media[path] != nil:
                return AgentHTTPResponse(status: 200, contentType: "audio/wav", body: media[path]!)
            case ("POST", "/api/projects/p1/audio/upload"):
                guard r.header("authorization") == "Bearer \(accessToken)" else { return refusal(401, "no_session") }
                let part = FakeAudioServer.multipart(r.body)
                let n = await state.upload(part)
                return .json(.object(["data": .object([
                    "id": .string("take-\(n)"), "projectId": "p1", "url": .string("/uploads/audio/take-\(n).wav"), "filename": .string("take-\(n).wav"),
                    "originalName": .string(part.fileName), "duration": 0.2, "startTime": 0, "endTime": 0.2, "timelineOffset": 0,
                    "sceneId": part.fields["sceneId"].map(JSONValue.string) ?? .null,
                    "sourceTrackId": part.fields["sourceTrackId"].map(JSONValue.string) ?? .null,
                ])]), status: 201)
            case ("PATCH", let path) where path.hasPrefix("/api/projects/p1/audio/"):
                await state.patch(String(path.dropFirst("/api/projects/p1/audio/".count)), json)
                return .json(.object(["data": .object(["ok": true])]))
            default:
                return .json(.object(["error": .string("No route \(r.method) \(r.path)")]), status: 404)
            }
        })
        let port = try await server.start(portList: Array(try TestPorts.block(3)))
        return FakeLocalHelper(server: server, endpoint: LocalServerEndpoint(port: Int(port), secret: secret), log: log, state: state)
    }

    func stop() { server.stop() }

    /// Everything of this helper that must never be in a request to a sibling.
    var privateValues: [String] {
        ["127.0.0.1:\(endpoint.port)", "localhost:\(endpoint.port)", endpoint.secret, Self.accessToken, Self.refreshToken]
    }
}

/// A session with no cookie storage and no cache: what goes out is what the request says.
private func plainSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCache = nil
    return URLSession(configuration: config)
}

/// The whole of a request as a sibling received it: target, headers and body, percent-decoded too.
private func everything(_ r: AgentHTTPRequest) -> String {
    let head = "\(r.method) \(r.target)\n" + r.headers.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
    let body = String(decoding: r.body, as: UTF8.self)
    return head + "\n" + (r.target.removingPercentEncoding ?? "") + "\n" + body + "\n" + body.replacingOccurrences(of: "\\/", with: "/")
}

@Suite(.serialized) struct SiblingLocalModeTests {
    /// The pilot round trip with Flimmer in local mode: clip → Jämmer → new take, where the
    /// clip comes from the helper and the take goes back to it.
    @Test func roundTripInLocalMode_theSiblingGetsBytesAndNothingOfTheHelper() async throws {
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let helper = try await FakeLocalHelper.start(media: ["/uploads/audio/orig.wav": try Data(contentsOf: source)])
        defer { helper.stop() }
        let state = FakeJammerState()
        let jammer = try await startFakeJammer(state)
        defer { jammer.stop() }

        // The app's client as local mode makes it: the secret on every request, the session in memory.
        let api = APIClient.local(helper.endpoint, session: plainSession())
        _ = try await api.localSession()
        let privacy = SiblingPrivacy()
        privacy.protect(helper.endpoint)
        privacy.set([FakeLocalHelper.accessToken, FakeLocalHelper.refreshToken], for: "session")

        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [jammer.port])
        let directory = SiblingDirectory.forTests(privacy: privacy)
        let tools = SiblingToolSet(sibling, try await directory.client(for: sibling).operations())
        let media = plainSession()
        let roundTrip = SiblingRoundTrip(editing: api, projectId: "p1", directory: directory) { track in
            (try await api.downloadAudio(track, session: media), true)
        }
        let calls = [SiblingCall(id: "c1", tool: "jammer_gain", args: ["db": 6]),
                     SiblingCall(id: "c2", tool: "jammer_restore", args: ["id": "selected-clip", "kind": "dehum"])]
        let outcome = await roundTrip.run(calls, tools: tools, clip: original(), allowPaid: false) { _ in }

        // It worked: Jämmer got the clip's audio, and its export is the new take at the helper.
        #expect(outcome.results.map(\.id) == ["c1", "c2"], "\(outcome.summary)")
        #expect(outcome.results[0].result["status"] == "done" && outcome.results[1].result["job"]?["status"] == "done", "\(outcome.summary)")
        let take = try #require(outcome.take)
        let opened = await state.opened
        #expect(opened.count == 1)
        let header = try #require(ClipAudio.header(of: opened[0].body))
        #expect(header.bitsPerSample == 24 && header.sampleRate == 22_050, "the audio itself arrived, as a WAV")
        let uploads = await helper.state.uploads
        #expect(uploads.count == 1 && uploads[0].bytes == opened[0].body, "what Jämmer exported went back to the helper")
        #expect(uploads[0].fields["sourceTrackId"] == "orig-1")
        #expect(take.newTrack.id == "take-1")
        #expect(await helper.state.patches["take-1"]?.count == 1, "the take was placed")
        #expect(await helper.state.patches["orig-1"]?.first?["volume"] == 0, "the original was muted")

        // The sibling's request log: bytes and names, nothing of the helper.
        let received = await jammer.log.requests
        #expect(received.count >= 5)
        for r in received {
            let all = everything(r)
            for value in helper.privateValues {
                #expect(!all.localizedCaseInsensitiveContains(value), "\(r.method) \(r.path) holds something of the helper")
                #expect(r.body.range(of: Data(value.utf8)) == nil, "\(r.method) \(r.path): in the body")
            }
            #expect(r.header("x-flimmer-secret") == nil && r.header("cookie") == nil && r.header("authorization") == nil, "\(r.path)")
            #expect(!all.contains("/uploads/"), "\(r.method) \(r.path): not even the path of the media")
            #expect(r.header("host") == "127.0.0.1:\(jammer.port)")
            #expect(r.header("x-sibling") == "flimmer" && r.header("origin") == nil)
        }

        // The helper's side: only Flimmer came, always with the secret, never as a sibling.
        let atHelper = await helper.log.requests
        #expect(await helper.state.refused.isEmpty, "every request to the helper carried the secret")
        #expect(atHelper.contains { $0.method == "GET" && $0.path == "/uploads/audio/orig.wav" }, "Flimmer fetched the clip itself")
        for r in atHelper {
            #expect(r.header("x-flimmer-secret") == helper.endpoint.secret, "\(r.method) \(r.path)")
            #expect(r.header("x-sibling") == nil && r.header("x-jammer-agent") == nil && r.header("origin") == nil, "\(r.method) \(r.path)")
        }
    }

    /// What a sibling would get if it tried: the helper refuses requests with the headers
    /// siblings send, and the app's own client does not leak the secret to another address.
    @Test func theSecretGoesToTheHelperOnly() async throws {
        let helper = try await FakeLocalHelper.start(media: ["/uploads/audio/orig.wav": Data("RIFF".utf8)])
        defer { helper.stop() }
        let other = try await FakeSibling.start(appName: "Someone else")
        defer { other.stop() }
        let api = APIClient.local(helper.endpoint, session: plainSession())

        // On the helper: with the header.
        let own = api.mediaRequest(for: try #require(api.resolveMediaURL("/uploads/audio/orig.wav")))
        #expect(own.value(forHTTPHeaderField: "X-Flimmer-Secret") == helper.endpoint.secret)
        // Anywhere else, also another port on this Mac or `localhost` for the same port: without.
        for elsewhere in ["http://127.0.0.1:\(other.port)/uploads/audio/orig.wav", "http://localhost:\(helper.endpoint.port)/uploads/a.wav",
                          "https://127.0.0.1:\(helper.endpoint.port)/uploads/a.wav", "https://example.com/uploads/a.wav"] {
            let request = api.mediaRequest(for: try #require(URL(string: elsewhere)))
            #expect(request.allHTTPHeaderFields?.isEmpty ?? true, "\(elsewhere)")
        }
        // A stored address that names another port on this Mac under /uploads/ is one of the
        // helper's own files (OwnMediaAddress): it is fetched from the helper, and the program
        // on the other port gets no request at all.
        let stored = "http://127.0.0.1:\(other.port)/uploads/audio/orig.wav"
        #expect(api.resolveMediaURL(stored)?.absoluteString == "http://127.0.0.1:\(helper.endpoint.port)/uploads/audio/orig.wav")
        var track = AudioTrack(id: "t", projectId: "p1", url: stored, duration: 1)
        track.originalName = "x.wav"
        let fetched = try await api.downloadAudio(track, session: plainSession())
        try? FileManager.default.removeItem(at: fetched)
        #expect(await other.log.requests.isEmpty, "nothing was asked of the other program")
        // An address on this Mac that is NOT under /uploads/ is another program's (a ComfyUI):
        // it is fetched as written, and carries neither the secret nor the cookie.
        _ = try? await plainSession().data(for: api.mediaRequest(for: try #require(api.resolveMediaURL("http://127.0.0.1:\(other.port)/view?filename=x.png"))))
        let elsewhere = await other.log.requests
        #expect(elsewhere.count == 1 && elsewhere[0].header("x-flimmer-secret") == nil && elsewhere[0].header("cookie") == nil)

        // The media cookies, in a real cookie store: sent to the helper's media paths, not to
        // its API, and not to another port.
        let config = URLSessionConfiguration.ephemeral
        let storage = try #require(config.httpCookieStorage)
        helper.endpoint.installMediaCookies(in: storage)
        let withCookies = URLSession(configuration: config)
        for url in ["http://127.0.0.1:\(helper.endpoint.port)/uploads/audio/orig.wav", "http://127.0.0.1:\(helper.endpoint.port)/local/status",
                    "http://127.0.0.1:\(helper.endpoint.port)/api/projects", "http://127.0.0.1:\(other.port)/uploads/audio/orig.wav",
                    "http://127.0.0.1:\(other.port)/api/v1/status", "http://127.0.0.1:\(other.port)/api/assets/1/file"] {
            _ = try await withCookies.data(from: try #require(URL(string: url)))
        }
        let cookieAt = { (requests: [AgentHTTPRequest], path: String) in requests.last { $0.path == path }?.header("cookie") }
        let atHelper = await helper.log.requests
        #expect(cookieAt(atHelper, "/uploads/audio/orig.wav")?.contains(helper.endpoint.secret) == true, "media: the cookie is there")
        #expect(cookieAt(atHelper, "/local/status") == nil && cookieAt(atHelper, "/api/projects") == nil, "not on the API")
        for r in await other.log.requests.dropFirst() {
            #expect(r.header("cookie") == nil, "\(r.path): the secret cookie went to another program")
        }
        #expect(await helper.state.refused.map(\.path).sorted() == ["/api/projects", "/local/status"], "the cookie alone opens nothing but media")
    }

    /// The gate itself: whatever builds a request to a sibling, one that holds the helper's
    /// address, its secret or a session token is not sent.
    @Test func aRequestThatHoldsSomethingOfTheHelperIsNotSent() async throws {
        let state = FakeJammerState()
        let jammer = try await startFakeJammer(state)
        defer { jammer.stop() }
        let endpoint = LocalServerEndpoint(port: 51_234, secret: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
        let privacy = SiblingPrivacy()
        privacy.protect(endpoint)
        privacy.set(["session-access-token-0123456789"], for: "session")
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [jammer.port])
        let client = SiblingClient(sibling: sibling, port: jammer.port, privacy: privacy)
        let before = await jammer.log.requests.count

        // As an assistant might: the address of a clip, as a step's parameter or a document's name.
        let leaks: [[String: JSONValue]] = [
            ["url": "http://127.0.0.1:51234/uploads/audio/orig.wav"],
            ["source": "HTTP://LOCALHOST:51234/api/assets/1/file"],
            ["note": .string("hämta från 127.0.0.1:51234 med \(endpoint.secret)")],
            ["nested": .object(["list": .array([.string(endpoint.secret)])])],
            ["token": "Bearer session-access-token-0123456789"],
        ]
        for params in leaks {
            await #expect(throws: SiblingError.self) {
                _ = try await client.runSteps(documentId: "doc-1", [SiblingStep(op: "gain", params: params)], allowPaid: false)
            }
        }
        await #expect(throws: SiblingError.self) {
            _ = try await client.openDocument(wav: Data("RIFF".utf8), name: "http://127.0.0.1:51234/uploads/audio/orig.wav")
        }
        await #expect(throws: SiblingError.self) {
            _ = try await client.openDocument(wav: Data("RIFF … \(endpoint.secret) …".utf8), name: "Repliken")
        }
        await #expect(throws: SiblingError.self) { _ = try await client.send("GET", "/api/v1/documents", query: ["from": "localhost:51234"]) }
        #expect(await jammer.log.requests.count == before, "none of them left Flimmer")

        // The error names the kind of thing, never the value.
        do {
            _ = try await client.runSteps(documentId: "doc-1", [SiblingStep(op: "gain", params: leaks[2])], allowPaid: false)
            Issue.record("should have thrown")
        } catch let error as SiblingError {
            guard case .privateData(let to, _) = error else { Issue.record("\(error)"); return }
            #expect(to == sibling)
            let text = error.localizedDescription
            #expect(text.contains("Jämmer") && !text.contains(endpoint.secret) && !text.contains("51234"))
        }

        // Ordinary requests pass, also ones that mention a loopback address that is not the helper's.
        _ = try await client.runSteps(documentId: "doc-1", [SiblingStep(op: "gain", params: ["db": 6, "note": "http://127.0.0.1:9002/flimmer"])], allowPaid: false)
        _ = try await client.openDocument(wav: Data("RIFF".utf8), name: "Flimmer – Repliken")
        #expect(await jammer.log.requests.count == before + 2)

        // Headers that belong to the helper or to the session never go, protected values or not.
        var request = URLRequest(url: client.baseURL)
        try SiblingPrivacy().check(request, to: sibling)
        for header in ["X-Flimmer-Secret", "Authorization", "Cookie"] {
            request = URLRequest(url: client.baseURL)
            request.setValue("x", forHTTPHeaderField: header)
            #expect(throws: SiblingError.self) { try SiblingPrivacy().check(request, to: sibling) }
        }

        // When the app turns to a server, the helper's values are forgotten.
        privacy.forgetLocalHelper()
        _ = try await client.runSteps(documentId: "doc-1", [SiblingStep(op: "gain", params: leaks[0])], allowPaid: false)
    }

    /// `GET /api/v1/status` on Flimmer's own agent API, which siblings call: no helper address.
    @Test func theAgentStatusDoesNotNameTheLocalHelper() {
        #expect(AppMode.statusServerURL(.local, serverURL: "http://127.0.0.1:51234") == .null)
        #expect(AppMode.statusServerURL(.local, serverURL: "https://flimmer.example") == .null)
        #expect(AppMode.statusServerURL(.server, serverURL: "https://flimmer.example") == "https://flimmer.example")
        #expect(AppMode.statusServerURL(.server, serverURL: "") == .null)
        #expect(AppMode.statusServerURL(nil, serverURL: "https://flimmer.example") == .null)
    }
}
