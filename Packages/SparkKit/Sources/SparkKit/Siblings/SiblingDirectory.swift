import Foundation
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "siblings")

/// Finds the sibling apps' local agent APIs (the series' shared rules).
///
/// - `GET http://127.0.0.1:<port>/api/v1/status` on the first port (1 s: the first connection
///   can take longer than 300 ms on a loaded Mac), then on the reserve range (300 ms per port).
///   An actor, so it never probes on the main thread.
/// - A port that took the connection and did not answer in time (a sibling busy building or
///   transcribing) is asked once more, with `secondTryTimeout` (3 s), before it counts as not
///   running; so is the port of `quickCheck`. A refused connection (nobody listens) is not asked
///   again, so a sibling that has quit is noticed as quickly as before, and neither is a port that
///   answered as another app or another build.
/// - A port counts only if `app.name` is exactly the sibling's (`Jammer`): another app of the
///   family on a guessed port is skipped. Its `app.bundleID` must be the sibling's id in exactly
/// this build's sort (the series' shared rules): release with release, debug with debug, guest with
///   guest. A sibling too old to report it is accepted on its name by a release or debug build,
///   never by a guest.
/// - The port is kept in memory. The first failed call forgets it, so the next one searches again.
/// - Nothing leaves the Mac: only 127.0.0.1 is ever asked.
public actor SiblingDirectory {
    public static let shared = SiblingDirectory()

    /// Who is asking (`X-Sibling`).
    public nonisolated let caller: Sibling
    /// For the first port of a sibling.
    public nonisolated let firstPortTimeout: TimeInterval
    /// For each port of the reserve range.
    public nonisolated let probeTimeout: TimeInterval
    /// Which builds of the siblings count: the ones of this build's sort.
    public nonisolated let kind: SiblingKind
    private let session: URLSession
    /// What never goes to a sibling; every client of this directory checks its requests against it.
    public nonisolated let privacy: SiblingPrivacy
    private var known: [String: Int] = [:]
    /// Probes that ran (port numbers, in order; a second try at a port is one more), for tests.
    public private(set) var probed: [Int] = []

    /// The timeout of the second try at a port that took the connection and did not answer in time.
    public static let secondTryTimeout: TimeInterval = 3

    public init(caller: Sibling = .me, firstPortTimeout: TimeInterval = 1, probeTimeout: TimeInterval = 0.3,
                kind: SiblingKind = .current, session: URLSession? = nil, privacy: SiblingPrivacy = .shared) {
        self.privacy = privacy
        self.caller = caller
        self.kind = kind
        self.firstPortTimeout = firstPortTimeout
        self.probeTimeout = probeTimeout
        self.session = session ?? Self.makeSession()
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.connectionProxyDictionary = [:]
        return SecretSession.make(config, policy: .never)   // a sibling on this Mac redirects nothing
    }

    /// The remembered port, without probing.
    public func cachedPort(of sibling: Sibling) -> Int? { known[sibling.slug] }

    /// The remembered port, or the first that answers as `sibling`; nil when it is not running.
    public func port(of sibling: Sibling) async -> Int? {
        if let port = known[sibling.slug] { return port }
        return await discover(sibling)
    }

    /// Searches again: the first port, then the range, in order. A port that took the
    /// connection and timed out is asked once more before the next one.
    @discardableResult
    public func discover(_ sibling: Sibling) async -> Int? {
        known[sibling.slug] = nil
        for (i, port) in sibling.ports.enumerated() {
            if await probe(port, as: sibling, timeout: i == 0 ? firstPortTimeout : probeTimeout) {
                known[sibling.slug] = port
                return port
            }
        }
        return nil
    }

    /// A short check whether `sibling` answers (for `GET /api/v1/status`, in the background):
    /// only its remembered port, else its first port, with `timeout`, never the whole range;
    /// once more with `secondTryTimeout` when that port took the connection and timed out.
    /// The port when it answers as the sibling (it is remembered), nil when not (a remembered
    /// port that no longer answers is forgotten).
    public func quickCheck(_ sibling: Sibling, timeout: TimeInterval) async -> Int? {
        let port = known[sibling.slug] ?? sibling.ports.first ?? 0
        if await probe(port, as: sibling, timeout: timeout) {
            known[sibling.slug] = port
            return port
        }
        if known[sibling.slug] == port { known[sibling.slug] = nil }
        return nil
    }

    /// Drops the remembered port (after a failed call).
    public func forget(_ sibling: Sibling) { known[sibling.slug] = nil }

    /// A client for the running sibling; throws `.notRunning` when no port answers as it.
    public func client(for sibling: Sibling) async throws -> SiblingClient {
        guard let port = await port(of: sibling) else { throw SiblingError.notRunning(sibling) }
        return SiblingClient(sibling: sibling, port: port, caller: caller, session: session, directory: self, privacy: privacy)
    }

    /// What one try at a port found.
    enum ProbeOutcome: Equatable, Sendable {
        /// It answered as the sibling, of this build's sort.
        case paired
        /// Nobody listens there (the connection was refused): not asked again.
        case refused
        /// It took the connection and did not answer within the timeout (`NSURLErrorTimedOut`):
        /// the only outcome that gets a second try.
        case timedOut
        /// It answered, but not as the sibling (another app, another build, no status), or the
        /// request failed otherwise: not asked again.
        case notTheSibling
    }

    /// One try, and a second with `secondTryTimeout` when the first timed out after the port took
    /// the connection. True when the port answered as the sibling.
    private func probe(_ port: Int, as sibling: Sibling, timeout: TimeInterval) async -> Bool {
        switch await probeOnce(port, as: sibling, timeout: timeout) {
        case .paired: return true
        case .timedOut:
            log.notice("\(sibling.appName, privacy: .public) on port \(port) took the connection and did not answer within \(timeout, privacy: .public) s; asking once more")
            return await probeOnce(port, as: sibling, timeout: Self.secondTryTimeout) == .paired
        case .refused, .notTheSibling: return false
        }
    }

    private func probeOnce(_ port: Int, as sibling: Sibling, timeout: TimeInterval) async -> ProbeOutcome {
        probed.append(port)
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/v1/status") else { return .notTheSibling }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        SiblingClient.addHeaders(&request, sibling: sibling, caller: caller)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            return .timedOut
        } catch let error as URLError where error.code == .cannotConnectToHost {
            return .refused
        } catch {
            return .notTheSibling
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let status = try? JSONDecoder().decode(JSONValue.self, from: data) else { return .notTheSibling }
        switch Self.pairing(status, sibling: sibling, kind: kind) {
        case .sameBuild: return .paired
        case .nameOnly:
            log.notice("\(sibling.appName, privacy: .public) on port \(port) reports no app.bundleID; paired on app.name only")
            return .paired
        case .otherBuild(let id):
            log.notice("\(sibling.appName, privacy: .public) on port \(port) is \(id, privacy: .public), not this build's \(sibling.bundleIdentifier(for: self.kind), privacy: .public); skipped")
            return .notTheSibling
        case .noBundleID:
            log.notice("\(sibling.appName, privacy: .public) on port \(port) reports no app.bundleID; a guest copy pairs only with a guest, so it is skipped")
            return .notTheSibling
        case .notTheSibling:
            return .notTheSibling
        }
    }

    /// How a `GET /api/v1/status` answer matches `sibling` from a build of `kind`.
    public enum Pairing: Equatable, Sendable {
        /// `app.name` and `app.bundleID` are the sibling's, in this flavour.
        case sameBuild
        /// `app.name` is right and there is no `app.bundleID` (a sibling from before it was
        /// reported): accepted, since nothing tells the builds apart.
        case nameOnly
        /// The right app, another sort (a release copy seen from a debug build, a debug build
        /// seen from a guest, …): skipped.
        case otherBuild(String)
        /// The right app without `app.bundleID`, seen from a guest copy, which cannot tell its
        /// sort: skipped.
        case noBundleID
        /// Another app, or no status at all.
        case notTheSibling
    }

    public static func pairing(_ status: JSONValue, sibling: Sibling, kind: SiblingKind) -> Pairing {
        guard let app = status["app"], app["name"]?.stringValue == sibling.appName else { return .notTheSibling }
        guard let id = app["bundleID"]?.stringValue, !id.isEmpty else { return kind == .guest ? .noBundleID : .nameOnly }
        return sibling.accepts(id, as: kind) ? .sameBuild : .otherBuild(id)
    }
}
