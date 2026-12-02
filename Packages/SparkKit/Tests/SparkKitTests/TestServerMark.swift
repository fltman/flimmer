import Darwin
import Foundation
@testable import SparkKit

/// Every answer of the tests' own HTTP servers says which server gave it (flake2, 2026-11-26):
/// `X-Flimmer-Test-Server: <pid>-<server id>-<port>`, and `Cache-Control: no-store`.
///
/// Why. Twice the redirect tests' own client got an answer their server never gave: a redirect to
/// 127.0.0.1:21276, a port nothing in the process had, and 0 of the test's own requests at its
/// server. The answer came from the URL cache. The app's sessions (`SecretSession.server`,
/// `.local`, `.media`) used the shared disk cache (`.local` and the other sessions for this Mac no
/// longer do: they are ephemeral without a cache, and a client of a server on this Mac gets
/// `.serverOnThisMac`, without a cache, LoopbackCacheTests), and the test runner's cache
/// (~/Library/Caches/swiftpm-testing-helper/Cache.db) lives on between runs. A 301 or a 308 is
/// kept there for good, under its URL. A later run, in another process, whose server got the same
/// port was answered from the cache, and its server was never asked. The cache held such a 308 for
/// http://127.0.0.1:21391/api/workspaces, written by an earlier run six minutes before the failing
/// one, with exactly that Location.
///
/// So: no test server's answer is kept (`no-store`), the redirect tests ask for a path of their
/// own each round (an answer kept from before cannot match it), and a client that gets an answer
/// that is not its server's says where it came from (`explain`): the mark, the cache, and who
/// listens on the ports (`lsof`).
enum TestServerMark {
    static let header = "X-Flimmer-Test-Server"
    static let pid = getpid()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var lastID = 0

    /// A server id of its own in this process.
    static func nextID() -> Int { lock.withLock { lastID += 1; return lastID } }

    static func value(id: Int, port: Int) -> String { "\(pid)-\(id)-\(port)" }

    /// The header fields every answer of a test server carries.
    static func fields(id: Int, port: Int) -> [String: String] {
        [header: value(id: id, port: port), "Cache-Control": "no-store"]
    }

    /// An AgentHTTPServer handler whose answers carry the mark (the port is the one it answers on).
    static func marking(_ handler: @escaping AgentHTTPServer.Handler) -> AgentHTTPServer.Handler {
        let id = nextID()
        return { request, port in
            var response = await handler(request, port)
            for (name, value) in fields(id: id, port: Int(port)) where response.headers[name] == nil { response.headers[name] = value }
            return response
        }
    }

    enum Verdict: Equatable, CustomStringConvertible {
        case ours
        /// No mark: not a test server's answer, or one from before the marks (the cache).
        case unmarked
        /// Another server of this process (a stale one).
        case staleServer(String)
        /// Another process's server.
        case otherProcess(String)

        var description: String {
            switch self {
            case .ours: "ours"
            case .unmarked: "no mark (not a test server's answer, or one kept from before the marks)"
            case .staleServer(let mark): "another server of this process (\(mark))"
            case .otherProcess(let mark): "another process's server (\(mark), this process is \(TestServerMark.pid))"
            }
        }
    }

    static func verdict(_ mark: String?, expected: String) -> Verdict {
        guard let mark, !mark.isEmpty else { return .unmarked }
        if mark == expected { return .ours }
        return mark.hasPrefix("\(pid)-") ? .staleServer(mark) : .otherProcess(mark)
    }

    /// The mark of `response` against `expected`; a foreign or stale one is logged, with who
    /// listens on `ports`.
    @discardableResult
    static func check(_ response: URLResponse?, expected: String, ports: [Int], what: String) -> Verdict {
        let mark = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: header)
        let verdict = verdict(mark, expected: expected)
        if verdict != .ours { log("\(what): the answer is from \(verdict), not \(expected)\n" + listeners(ports)) }
        return verdict
    }

    /// Why the server at `url` saw none of the test's requests: what the URL cache holds for
    /// `url` (status, Location, mark), and who listens on `ports`. Logged and returned (for an
    /// expectation's comment). It reads the cache, it changes nothing.
    static func explain(_ url: URL, session: URLSession, expected: String, ports: [Int], what: String) -> String {
        var text = "\(what): the server \(expected) saw none of this test's requests to \(url.absoluteString)"
        if session.configuration.urlCache == nil {
            text += "\n  the session has no URL cache (an address on this Mac: SecretSession.swift)"
        } else if let kept = session.configuration.urlCache?.cachedResponse(for: URLRequest(url: url)), let http = kept.response as? HTTPURLResponse {
            let mark = http.value(forHTTPHeaderField: header)
            text += "\n  the URL cache holds an answer for it: \(http.statusCode), Location \(http.value(forHTTPHeaderField: "Location") ?? "none"), "
                + "from \(verdict(mark, expected: expected))"
        } else {
            text += "\n  the URL cache holds no answer for it"
        }
        text += "\n" + listeners(ports)
        log(text)
        return text
    }

    /// `lsof -nP -iTCP:<port> -sTCP:LISTEN` for each port: the pid and the command of every listener.
    static func listeners(_ ports: [Int]) -> String {
        ports.map { port in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            process.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN"]
            let out = Pipe()
            process.standardOutput = out
            process.standardError = out
            do { try process.run() } catch { return "  lsof :\(port): \(error)" }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map { "    \($0)" }
            return "  listeners on :\(port) (lsof, this process is \(pid)):\n" + (lines.isEmpty ? "    none" : lines.joined(separator: "\n"))
        }.joined(separator: "\n")
    }

    static func log(_ text: String) {
        FileHandle.standardError.write(Data("TEST-SERVER-MARK: \(text)\n".utf8))
    }
}
