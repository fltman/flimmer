import Foundation
import Network
import Testing
@testable import SparkKit

@Suite struct ServerCheckTests {
    private func body(_ text: String) -> Data { Data(text.utf8) }

    @Test func healthResponseOfTheFlimmerServerIsRecognised() {
        // What videoproducer's `GET /health` sends since 1.0.0.
        let check = ServerCheck.classify(status: 200, body: body(#"{"status":"ok","timestamp":"2026-11-15T10:00:00.000Z","version":"1.0.0"}"#))
        #expect(check == .flimmer(version: "1.0.0"))
        #expect(check.isFlimmer)
        #expect(!check.isOutdated)
        #expect(check.message == nil)
    }

    @Test func aFlimmerServerWithoutAVersionIsTooOld() {
        // Exactly what servers before 1.0.0 send: no version at all.
        let check = ServerCheck.classify(status: 200, body: body(#"{"status":"ok","timestamp":"2026-11-15T10:00:00.000Z"}"#))
        #expect(check == .outdated(version: nil, minimum: ServerCheck.minimumVersion))
        #expect(check.isOutdated)
        #expect(!check.isFlimmer)
        #expect(check.message?.contains(ServerCheck.minimumVersion) == true)
        #expect(check.message == L("server.outdated.noVersion", ServerCheck.minimumVersion))
        // An empty version string is no version.
        #expect(ServerCheck.classify(status: 200, body: body(#"{"status":"ok","timestamp":"t","version":" "}"#)).isOutdated)
    }

    @Test(.swedish) func theMinimumIsOnePointZero() {
        #expect(ServerCheck.minimumVersion == "1.0.0")
        let old = ServerCheck.classify(status: 200, body: body(#"{"status":"ok","timestamp":"t","version":"0.9.9"}"#))
        #expect(old.message == "Servern kör Flimmer 0.9.9, men appen behöver minst 1.0.0. Uppdatera din server.")
    }

    @Test func htmlIsNotFlimmer() {
        let check = ServerCheck.classify(status: 200, body: body("<!doctype html><html><body>Welcome to nginx</body></html>"))
        #expect(check == .notFlimmer)
        #expect(check.message == L("server.notFlimmer"))
    }

    @Test func missingEndpointIsNotFlimmer() {
        #expect(ServerCheck.classify(status: 404, body: body("<pre>Cannot GET /health</pre>")) == .notFlimmer)
        #expect(ServerCheck.classify(status: 404, body: body(#"{"error":"Not found"}"#)) == .notFlimmer)
        #expect(ServerCheck.classify(status: 401, body: body("")) == .notFlimmer)
    }

    @Test func jsonOfAnotherShapeIsNotFlimmer() {
        #expect(ServerCheck.classify(status: 200, body: body(#"{"status":"ok"}"#)) == .notFlimmer)
        #expect(ServerCheck.classify(status: 200, body: body(#"{"status":"UP","timestamp":"x"}"#)) == .notFlimmer)
        #expect(ServerCheck.classify(status: 200, body: body(#"[{"status":"ok","timestamp":"x"}]"#)) == .notFlimmer)
        #expect(ServerCheck.classify(status: 200, body: body(#"{"status":true,"timestamp":"x"}"#)) == .notFlimmer)
        #expect(ServerCheck.classify(status: 200, body: Data()) == .notFlimmer)
    }

    @Test func proxyWithNothingBehindItIsUnreachable() {
        for status in [502, 503, 504] {
            #expect(ServerCheck.classify(status: status, body: body("<html>Bad Gateway</html>")) == .unreachable)
        }
        #expect(ServerCheck.classify(status: 500, body: body("oops")) == .notFlimmer)
    }

    @Test(.swedish) func reportedVersionIsComparedWithTheMinimum() {
        let ok = ServerCheck.classify(status: 200, body: body(#"{"status":"ok","timestamp":"t","version":"1.4.2"}"#))
        #expect(ok == .flimmer(version: "1.4.2"))
        let same = ServerCheck.classify(status: 200, body: body(#"{"status":"ok","timestamp":"t","version":"\#(ServerCheck.minimumVersion)"}"#))
        #expect(same.isFlimmer)
        let old = ServerCheck.classify(status: 200, body: body(#"{"status":"ok","timestamp":"t","version":"0.9.1"}"#))
        #expect(old == .outdated(version: "0.9.1", minimum: ServerCheck.minimumVersion))
        #expect(old.message?.contains("Uppdatera din server") == true)
        // A version that isn't numeric skips the check rather than blocking.
        let odd = ServerCheck.classify(status: 200, body: body(#"{"status":"ok","timestamp":"t","version":"nightly"}"#))
        #expect(odd == .flimmer(version: "nightly"))
        // A non-string version is no version, so too old.
        #expect(ServerCheck.classify(status: 200, body: body(#"{"status":"ok","timestamp":"t","version":2}"#))
                == .outdated(version: nil, minimum: ServerCheck.minimumVersion))
    }

    @Test func versionComparison() {
        #expect(ServerCheck.compareVersions("1.2", "1.2.0") == .orderedSame)
        #expect(ServerCheck.compareVersions("v1.10.0", "1.9.9") == .orderedDescending)
        #expect(ServerCheck.compareVersions("1.0.0-beta.2", "1.0.1") == .orderedAscending)
        #expect(ServerCheck.compareVersions("2", "10") == .orderedAscending)
        #expect(ServerCheck.compareVersions("1.x", "1.0") == nil)
        #expect(ServerCheck.compareVersions("", "1.0") == nil)
    }

    @Test func healthURLKeepsOriginAndReplacesThePath() {
        #expect(ServerCheck.healthURL(for: URL(string: "http://localhost:3001")!)?.absoluteString == "http://localhost:3001/health")
        #expect(ServerCheck.healthURL(for: URL(string: "https://film.example.se/app?x=1")!)?.absoluteString == "https://film.example.se/health")
        #expect(ServerCheck.healthURL(for: URL(string: "localhost:3001")!) == nil)
    }

    @Test func messagesPointAtTheOwnServer() {
        #expect(ServerCheck.unreachable.message == ServerCheck.unreachableMessage)
        #expect(ServerCheck.unreachableMessage == L("server.unreachable"))
        #expect(FlimmerLinks.runningServerManual.absoluteString == "https://flimmer.brattoo.com/manual/15-running-the-server.html")
    }

    @Test func aConnectionWithoutAnHTTPAnswerIsNotFlimmer() {
        #expect(ServerCheck.classify(error: URLError(.networkConnectionLost)) == .notFlimmer)
        #expect(ServerCheck.classify(error: URLError(.badServerResponse)) == .notFlimmer)
        #expect(ServerCheck.classify(error: URLError(.cannotParseResponse)) == .notFlimmer)
        #expect(ServerCheck.classify(error: URLError(.cannotConnectToHost)) == .unreachable)
        #expect(ServerCheck.classify(error: URLError(.cannotFindHost)) == .unreachable)
        #expect(ServerCheck.classify(error: URLError(.timedOut)) == .unreachable)
        #expect(ServerCheck.classify(error: URLError(.notConnectedToInternet)) == .unreachable)
        #expect(ServerCheck.classify(error: CancellationError()) == .unreachable)
    }

    @Test func onlyAddressLikeErrorsAreWorthChecking() {
        #expect(ServerCheck.worthChecking(after: APIError.transport("Could not connect")))
        #expect(ServerCheck.worthChecking(after: APIError.decoding("POST /api/auth/login")))
        #expect(ServerCheck.worthChecking(after: APIError.server(status: 404, message: "not found")))
        #expect(ServerCheck.worthChecking(after: APIError.server(status: 502, message: "bad gateway")))
        #expect(ServerCheck.worthChecking(after: URLError(.cannotConnectToHost)))
        #expect(!ServerCheck.worthChecking(after: APIError.invalidCredentials))
        #expect(!ServerCheck.worthChecking(after: APIError.unauthorized))
        #expect(!ServerCheck.worthChecking(after: APIError.server(status: 400, message: "Validation failed")))
        #expect(!ServerCheck.worthChecking(after: APIError.server(status: 429, message: "Too many requests")))
    }
}

/// `check` against real loopback listeners (no outside network).
@Suite struct ServerCheckLoopbackTests {
    private func serve(_ response: AgentHTTPResponse) async throws -> (AgentHTTPServer, URL) {
        let server = AgentHTTPServer(handler: TestServerMark.marking { _, _ in response })
        let port = try await server.start(ports: try TestPorts.block(3))
        return (server, URL(string: "http://127.0.0.1:\(port)")!)
    }

    @Test func flimmerHealthAnswers() async throws {
        let (server, url) = try await serve(.json(.object(["status": "ok", "timestamp": "2026-11-15T10:00:00.000Z", "version": "1.0.0"])))
        defer { server.stop() }
        #expect(await ServerCheck.check(url) == .flimmer(version: "1.0.0"))
    }

    @Test func serverWithoutVersionAnswersAsTooOld() async throws {
        let (server, url) = try await serve(.json(.object(["status": "ok", "timestamp": "2026-11-15T10:00:00.000Z"])))
        defer { server.stop() }
        #expect(await ServerCheck.check(url) == .outdated(version: nil, minimum: ServerCheck.minimumVersion))
    }

    @Test func someOtherWebServerAnswers() async throws {
        let html = AgentHTTPResponse(status: 200, contentType: "text/html", body: Data("<html><body>Hello</body></html>".utf8))
        let (server, url) = try await serve(html)
        defer { server.stop() }
        #expect(await ServerCheck.check(url) == .notFlimmer)
    }

    /// A port held by TestPorts.Held: it refuses the connection, and nobody can bind it while the
    /// test holds it. It used to be a server started and stopped, whose port
    /// another test's server could take in the moment after (it answered, 2026-11-26).
    @Test func closedPortIsUnreachable() async throws {
        let held = try TestPorts.Held()
        defer { held.close() }
        #expect(await ServerCheck.check(URL(string: "http://127.0.0.1:\(held.port)")!, timeout: 3) == .unreachable)
    }

    @Test func somethingThatIsNotHTTPIsNotFlimmer() async throws {
        // Like a database port (http://localhost:5432): accepts the connection, reads the
        // request, hangs up without an HTTP answer.
        let (listener, port) = try await TestPorts.listener { listener in
            listener.newConnectionHandler = { connection in
                connection.start(queue: .global())
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                    connection.send(content: Data("N".utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
        defer { listener.cancel() }
        #expect(await ServerCheck.check(URL(string: "http://127.0.0.1:\(port)")!, timeout: 3) == .notFlimmer)
    }
}
