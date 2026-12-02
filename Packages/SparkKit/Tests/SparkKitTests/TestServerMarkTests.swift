import Foundation
import Testing
@testable import SparkKit

/// The tests' servers say who answered (TestServerMark.swift).
@Suite struct TestServerMarkTests {
    @Test func theMarkTellsOursAStaleServerAndAnotherProcess() {
        let pid = TestServerMark.pid
        let ours = TestServerMark.value(id: 7, port: 21_391)
        #expect(ours == "\(pid)-7-21391")
        #expect(TestServerMark.verdict(ours, expected: ours) == .ours)
        #expect(TestServerMark.verdict(nil, expected: ours) == .unmarked)
        #expect(TestServerMark.verdict("\(pid)-3-21391", expected: ours) == .staleServer("\(pid)-3-21391"))
        #expect(TestServerMark.verdict("\(pid + 1)-7-21391", expected: ours) == .otherProcess("\(pid + 1)-7-21391"))
        #expect(TestServerMark.nextID() != TestServerMark.nextID())
    }

    /// A test server's answer carries its mark, also through the app's own session.
    @Test func aLoopbackListenersAnswerCarriesItsMark() async throws {
        let server = try await LoopbackListener { _ in (200, ["Content-Type": "application/json"], "{}") }
        defer { server.stop() }
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/mark/\(UUID().uuidString)"))
        let (_, response) = try await SecretSession.server.data(from: url)
        #expect(TestServerMark.check(response, expected: server.mark, ports: [server.port], what: "mark") == .ours)
        let fake = try await FakeSibling.start(appName: "Jammer")
        defer { fake.stop() }
        let (_, status) = try await SecretSession.local.data(from: try #require(URL(string: "http://127.0.0.1:\(fake.port)/api/v1/status")))
        let mark = (status as? HTTPURLResponse)?.value(forHTTPHeaderField: TestServerMark.header) ?? ""
        #expect(mark.hasPrefix("\(TestServerMark.pid)-") && mark.hasSuffix("-\(fake.port)"), "a fake sibling's answer: \(mark)")
    }

    /// No test server's answer is kept in the URL cache (`Cache-Control: no-store`). The app's
    /// sessions keep a 301 or a 308 on disk for good, under its URL, and the test runner's cache
    /// lives on between runs: an earlier run's 308 answered a later run's request to the same
    /// port, and that run's server was never asked (flake2). Here a 308 is asked for through the
    /// app's session, and the cache is read for half a second: nothing is kept.
    @Test func aTestServersRedirectIsNotKeptInTheURLCache() async throws {
        let elsewhere = try TestPorts.next()
        let server = try await LoopbackListener { _ in (308, ["Location": "http://127.0.0.1:\(elsewhere)/x"], "") }
        defer { server.stop() }
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/api/workspaces/\(UUID().uuidString)"))
        let session = SecretSession.server
        let (_, response) = try await session.data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == 308, "the redirect to another port is refused and returned")
        #expect(TestServerMark.check(response, expected: server.mark, ports: [server.port], what: "no-store") == .ours)
        let cache = session.configuration.urlCache ?? URLCache.shared
        let deadline = ContinuousClock.now + .milliseconds(500)
        var kept: CachedURLResponse?
        while kept == nil, ContinuousClock.now < deadline {
            kept = cache.cachedResponse(for: URLRequest(url: url))
            if kept == nil { try await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(kept == nil, "the 308 was kept in the URL cache: \((kept?.response as? HTTPURLResponse)?.statusCode ?? 0)")
    }
}
