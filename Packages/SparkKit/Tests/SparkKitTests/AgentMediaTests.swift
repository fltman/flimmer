import Foundation
import Testing
@testable import SparkKit

// MEDIA ON THE AGENT API (Sources/SparkKit/Agent/AgentMedia.swift): `media.get`, and
// `mediaPath` + `mediaUrl` beside `url`. The "server" is a real listener on 127.0.0.1
// (`LoopbackListener`), so what is asserted is what really goes over HTTP. Nothing leaves
// this Mac.
@Suite struct AgentMediaTests {
    static let shown: Set<String> = ["/uploads/generated/a.png", "/uploads/audio/tone.mp3"]

    private func client(_ port: Int) -> APIClient {
        APIClient(baseURL: URL(string: "http://127.0.0.1:\(port)")!, tokenStore: InMemoryTokenStore())
    }

    /// The agent API with `media.get` served from `server` for a project that shows `shown`.
    private func api(server port: Int, shown: Set<String> = AgentMediaTests.shown, asked: Counter = Counter()) -> AgentAPI {
        let client = client(port)
        return AgentAPI(port: 9002, perform: { _, _ in .object([:]) }, media: { path, range in
            await asked.add()
            return try await AgentMedia.serve(path: path, range: range, shown: shown, api: client)
        })
    }

    actor Counter { var count = 0; func add() { count += 1 } }

    private func get(_ target: String, headers: [String: String] = [:]) -> AgentHTTPRequest {
        let pieces = target.split(separator: "?", maxSplits: 1).map(String.init)
        let query = AgentHTTPParser.parseQuery(pieces.count > 1 ? pieces[1] : nil) ?? [:]
        return AgentHTTPRequest(method: "GET", target: target, path: pieces[0], query: query,
                                headers: ["Host": "127.0.0.1:9002"].merging(headers) { $1 })
    }

    private func error(_ response: AgentHTTPResponse) -> (code: String?, reason: String?, message: String) {
        let json = try? JSONDecoder().decode(JSONValue.self, from: response.body)
        return (json?["error"]?["code"]?.stringValue, json?["error"]?["reason"]?.stringValue, json?["error"]?["message"]?.stringValue ?? "")
    }

    @Test func itIsARegisteredReadOfTheAdvancedTier() throws {
        let op = try #require(AgentOperations.named("media.get"))
        #expect(op.method == .GET && op.path == "/api/v1/media" && op.tier == .advanced && !op.paid && !op.batchable)
        #expect(op.requires == .openProject)
        #expect(op.param("path")?.location == .query && op.param("path")?.required == true)
        #expect(!op.changesData(with: [:]))
    }

    @Test func aRequestWithAnOriginIsRefusedBeforeAnythingIsAsked() async throws {
        let server = try await LoopbackListener { _ in (200, [:], "bytes") }
        defer { server.stop() }
        let asked = Counter()
        let api = api(server: server.port, asked: asked)
        for headers in [["Origin": "https://evil.example"], ["Origin": "http://127.0.0.1:9002"], ["Sec-Fetch-Site": "cross-site"], ["Host": "evil.example"]] {
            let response = await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png", headers: headers))
            #expect(response.status == 403 && error(response).code == "forbidden", "\(headers)")
        }
        #expect(await asked.count == 0)
        #expect(server.seen.isEmpty, "the server was never asked")
    }

    @Test func aPathThatIsNotAnOwnFileIs400() async throws {
        let server = try await LoopbackListener { _ in (200, [:], "bytes") }
        defer { server.stop() }
        let api = api(server: server.port, shown: Self.shown.union(["/uploads/../secrets.json", "/etc/passwd"]))
        for path in ["/uploads/../secrets.json", "/uploads/generated/../../.env", "/uploads/generated/%2e%2e/x.png", "/uploads/generated/%252e%252e/x.png",
                     "/uploads/a\\..\\b", "/uploads//a.png", "/uploads/./a.png", "/etc/passwd", "uploads/generated/a.png", "/api/auth/me",
                     "http://127.0.0.1:1/uploads/generated/a.png", "https://other.example/uploads/a.png", "//other.example/uploads/a.png",
                     "/uploads/generated/a.png?x=1", "/uploads/generated/a.png#f", "/uploads/"] {
            var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
            let response = await api.handle(get("/api/v1/media?path=\(path.addingPercentEncoding(withAllowedCharacters: allowed)!)"))
            #expect(response.status == 400 && error(response).code == "bad_request", "\(path): \(response.status)")
        }
        // No path at all, and a parameter the operation does not know.
        #expect(await api.handle(get("/api/v1/media")).status == 400)
        #expect(await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png&download=1")).status == 400)
        #expect(server.seen.isEmpty, "nothing was asked of the server")
    }

    @Test func aWholeFileComesWithItsTypeAndARangeIs206WithItsContentRange() async throws {
        let bytes = "0123456789abcdefghij"
        let server = try await LoopbackListener { seen in
            guard seen.path == "/uploads/generated/a.png" else { return (404, [:], "") }
            if seen.method == "HEAD" { return (200, ["Content-Type": "image/png"], bytes) }
            if let range = seen.headers["range"] {
                guard range == "bytes=5-9" else { return (416, ["Content-Range": "bytes */20"], "") }
                return (206, ["Content-Type": "image/png", "Content-Range": "bytes 5-9/20"], "56789")
            }
            return (200, ["Content-Type": "image/png"], bytes)
        }
        defer { server.stop() }
        let api = api(server: server.port)
        let whole = await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png"))
        #expect(whole.status == 200 && whole.contentType == "image/png" && whole.body == Data(bytes.utf8))
        #expect(whole.headers["Accept-Ranges"] == "bytes" && whole.headers["Content-Range"] == nil)

        let part = await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png", headers: ["Range": "bytes=5-9"]))
        #expect(part.status == 206 && part.body == Data("56789".utf8))
        #expect(part.headers["Content-Range"] == "bytes 5-9/20")
        // On the wire: the status line, the range and the length of the part.
        let wire = String(decoding: part.serialized(), as: UTF8.self)
        #expect(wire.hasPrefix("HTTP/1.1 206 Partial Content\r\n") && wire.contains("Content-Range: bytes 5-9/20\r\n") && wire.contains("Content-Length: 5\r\n"))
        #expect(server.seen.contains { $0.method == "GET" && $0.headers["range"] == "bytes=5-9" }, "the range was passed on")

        // A range the file does not have, and a Range that is not one range of bytes.
        let beyond = await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png", headers: ["Range": "bytes=50-60"]))
        #expect(beyond.status == 416 && error(beyond).code == "bad_request")
        for bad in ["bytes=0-1,5-6", "lines=1-2", "bytes=-", "bytes=9-5", "0-9"] {
            let response = await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png", headers: ["Range": bad]))
            #expect(response.status == 400, "\(bad)")
        }
        #expect(try AgentMedia.range("bytes=100-") == "bytes=100-" && AgentMedia.range("bytes=-500") == "bytes=-500" && AgentMedia.range(nil) == nil)
    }

    /// Block F: a Flimmer server answers `/uploads` only with the session. `media.get` runs on the
    /// cookieless `SecretSession.local`, so its every request (the HEAD and the GET) carries the
    /// session as Bearer, from `mediaRequest(for:)`; a local helper gets its secret instead.
    @Test func mediaGetAsksAFlimmerServerWithTheSession() async throws {
        let server = try await LoopbackListener { seen in
            seen.headers["authorization"] == "Bearer media-get-token" ? (200, ["Content-Type": "image/png"], "picture") : (401, [:], "")
        }
        defer { server.stop() }
        let store = InMemoryTokenStore()
        store.save(AuthTokens(accessToken: "media-get-token", refreshToken: "r"))
        let base = try #require(URL(string: "http://127.0.0.1:\(server.port)"))
        let client = APIClient(baseURL: base, tokenStore: store,
                               cookieStorage: try #require(URLSessionConfiguration.ephemeral.httpCookieStorage))
        #expect(await client.isAuthenticated)
        let agent = AgentAPI(port: 9002, perform: { _, _ in .object([:]) }, media: { path, range in
            try await AgentMedia.serve(path: path, range: range, shown: Self.shown, api: client)
        })
        let response = await agent.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png"))
        #expect(response.status == 200 && response.body == Data("picture".utf8))
        #expect(server.seen.map(\.method) == ["HEAD", "GET"])
        #expect(server.seen.allSatisfy { $0.headers["authorization"] == "Bearer media-get-token" })

        let local = APIClient(baseURL: base, tokenStore: store,
                              extraHeaders: [LocalServerEndpoint.secretHeader: "helper-secret"])
        #expect(await local.isAuthenticated)
        let asked = local.mediaRequest(for: base.appendingPathComponent("uploads/generated/a.png"))
        #expect(asked.value(forHTTPHeaderField: "Authorization") == nil && asked.value(forHTTPHeaderField: LocalServerEndpoint.secretHeader) == "helper-secret")
    }

    @Test func aFileTheServerDoesNotHaveIs404() async throws {
        let server = try await LoopbackListener { _ in (404, [:], "") }
        defer { server.stop() }
        let response = await api(server: server.port).handle(get("/api/v1/media?path=%2Fuploads%2Faudio%2Ftone.mp3"))
        #expect(response.status == 404 && error(response).code == "not_found")
        #expect(server.seen.map(\.method) == ["HEAD"])
    }

    /// A reader of the open project gets what the project shows them, and nothing else on the
    /// server: another path is 404 (never 403: no hint that it exists) and the server is not asked.
    @Test func onlyWhatTheOpenProjectShowsIsServed() async throws {
        let server = try await LoopbackListener { _ in (200, ["Content-Type": "image/png"], "picture") }
        defer { server.stop() }
        // What a viewer's project shows: a node stored relative, one in the old absolute form, a provider's file.
        var found: [String] = []
        AgentMedia.addresses(in: .object(["nodes": .array([
            .object(["url": "/uploads/generated/a.png?v=2"]),
            .object(["versions": .array([.object(["url": "http://localhost:3001/uploads/user/old.png"])])]),
            .object(["url": "https://v3b.fal.media/files/uploads/x.png"]),
            .object(["text": "no address here"]),
        ])]), into: &found)
        let shown = AgentMedia.ownPaths(in: found, server: URL(string: "http://127.0.0.1:\(server.port)"))
        #expect(shown == ["/uploads/generated/a.png", "/uploads/user/old.png"])
        let api = api(server: server.port, shown: shown)
        for path in ["/uploads/generated/a.png", "/uploads/user/old.png"] {
            let response = await api.handle(get("/api/v1/media?path=\(path.replacingOccurrences(of: "/", with: "%2F"))"))
            #expect(response.status == 200 && response.body == Data("picture".utf8), "\(path)")
        }
        let before = server.seen.count
        for path in ["/uploads/user/someone-elses.png", "/uploads/generated/b.png", "/uploads/files/x.png", "/uploads/user"] {
            let response = await api.handle(get("/api/v1/media?path=\(path.replacingOccurrences(of: "/", with: "%2F"))"))
            #expect(response.status == 404 && error(response).code == "not_found", "\(path)")
        }
        #expect(server.seen.count == before, "the server was not asked about a file the project does not show")
    }

    /// The bytes come from the server's own /uploads or not at all: a redirect is never
    /// followed, to another place or to another path. (A link in the storage folder that leads
    /// out of it is refused by the server itself: videoproducer test/uploads-static.test.ts.)
    @Test func aRedirectIsNeverFollowed() async throws {
        let elsewhere = try await LoopbackListener { _ in (200, [:], "secret from elsewhere") }
        defer { elsewhere.stop() }
        let elsewherePort = elsewhere.port
        for target in ["http://localhost:\(elsewherePort)/x", "/uploads/../.env", "/api/auth/me"] {
            let server = try await LoopbackListener { _ in (302, ["Location": target], "") }
            let response = await api(server: server.port).handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png"))
            #expect(response.status == 404, "\(target): \(response.status)")
            #expect(!String(decoding: response.body, as: UTF8.self).contains("secret"))
            #expect(server.seen.allSatisfy { $0.path == "/uploads/generated/a.png" })
            server.stop()
        }
        #expect(elsewhere.seen.isEmpty)
    }

    /// One answer carries at most 64 MB. On the line itself, with a real file of that size on
    /// a loopback server: exactly 64 MB goes whole, one byte more is refused with the file's
    /// size and the way out, and the same file goes in parts with Range.
    @Test func exactly64MegabytesGoesWholeAndOneByteMoreNeedsARange() async throws {
        let limit = 64 * 1024 * 1024
        #expect(AgentMedia.maxAnswerBytes == Int64(limit) && limit == 67_108_864)
        let atLimit = String(repeating: "a", count: limit)
        let over = atLimit + "b"
        let server = try await LoopbackListener { seen in
            let file = seen.path == "/uploads/generated/a.png" ? atLimit : over
            if seen.method == "HEAD" { return (200, ["Content-Type": "video/mp4"], file) }
            switch seen.headers["range"] {
            case nil: return (200, ["Content-Type": "video/mp4"], file)
            case "bytes=0-99": return (206, ["Content-Type": "video/mp4", "Content-Range": "bytes 0-99/\(file.utf8.count)"], String(file.prefix(100)))
            case "bytes=67108864-": return (206, ["Content-Type": "video/mp4", "Content-Range": "bytes 67108864-67108864/67108865"], "b")
            default: return (416, [:], "")
            }
        }
        defer { server.stop() }
        let api = api(server: server.port, shown: ["/uploads/generated/a.png", "/uploads/generated/big.mp4"])

        // Exactly 64 MB: whole.
        let whole = await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png"))
        #expect(whole.status == 200 && whole.body.count == limit)

        // One byte over, no Range: refused before any of it is fetched.
        let asked = server.seen.count
        let refused = await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fbig.mp4"))
        #expect(refused.status == 422 && error(refused).code == "unprocessable" && error(refused).reason == "too_large")
        #expect(error(refused).message.contains("67108865 bytes") && error(refused).message.contains("Range") && error(refused).message.contains("64 MB"))
        #expect(server.seen.dropFirst(asked).map(\.method) == ["HEAD"], "only its length was asked for")

        // The same file with Range: its first bytes, and its last byte.
        let first = await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fbig.mp4", headers: ["Range": "bytes=0-99"]))
        #expect(first.status == 206 && first.body.count == 100 && first.headers["Content-Range"] == "bytes 0-99/67108865")
        let last = await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fbig.mp4", headers: ["Range": "bytes=67108864-"]))
        #expect(last.status == 206 && last.body == Data("b".utf8))

        // A Range that asks for more than 64 MB is refused too, before it is fetched.
        let before = server.seen.count
        for range in ["bytes=0-67108864", "bytes=0-", "bytes=-67108865"] {
            let tooMuch = await api.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fbig.mp4", headers: ["Range": range]))
            #expect(tooMuch.status == 422 && error(tooMuch).reason == "too_large", "\(range)")
        }
        #expect(server.seen.dropFirst(before).allSatisfy { $0.method == "HEAD" })
    }

    @Test func howManyBytesARangeAsksFor() {
        #expect(AgentMedia.partLength(range: "bytes=0-99", total: 1000) == 100)
        #expect(AgentMedia.partLength(range: "bytes=900-", total: 1000) == 100)
        #expect(AgentMedia.partLength(range: "bytes=-250", total: 1000) == 250)
        #expect(AgentMedia.partLength(range: "bytes=-5000", total: 1000) == 1000)
        #expect(AgentMedia.partLength(range: "bytes=990-2000", total: 1000) == 10, "the end is the file's end")
        #expect(AgentMedia.partLength(range: "bytes=1000-", total: 1000) == nil, "no such range: the server says 416")
        #expect(AgentMedia.partLength(range: "bytes=0-0", total: 0) == nil)
        let error = AgentAPIError.unprocessable("too_large", "x")
        #expect(error.status == 422 && error.code == .unprocessable && error.reason == "too_large")
    }

    @Test func withoutAnAppBehindItTheOperationIs409() async throws {
        let bare = AgentAPI(port: 9002) { _, _ in .object([:]) }
        let response = await bare.handle(get("/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png"))
        #expect(response.status == 409 && error(response).code == "not_available")
    }

    @Test func mediaPathAndMediaUrlStandBesideEveryUrl() throws {
        let server = URL(string: "https://flimmer.example")
        // Relative, old absolute on loopback, on the server's own host: one path.
        for stored in ["/uploads/generated/a.png", "http://localhost:3001/uploads/generated/a.png?v=3", "https://flimmer.example:8443/uploads/generated/a.png"] {
            let fields = AgentMedia.fields(for: stored, server: server, port: 9002)
            #expect(fields.mediaPath == "/uploads/generated/a.png", "\(stored)")
            #expect(fields.mediaUrl == "http://127.0.0.1:9002/api/v1/media?path=%2Fuploads%2Fgenerated%2Fa.png")
        }
        // Not an own file: both null, together.
        for stored in ["https://v3b.fal.media/files/a.png", "/api/files/x.png", "http://localhost:3001/uploads/../x", ""] {
            let fields = AgentMedia.fields(for: stored, server: server, port: 9002)
            #expect(fields.mediaPath == .null && fields.mediaUrl == .null, "\(stored)")
        }
        #expect(AgentMedia.fields(for: nil, server: server, port: 9002).mediaUrl == .null)
        // `url` stays exactly as stored.
        let node = AgentMedia.adding(to: ["id": "n", "url": "http://localhost:3001/uploads/user/x.png"], server: server, port: 9002)
        #expect(node["url"] == "http://localhost:3001/uploads/user/x.png" && node["mediaPath"] == "/uploads/user/x.png")
        // A job's result: `urls` as before, and ONE list of objects beside it (no parallel lists).
        let result = AgentMedia.addingMedia(to: ["urls": .array(["/uploads/generated/1.png", "https://cdn.example/2.png"])], server: server, port: 9002)
        #expect(result["urls"] == .array(["/uploads/generated/1.png", "https://cdn.example/2.png"]))
        #expect(result["media"] == .array([
            .object(["url": "/uploads/generated/1.png", "mediaPath": "/uploads/generated/1.png",
                     "mediaUrl": "http://127.0.0.1:9002/api/v1/media?path=%2Fuploads%2Fgenerated%2F1.png"]),
            .object(["url": "https://cdn.example/2.png", "mediaPath": .null, "mediaUrl": .null]),
        ]))
        #expect(result["mediaPaths"] == nil && result["mediaUrls"] == nil && result.count == 2)
        #expect(AgentMedia.addingMedia(to: ["x": 1], server: server, port: 9002) == ["x": 1])
        // The mediaUrl of an answer is accepted back as it is.
        let query = try #require(AgentHTTPParser.parseQuery("path=%2Fuploads%2Fgenerated%2Fa.png"))
        #expect(try AgentMedia.requestedPath(query["path"] ?? "") == "/uploads/generated/a.png")
    }
}
