import Foundation
import Testing
@testable import SparkKit

// AN ADDRESS ON THIS MAC IS NEVER ANSWERED FROM A CACHE (Networking/SecretSession.swift).
//
// The default configuration keeps answers in the shared disk cache, and a 301 or a 308 is kept
// there for good, under its URL. A port on 127.0.0.1 changes hands between launches: the local
// helper gets a new one at every start, and the siblings and the agent server take the first
// free one of their range. So a redirect kept from an earlier owner of the port would answer the
// next owner's request, and the request would never reach it. That is what the test runner's
// cache did to the redirect tests (flake2: a 308 kept for http://127.0.0.1:21391/api/workspaces
// answered a later run whose server had that port). Hence:
//  - every session for an address on this Mac is `URLSessionConfiguration.ephemeral` with
//    `urlCache = nil` (`SecretSession.local`, the helper's probe, the siblings' session);
//  - a Flimmer server on this Mac (127.0.0.1, localhost) gets `SecretSession.serverOnThisMac`:
//    the default configuration with `urlCache = nil`, NOT ephemeral, so that its cookies stay
//    in `HTTPCookieStorage.shared` as for any other server (and the login works as before);
//  - Flimmer's own agent server answers `Cache-Control: no-store`, whatever its handler says.

@Suite struct LoopbackCacheTests {
    static let secret = String(repeating: "h", count: 64)

    /// Waits until `session`'s cache, if it has one, holds an answer for `url`, so that a next
    /// call would meet it. A session without a cache returns at once.
    static func untilKept(_ url: URL, by session: URLSession) async throws {
        guard let cache = session.configuration.urlCache else { return }
        let deadline = ContinuousClock.now + .seconds(2)
        while cache.cachedResponse(for: URLRequest(url: url)) == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// A fake local helper answers a 308 that says it may be kept for a minute (as an earlier
    /// owner of the port might have answered). The next call to the same address reaches the
    /// helper again: nothing answered it from a cache. The same for the siblings' session.
    @Test func aRedirectFromTheLocalHelperIsNotRememberedForTheNextCall() async throws {
        let elsewhere = try TestPorts.next()
        let mark = UUID().uuidString
        let helper = try await LoopbackListener { _ in
            (308, ["Location": "http://127.0.0.1:\(elsewhere)/api/x/\(mark)", "Cache-Control": "max-age=60"], "")
        }
        defer { helper.stop() }
        func seen(_ path: String) -> Int { helper.seen.filter { $0.path == path }.count }

        // The app's client for the helper, on the session it gets (SecretSession.local).
        let api = APIClient.local(LocalServerEndpoint(port: helper.port, secret: Self.secret))
        await api.adopt(AuthTokens(accessToken: "local-token", refreshToken: "local-refresh"))
        let session = api.secretSession
        #expect(session === SecretSession.local)
        let asked = "/api/workspaces/\(mark)"
        let url = try #require(URL(string: "http://127.0.0.1:\(helper.port)\(asked)"))
        // Only a session with the shared cache (a mutation) keeps anything: this test's own address, removed.
        defer { URLCache.shared.removeCachedResponse(for: URLRequest(url: url)) }
        let refused = APIError.redirectRefused(to: "127.0.0.1:\(elsewhere)")
        await #expect(throws: refused) { let _: [String] = try await api.get(asked) }
        #expect(seen(asked) == 1, "the first call reached the helper")
        try await Self.untilKept(url, by: session)
        await #expect(throws: refused) { let _: [String] = try await api.get(asked) }
        #expect(seen(asked) == 2, "the second call to the same address reached the helper (\(seen(asked)) of 2): not answered from a cache")
        #expect(session.configuration.urlCache == nil)

        // The siblings' session (SiblingDirectory, SiblingClient): the same.
        let sibling = SiblingDirectory.makeSession()
        let status = "/api/v1/status/\(mark)"
        let statusURL = try #require(URL(string: "http://127.0.0.1:\(helper.port)\(status)"))
        defer { URLCache.shared.removeCachedResponse(for: URLRequest(url: statusURL)) }
        let (_, first) = try await sibling.data(for: URLRequest(url: statusURL))
        #expect((first as? HTTPURLResponse)?.statusCode == 308, "the redirect is refused and returned")
        try await Self.untilKept(statusURL, by: sibling)
        _ = try await sibling.data(for: URLRequest(url: statusURL))
        #expect(seen(status) == 2, "the siblings' session asked twice (\(seen(status)) of 2)")
        #expect(sibling.configuration.urlCache == nil)
    }

    /// The same for a Flimmer server on this Mac (the default address is http://localhost:3001):
    /// its client gets `SecretSession.serverOnThisMac`, and a 308 that may be kept for a minute
    /// is asked for again on the next call. A server anywhere else keeps `SecretSession.server`.
    @Test func aRedirectFromAServerOnThisMacIsNotRememberedForTheNextCall() async throws {
        let elsewhere = try TestPorts.next()
        let mark = UUID().uuidString
        let server = try await LoopbackListener { _ in
            (308, ["Location": "http://127.0.0.1:\(elsewhere)/api/x/\(mark)", "Cache-Control": "max-age=60"], "")
        }
        defer { server.stop() }
        func seen(_ path: String) -> Int { server.seen.filter { $0.path == path }.count }

        // The session a client gets, by its server's address.
        for address in ["http://127.0.0.1:\(server.port)", "http://localhost:3001", "http://[::1]:3001"] {
            let client = APIClient(baseURL: try #require(URL(string: address)), tokenStore: InMemoryTokenStore())
            #expect(client.secretSession === SecretSession.serverOnThisMac, "\(address): the session for a server on this Mac")
        }
        for address in ["https://flimmer.example", "http://192.168.1.20:3001", "https://localhost.example"] {
            let client = APIClient(baseURL: try #require(URL(string: address)), tokenStore: InMemoryTokenStore())
            #expect(client.secretSession === SecretSession.server, "\(address): the session for any server")
        }

        let api = APIClient(baseURL: try #require(URL(string: "http://127.0.0.1:\(server.port)")), tokenStore: InMemoryTokenStore())
        await api.adopt(AuthTokens(accessToken: "server-token", refreshToken: "server-refresh"))
        let session = api.secretSession
        let asked = "/api/workspaces/\(mark)"
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)\(asked)"))
        // Only a session with the shared cache (a mutation) keeps anything: this test's own address, removed.
        defer { URLCache.shared.removeCachedResponse(for: URLRequest(url: url)) }
        let refused = APIError.redirectRefused(to: "127.0.0.1:\(elsewhere)")
        await #expect(throws: refused) { let _: [String] = try await api.get(asked) }
        #expect(seen(asked) == 1, "the first call reached the server")
        try await Self.untilKept(url, by: session)
        await #expect(throws: refused) { let _: [String] = try await api.get(asked) }
        #expect(seen(asked) == 2, "the second call to the same address reached the server (\(seen(asked)) of 2): not answered from a cache")
        #expect(session.configuration.urlCache == nil)
    }

    /// The session for a server on this Mac shares its cookies as `SecretSession.server` does:
    /// a cookie in `HTTPCookieStorage.shared` goes with the request, and a cookie the server sets
    /// lands there. (Ephemeral, it would have cookies of its own, in memory.) Each cookie is for
    /// this test's own path only, so no other test's request carries it, and is removed after.
    @Test func aServerOnThisMacSharesTheCookiesWithEveryOtherSession() async throws {
        let server = try await LoopbackListener { seen in
            let name = "flimmer_test_set_" + (seen.path.split(separator: "/").last.map(String.init) ?? "")
            return (200, ["Set-Cookie": "\(name)=from-server; Path=\(seen.path)", "Content-Type": "application/json"], "{}")
        }
        defer { server.stop() }
        let shared = HTTPCookieStorage.shared
        for (what, session) in [("server", SecretSession.server), ("serverOnThisMac", SecretSession.serverOnThisMac)] {
            let mark = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
            let asked = "/cookie/\(mark)"
            let url = try #require(URL(string: "http://127.0.0.1:\(server.port)\(asked)"))
            let placed = try #require(HTTPCookie(properties: [.name: "flimmer_test_placed_\(mark)", .value: "from-login",
                                                              .domain: "127.0.0.1", .path: asked]))
            shared.setCookie(placed)
            // Only this test's own two cookies, by name and path.
            defer {
                for cookie in shared.cookies ?? [] where cookie.path == asked && cookie.name.hasSuffix(mark) { shared.deleteCookie(cookie) }
            }
            _ = try await session.data(for: URLRequest(url: url))
            let sent = server.seen.last { $0.path == asked }?.headers["cookie"] ?? ""
            #expect(sent.contains("flimmer_test_placed_\(mark)=from-login"), "\(what): the shared cookie went with the request (\(sent))")
            let deadline = ContinuousClock.now + .seconds(2)
            func set() -> Bool { (shared.cookies(for: url) ?? []).contains { $0.name == "flimmer_test_set_\(mark)" && $0.value == "from-server" } }
            while !set(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            #expect(set(), "\(what): the server's cookie landed in HTTPCookieStorage.shared")
        }
    }

    /// Flimmer's agent server says `Cache-Control: no-store` on every answer: a handler's
    /// answer, an error, and one whose handler asked for something else.
    @Test func theAgentServersAnswersSayNoStore() async throws {
        // Not TestServerMark.marking: its fields carry a no-store of their own, and this is about the server's.
        let server = AgentHTTPServer { request, _ in
            switch request.path {
            case "/kept": AgentHTTPResponse(status: 200, contentType: AgentHTTPResponse.jsonType, body: Data("{}\n".utf8),
                                            headers: ["Cache-Control": "max-age=3600"])
            case "/api/v1": .json(.object(["ok": .bool(true)]))
            default: .error(AgentAPIError(.notFound, "No such route."))
            }
        }
        let port = try await server.start(ports: try TestPorts.block(3))
        defer { server.stop() }
        let session = SiblingDirectory.makeSession()   // no cache: every answer is the server's own
        for (path, status) in [("/api/v1", 200), ("/nowhere", 404), ("/kept", 200)] {
            let (_, response) = try await session.data(for: URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(port)\(path)"))))
            let http = try #require(response as? HTTPURLResponse)
            #expect(http.statusCode == status, "\(path)")
            #expect(http.value(forHTTPHeaderField: "Cache-Control") == "no-store", "\(path): \(http.value(forHTTPHeaderField: "Cache-Control") ?? "none")")
        }
        // On the wire: once, also for an answer the server gives itself (an error before any handler).
        for response in [AgentHTTPResponse.error(AgentHTTPParseError.bodyTooLarge.apiError),
                         AgentHTTPResponse(status: 206, contentType: "video/mp4", body: Data([1, 2]), headers: ["cache-control": "public"])] {
            let wire = String(decoding: response.serialized(), as: UTF8.self).lowercased()
            #expect(wire.components(separatedBy: "\r\ncache-control:").count == 2, "one Cache-Control: \(wire.prefix(300))")
            #expect(wire.contains("\r\ncache-control: no-store\r\n"))
        }
    }

    // MARK: The source

    /// Every session for an address on this Mac, as the sources make it, is
    /// `URLSessionConfiguration.ephemeral` with `urlCache = nil`. Such a session is one made
    /// with `policy: .never` (RedirectPolicy: the helper and the siblings), or one made in a file
    /// whose code asks `http://127.0.0.1` or `http://localhost` (outside SecretSession.swift,
    /// whose `.server` and `.media` are for any server). Every session is made by the factory
    /// (SecretSessionTests.everySessionIsMadeByTheFactory), so the calls of `make(` are all.
    /// The one for a Flimmer server on this Mac (`SecretSession.serverOnThisMac`) is held to
    /// `urlCache = nil` on `URLSessionConfiguration.default`, NOT ephemeral (its cookies are
    /// shared), and a server's client takes its session from `SecretSession.forServer(at:)`:
    /// nothing outside SecretSession.swift names `SecretSession.server…` itself.
    @Test func everySessionForAnAddressOnThisMacIsEphemeralWithoutAURLCache() throws {
        var found: [String] = [], wrong: [String] = [], chooses: [String] = []
        for folder in ["App/Sources", "Packages/SparkKit/Sources"] {
            for url in SourceCorpus.urls(under: folder) {
                let name = url.lastPathComponent
                let lines = try SourceCorpus.text(at: url).components(separatedBy: "\n").map(Self.code)
                let factory = name == "SecretSession.swift"
                let asksThisMac = !factory && lines.contains { $0.contains("\"http://127.0.0.1") || $0.contains("\"http://localhost") }
                for (index, line) in lines.enumerated() where !factory {
                    if line.contains("SecretSession.forServer(at: ") { chooses.append("\(name):\(index + 1)") }
                    if line.contains("SecretSession.server") {
                        wrong.append("\(name):\(index + 1): a server's session is SecretSession.forServer(at:), which leaves out the URL cache for a server on this Mac")
                    }
                }
                for (index, line) in lines.enumerated() where !line.contains("func make(") {
                    guard let start = line.range(of: factory ? "make(" : "SecretSession.make(") else { continue }
                    let arguments = Self.arguments(lines, index, from: start.upperBound)
                    // In the factory: the session whose `static let` the call is made for.
                    let serverOnThisMac = factory && (lines[...index].last { $0.contains("static let ") }?.contains("let serverOnThisMac:") ?? false)
                    guard arguments.contains("policy: .never") || asksThisMac || serverOnThisMac else { continue }
                    let place = "\(name):\(index + 1)\(serverOnThisMac ? " (serverOnThisMac)" : "")"
                    found.append(place)
                    if let problem = Self.cacheProblem(arguments, before: lines[..<index], keepsCookies: serverOnThisMac) { wrong.append("\(place): \(problem)") }
                }
            }
        }
        // The three known ones: the helper's client session, the helper's probe, the siblings'.
        for file in ["SecretSession.swift", "LocalServer.swift", "SiblingDirectory.swift"] {
            #expect(found.contains { $0.hasPrefix(file + ":") }, "\(file): its session for this Mac was not found (found: \(found))")
        }
        #expect(found.contains { $0.hasPrefix("SecretSession.swift:") && $0.hasSuffix("(serverOnThisMac)") }, "the session for a server on this Mac was not found (found: \(found))")
        #expect(chooses.contains { $0.hasPrefix("APIClient.swift:") }, "APIClient takes its session from SecretSession.forServer(at:) (found: \(chooses))")
        #expect(wrong == [], "a session for an address on this Mac must be URLSessionConfiguration.ephemeral with urlCache = nil (a server's: .default with urlCache = nil)")
    }

    /// The line without its comment (`//` at the start or after a space; `http://` stays).
    static func code(_ line: String) -> String {
        guard let comment = line.range(of: #"(^|\s)//.*$"#, options: .regularExpression) else { return line }
        return String(line[..<comment.lowerBound])
    }

    /// The call's arguments, from just after `make(` to its closing parenthesis, over lines.
    static func arguments(_ lines: [String], _ index: Int, from start: String.Index) -> String {
        var out = "", depth = 1, row = index
        var text = Substring(lines[index][start...])
        while true {
            for character in text {
                if character == "(" { depth += 1 }
                if character == ")" { depth -= 1; if depth == 0 { return out } }
                out.append(character)
            }
            row += 1
            guard row < lines.count else { return out }
            out.append(" ")
            text = Substring(lines[row])
        }
    }

    /// What is wrong with the configuration the call's `arguments` give the session, or nil.
    /// `keepsCookies`: the session for a server on this Mac, made from
    /// `URLSessionConfiguration.default` (the shared cookies) rather than `.ephemeral`.
    static func cacheProblem(_ arguments: String, before: ArraySlice<String>, keepsCookies: Bool = false) -> String? {
        let kind = keepsCookies ? "URLSessionConfiguration.default" : "URLSessionConfiguration.ephemeral"
        let configuration = (arguments.components(separatedBy: "policy:").first ?? "")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",")))
        switch configuration {
        case "", ".default", "URLSessionConfiguration.default":
            return "the default configuration (the shared disk cache)"
        case ".ephemeral", "URLSessionConfiguration.ephemeral":
            return keepsCookies ? "ephemeral, with cookies of its own: the server's session keeps the shared cookies"
                : "ephemeral, but with its own URL cache in memory: set urlCache = nil"
        default: break
        }
        guard configuration.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else {
            return "cannot tell what configuration `\(configuration)` is"
        }
        guard let made = before.lastIndex(where: { $0.contains("let \(configuration) = ") || $0.contains("var \(configuration) = ") }) else {
            return "`\(configuration)` is not made in the lines before the call"
        }
        let value = before[made].components(separatedBy: " = ").dropFirst().joined(separator: " = ").trimmingCharacters(in: .whitespaces)
        guard value == kind else {
            return "`\(configuration)` is `\(value)`, not \(kind)"
        }
        let sets = before[made...].map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("\(configuration).urlCache") }
        guard sets.contains("\(configuration).urlCache = nil") else { return "`\(configuration).urlCache = nil` is missing" }
        let others = sets.filter { $0 != "\(configuration).urlCache = nil" }
        return others.isEmpty ? nil : "`\(configuration)` is given a URL cache: \(others.joined(separator: "; "))"
    }
}
