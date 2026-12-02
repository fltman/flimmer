import AVFoundation
import Foundation
import Testing
@testable import SparkKit

// A FLIMMER SERVER'S MEDIA CARRY THE SESSION (Sources/SparkKit/Networking/MediaCredential.swift,
// videoproducer block F). The "server" is a real listener on 127.0.0.1 (`LoopbackListener`) that
// answers sign-in, refresh and `POST /api/auth/media-cookie` as the server does, so what is
// asserted is what really goes over HTTP: the cookie that sign-in puts in the store, where
// URLSession sends it (localhost too) and where not, its renewal before it expires, sign-out.
// Each test has a cookie store of its own (an ephemeral configuration's, in memory), except the
// one that asks AVFoundation, which reads the shared store only. Nothing leaves this Mac.
@Suite(.serialized) struct MediaCredentialTests {
    /// A JWT-shaped token whose payload has `exp` (the app reads it and never checks it).
    static func jwt(exp: Date, id: String) -> String {
        let payload = Data(#"{"userId":"u1","exp":\#(Int(exp.timeIntervalSince1970)),"n":"\#(id)"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "eyJhbGciOiJIUzI1NiJ9.\(payload).signature"
    }

    /// What the fake server has handed out: the number of media cookies and refreshes.
    final class Ledger: @unchecked Sendable {
        private let lock = NSLock()
        private var cookies = 0, refreshes = 0
        var accessLife: TimeInterval
        init(accessLife: TimeInterval) { self.accessLife = accessLife }
        func nextCookie() -> Int { lock.withLock { cookies += 1; return cookies } }
        func nextRefresh() -> Int { lock.withLock { refreshes += 1; return refreshes } }
        var counts: (cookies: Int, refreshes: Int) { lock.withLock { (cookies, refreshes) } }
    }

    /// A server that signs in with an access token good for `accessLife` seconds, refreshes to one
    /// good for 24 hours, and gives a media cookie that expires with the token it was asked with.
    static func server(_ ledger: Ledger) async throws -> LoopbackListener {
        try await LoopbackListener { seen in
            let json = ["Content-Type": "application/json"]
            switch (seen.method, seen.path) {
            case ("POST", "/api/auth/login"):
                let token = jwt(exp: Date().addingTimeInterval(ledger.accessLife), id: "login")
                return (200, json, #"{"user":{"id":"u1","email":"a@example.test","name":"A"},"tokens":{"accessToken":"\#(token)","refreshToken":"r1"}}"#)
            case ("POST", "/api/auth/refresh"):
                let n = ledger.nextRefresh()
                let token = jwt(exp: Date().addingTimeInterval(24 * 3600), id: "refresh-\(n)")
                return (200, json, #"{"tokens":{"accessToken":"\#(token)","refreshToken":"r\#(n + 1)"}}"#)
            case ("POST", "/api/auth/media-cookie"):
                let bearer = String(seen.headers["authorization"]?.dropFirst("Bearer ".count) ?? "")
                guard let exp = MediaCredential.expiry(ofJWT: bearer) else { return (401, json, #"{"error":"no","code":"unauthenticated"}"#) }
                let n = ledger.nextCookie()
                return (200, json, #"{"data":{"name":"flimmer_media","value":"media-\#(n)","path":"/uploads","expiresAt":"\#(exp.ISO8601Format())","httpOnly":true,"sameSite":"Strict","secure":false}}"#)
            default:
                return (404, ["Content-Type": "text/plain"], "Not found")
            }
        }
    }

    static func storage() throws -> HTTPCookieStorage {
        try #require(URLSessionConfiguration.ephemeral.httpCookieStorage)   // in memory, this test's own
    }

    static func mediaCookies(_ storage: HTTPCookieStorage) -> [HTTPCookie] {
        (storage.cookies ?? []).filter { $0.name == MediaCredential.cookieName }
    }

    @Test func signingInPutsTheMediaCookieForThisServerOnlyWithItsAttributes() async throws {
        let ledger = Ledger(accessLife: 24 * 3600)
        let server = try await Self.server(ledger)
        defer { server.stop() }
        let storage = try Self.storage()
        let base = try #require(URL(string: "http://127.0.0.1:\(server.port)"))
        let api = APIClient(baseURL: base, tokenStore: InMemoryTokenStore(), cookieStorage: storage)
        _ = try await api.login(email: "a@example.test", password: "pw")

        let cookies = Self.mediaCookies(storage)
        #expect(cookies.count == 1)
        let cookie = try #require(cookies.first)
        #expect(cookie.value == "media-1")
        #expect(cookie.domain == "127.0.0.1", "host-only: the server's own host, no leading dot")
        #expect(cookie.path == "/uploads")
        #expect(cookie.portList == [NSNumber(value: server.port)])
        #expect(cookie.isHTTPOnly)
        #expect(!cookie.isSecure, "plain http on this Mac")
        #expect(cookie.isSessionOnly, "never written to disk")
        #expect(cookie.sameSitePolicy == .sameSiteStrict)
        // Asked for with the session, and it expires with that session's access token.
        let asked = try #require(server.seen.first { $0.path == "/api/auth/media-cookie" })
        let access = try #require(asked.headers["authorization"]?.dropFirst("Bearer ".count)).description
        #expect(api.mediaCredential.cookieExpiresAt.map { Int($0.timeIntervalSince1970) } == MediaCredential.expiry(ofJWT: access).map { Int($0.timeIntervalSince1970) })
        // The app's own media requests to its server carry the session as Bearer; to anywhere else, nothing.
        let own = api.mediaRequest(for: try #require(URL(string: "http://127.0.0.1:\(server.port)/uploads/user/a.png")))
        #expect(own.value(forHTTPHeaderField: "Authorization") == "Bearer \(access)")
        let cdn = api.mediaRequest(for: try #require(URL(string: "https://cdn.example.test/a.png")))
        #expect(cdn.value(forHTTPHeaderField: "Authorization") == nil)
        let otherPort = api.mediaRequest(for: try #require(URL(string: "http://127.0.0.1:\(server.port + 1)/uploads/user/a.png")))
        #expect(otherPort.value(forHTTPHeaderField: "Authorization") == nil)
        // A server elsewhere: Secure, its own port (443), its own host.
        let remoteServer = try #require(URL(string: "https://flimmer.example.test"))
        let remote = try #require(MediaCredential.cookie(value: "v", server: remoteServer))
        #expect(remote.isSecure && remote.domain == "flimmer.example.test" && remote.portList == [443] && remote.path == "/uploads")
        // Plain http to a LAN address (a Mac on the network without https): no Secure, so
        // AVPlayer and the picture pipeline still send it over that http, as the server decides
        // (videoproducer 3e706fd). Its own host and port, /uploads only, as above.
        let lanServer = try #require(URL(string: "http://192.168.1.20:3001"))
        let lan = try #require(MediaCredential.cookie(value: "v", server: lanServer))
        #expect(!lan.isSecure && lan.domain == "192.168.1.20" && lan.portList == [3001] && lan.path == "/uploads" && lan.isHTTPOnly)
        // An https server on a LAN address is Secure.
        let lanTLSServer = try #require(URL(string: "https://192.168.1.20:8443"))
        let lanTLS = try #require(MediaCredential.cookie(value: "v", server: lanTLSServer))
        #expect(lanTLS.isSecure && lanTLS.portList == [8443])
    }

    /// `localhost` as the cookie's host (a local server is http://localhost:3001).
    /// A real URLSession with the default configuration on this test's store: the cookie goes to
    /// its server's `/uploads`, under the name it was made for, and nowhere else.
    @Test func theCookieGoesToItsServersUploadsAndNowhereElseAlsoOnLocalhost() async throws {
        let server = try await LoopbackListener { _ in (200, ["Content-Type": "text/plain"], "ok") }
        defer { server.stop() }
        let other = try await LoopbackListener { _ in (200, ["Content-Type": "text/plain"], "ok") }
        defer { other.stop() }
        for host in ["localhost", "127.0.0.1"] {
            let storage = try Self.storage()
            let credential = MediaCredential(storage: storage)
            credential.install(value: "m-\(host)", expiresAt: Date().addingTimeInterval(3600), server: try #require(URL(string: "http://\(host):\(server.port)")))
            let config = URLSessionConfiguration.default
            config.httpCookieStorage = storage
            config.urlCache = nil
            let session = SecretSession.make(config, policy: .sameOrigin)
            defer { session.invalidateAndCancel() }
            let otherName = host == "localhost" ? "127.0.0.1" : "localhost"
            for (address, carries) in [("http://\(host):\(server.port)/uploads/user/a.png", true),
                                       ("http://\(host):\(server.port)/api/projects", false),
                                       ("http://\(host):\(server.port)/uploadsX/a.png", false),
                                       ("http://\(host):\(other.port)/uploads/user/a.png", false),
                                       ("http://\(otherName):\(server.port)/uploads/user/a.png", false)] {
                let target = try #require(URL(string: address))
                let listener = target.port == server.port ? server : other
                let before = listener.seen.count
                _ = try await session.data(from: target)
                #expect(listener.seen.count == before + 1, "\(address) was asked once")
                let cookie = listener.seen.last?.headers["cookie"] ?? ""
                #expect(cookie.contains("flimmer_media=m-\(host)") == carries, "\(address): \(cookie)")
            }
        }
    }

    /// AVFoundation reads the SHARED cookie store and nothing else: a film on http://localhost
    /// gets the cookie there, as local mode's players do with the helper's (a unique port, and
    /// the cookie is taken out again).
    @Test func avFoundationSendsTheCookieToLocalhostFromTheSharedStore() async throws {
        let server = try await LoopbackListener { _ in (404, ["Content-Type": "text/plain"], "Not found") }
        defer { server.stop() }
        let base = try #require(URL(string: "http://localhost:\(server.port)"))
        let cookie = try #require(MediaCredential.cookie(value: "av-\(server.port)", server: base))
        HTTPCookieStorage.shared.setCookie(cookie)
        defer { HTTPCookieStorage.shared.deleteCookie(cookie) }
        let asset = AVURLAsset(url: base.appendingPathComponent("uploads/user/film-\(server.port).mp4"))
        _ = try? await asset.load(.duration)
        let asked = server.seen.filter { $0.path.hasPrefix("/uploads/user/film-") }
        #expect(!asked.isEmpty, "AVFoundation asked for the film")
        #expect(asked.allSatisfy { ($0.headers["cookie"] ?? "").contains("flimmer_media=av-\(server.port)") }, "\(asked.map { $0.headers["cookie"] ?? "-" })")
    }

    @Test func theCookieIsRenewedBeforeItExpiresAndNotBefore() async throws {
        // Signed in with an access token that has 20 minutes left: less than the margin of an hour.
        let ledger = Ledger(accessLife: 20 * 60)
        let server = try await Self.server(ledger)
        defer { server.stop() }
        let storage = try Self.storage()
        let api = APIClient(baseURL: try #require(URL(string: "http://127.0.0.1:\(server.port)")), tokenStore: InMemoryTokenStore(), cookieStorage: storage)
        _ = try await api.login(email: "a@example.test", password: "pw")
        #expect(Self.mediaCookies(storage).map(\.value) == ["media-1"])
        let first = try #require(api.mediaCredential.cookieExpiresAt)
        #expect(first.timeIntervalSinceNow < 21 * 60)

        await api.keepMediaCookieFresh()
        #expect(ledger.counts.refreshes == 1, "the session was refreshed before the cookie ran out")
        #expect(Self.mediaCookies(storage).map(\.value) == ["media-2"], "and the new cookie replaced the old one")
        let second = try #require(api.mediaCredential.cookieExpiresAt)
        #expect(second.timeIntervalSinceNow > 23 * 3600)

        // A day left, and five hours on: nothing to do.
        await api.keepMediaCookieFresh()
        await api.keepMediaCookieFresh(now: Date().addingTimeInterval(5 * 3600))
        #expect(ledger.counts.refreshes == 1 && ledger.counts.cookies == 2)
        // Twenty-three and a half hours on: half an hour left, renewed again.
        await api.keepMediaCookieFresh(now: Date().addingTimeInterval(23.5 * 3600))
        #expect(ledger.counts.refreshes == 2 && ledger.counts.cookies == 3)
    }

    @Test func signingOutRemovesTheCookieAndEmptiesTheMediaCache() async throws {
        let ledger = Ledger(accessLife: 24 * 3600)
        let server = try await Self.server(ledger)
        defer { server.stop() }
        let storage = try Self.storage()
        let base = try #require(URL(string: "http://127.0.0.1:\(server.port)"))
        let api = APIClient(baseURL: base, tokenStore: InMemoryTokenStore(), cookieStorage: storage)
        _ = try await api.login(email: "a@example.test", password: "pw")
        #expect(Self.mediaCookies(storage).count == 1)

        // A picture the canvas kept, and a pipeline that keeps decoded ones.
        let picture = base.appendingPathComponent("uploads/user/kept-\(server.port).png")
        let response = try #require(HTTPURLResponse(url: picture, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "image/png"]))
        MediaCache.images.storeCachedResponse(CachedURLResponse(response: response, data: Data("png".utf8)), for: URLRequest(url: picture))
        #expect(MediaCache.images.cachedResponse(for: URLRequest(url: picture)) != nil)
        // The picture on disk before signing out, as a picture fetched a while ago is (the gate's
        // failure under load: the sign-out came after URLCache had written it). A cache with no
        // memory of its own on the same folder sees it once it is there, about 50 ms after.
        let disk = URLCache(memoryCapacity: 0, diskCapacity: 1 << 30)
        let written = ContinuousClock.now.advanced(by: .seconds(10))
        while disk.cachedResponse(for: URLRequest(url: picture)) == nil, ContinuousClock.now < written {
            try await Task.sleep(for: .milliseconds(10))
        }
        let told = Ledger(accessLife: 0)
        MediaCache.onClear { _ = told.nextCookie() }

        await api.logout()
        #expect(Self.mediaCookies(storage).isEmpty, "the cookie is gone")
        #expect(api.mediaCredential.cookieExpiresAt == nil)
        // URLCache empties the disk on its own queue: the picture is gone within the limit (which
        // only ends a fault; nothing waits a fixed time when it works). These reads are reads in
        // that moment: with a memory of its own, the cache put the picture back there and kept it
        // (MediaCache.images).
        let limit = ContinuousClock.now.advanced(by: .seconds(10))
        while MediaCache.images.cachedResponse(for: URLRequest(url: picture)) != nil, ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(MediaCache.images.cachedResponse(for: URLRequest(url: picture)) == nil, "the kept picture is gone")
        #expect(told.counts.cookies >= 1, "the decoded pictures were let go")
        #expect(api.mediaRequest(for: picture).value(forHTTPHeaderField: "Authorization") == nil, "and no session goes with a media request")
    }

    @Test func aNewServersCookieReplacesTheLastServers() async throws {
        let storage = try Self.storage()
        let first = MediaCredential(storage: storage)
        first.install(value: "one", expiresAt: Date().addingTimeInterval(3600), server: try #require(URL(string: "http://127.0.0.1:4001")))
        let second = MediaCredential(storage: storage)
        second.install(value: "two", expiresAt: Date().addingTimeInterval(3600), server: try #require(URL(string: "https://flimmer.example.test")))
        #expect(Self.mediaCookies(storage).map(\.value) == ["two"])
    }

    @Test func localModeHasNoMediaCookieAndNoBearer() async throws {
        let server = try await LoopbackListener { _ in (500, [:], "") }
        defer { server.stop() }
        let storage = try Self.storage()
        let store = InMemoryTokenStore()
        store.save(AuthTokens(accessToken: Self.jwt(exp: Date().addingTimeInterval(600), id: "local"), refreshToken: "r"))
        let api = APIClient(baseURL: try #require(URL(string: "http://127.0.0.1:\(server.port)")), tokenStore: store,
                            extraHeaders: [LocalServerEndpoint.secretHeader: "s3cret"], cookieStorage: storage)
        #expect(await api.isAuthenticated)
        await api.keepMediaCookieFresh()
        await api.refreshMediaCookie()
        #expect(server.seen.isEmpty, "nothing was asked")
        #expect(Self.mediaCookies(storage).isEmpty)
        let request = api.mediaRequest(for: try #require(URL(string: "http://127.0.0.1:\(server.port)/uploads/user/a.png")))
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: LocalServerEndpoint.secretHeader) == "s3cret")
    }
}
