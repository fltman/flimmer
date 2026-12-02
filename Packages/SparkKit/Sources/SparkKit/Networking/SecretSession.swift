import Foundation

// A SECRET NEVER FOLLOWS A REDIRECT TO A PLACE IT WAS NOT MEANT FOR.
//
// `URLSession` follows redirects by itself and builds the next request from the first one, with
// its headers. The app's requests carry secrets: the server session token (`Authorization:
// Bearer …`: `APIClient`, uploads, downloads, the script chat stream, the three WebSockets), and
// in local mode the helper's secret (`X-Flimmer-Secret` on every request; the port-bound
// cookie on media requests). The app never sends a provider key anywhere: keys are typed into
// the server's settings and stay on the server (or in the helper).
//
// THE RULE, in this one file:
//  - every `URLSession` in the app is made by `SecretSession.make` (or is one of its three
//    ready-made sessions), and each has a `RedirectGuard` as its delegate. A source test
//    (SecretSessionTests) fails on `URLSession(configuration:` or `URLSession.shared` anywhere
//    else in the sources.
//  - the guard REFUSES a redirect (completes with `nil`; the task ends with the 3xx answer
//    itself, and nothing is sent to the new address) when
//      * the request carries the local helper's secret, or the policy is `.never`: the helper
//        redirects nothing that the app asks for, so every redirect is refused;
//      * it goes to another host;
//      * it goes from https to http;
//      * it stays on a loopback host but goes to another port (another program on this Mac).
//    A redirect that stays on the same host (and port, on loopback) is followed, and the new
//    request is passed on EXACTLY as URLSession built it: nothing is stripped or added here.
//    (URLSession itself decides what the new request carries; SecretSessionTests records what
//    arrives.)
//  - a session for an address on this Mac (policy `.never`: the local helper, the siblings) is
//    `URLSessionConfiguration.ephemeral` with `urlCache = nil`; a Flimmer server on this Mac gets
//    `serverOnThisMac` (`forServer(at:)`), the default configuration with `urlCache = nil`, so
//    that its cookies stay shared. The default configuration keeps
//    answers in the shared disk cache, and a 301 or a 308 is kept there for good, under its URL:
//    a port on this Mac changes hands between launches, so an earlier owner's redirect would
//    answer the next one's request without asking it (flake2: the test runner's cache did exactly
//    that). LoopbackCacheTests reads the sources and fails a session for this Mac that has a cache.
//  - `.sameOriginWhenSecret` is for the session that also loads pictures from addresses
//    outside the server (which may redirect between hosts and carry nothing of ours): the rule
//    applies when the request has `Authorization`, `Cookie` or the helper's secret set on it.
//
// WHAT THE CALLER SEES. A refused redirect leaves the 3xx as the final answer. `APIClient`
// turns that into `APIError.redirectRefused(to:)`, whose text (Swedish) says that the server
// pointed to another address and that the login was not sent there.
//
// WHAT THIS CANNOT REACH. `AsyncImage`, `AVPlayer` and `AVURLAsset` load through the system's
// own sessions, which take no delegate. They carry no header of ours, only the cookies of the
// shared store: in local mode the helper's secret cookie, which the cookie's own port and path
// keep to the helper (`LocalServerEndpoint.mediaCookies`); from a Flimmer server the media
// cookie `flimmer_media`, host-only, for the server's port and `/uploads` (block F,
// Networking/MediaCredential.swift).
//
// MEDIA FROM THE OWN SERVER ALWAYS CARRY THE SESSION. A Flimmer server answers `/uploads` only
// to a signed-in user (block F). A session that does not share the cookie store (`local`, or an
// `.ephemeral` configuration) has no media cookie, so a request it sends for one of the
// server's own files must be built by `APIClient.mediaRequest(for:)`, which adds the Bearer
// token (and the helper's secret in local mode). SecretSessionTests reads the sources: no
// `make(.ephemeral` outside this file, and a file that resolves a media address and sends it
// through such a session builds the request with `mediaRequest(for:`.

/// When a session's redirects are refused. See the top of this file.
public enum RedirectPolicy: Sendable, Equatable {
    /// No redirect is followed (the local helper, sibling apps on this Mac).
    case never
    /// Followed only on the same host (same port too on loopback), never from https to http.
    case sameOrigin
    /// `sameOrigin` for a request that carries a secret; other requests redirect freely.
    case sameOriginWhenSecret
}

/// Why a redirect was refused.
public enum RedirectRefusal: String, Sendable, Equatable {
    case localHelper, policyNever, otherHost, httpsToHttp, otherLoopbackPort, notAnAddress
}

public final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    public let policy: RedirectPolicy

    public init(policy: RedirectPolicy) { self.policy = policy }

    static let secretHeaders = ["Authorization", "Cookie", LocalServerEndpoint.secretHeader]

    static func isLoopback(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return h == "localhost" || h == "::1" || h.hasPrefix("127.")
    }

    static func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "wss" ? 443 : 80) }
    static func isSecure(_ url: URL) -> Bool { ["https", "wss"].contains(url.scheme?.lowercased() ?? "") }

    /// The decision, as a function of the request that was sent and where the answer points.
    /// `nil`: follow it.
    public static func refusal(policy: RedirectPolicy, sent: URLRequest?, to target: URL?) -> RedirectRefusal? {
        let headers = sent?.allHTTPHeaderFields ?? [:]
        func has(_ name: String) -> Bool { headers.keys.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
        if has(LocalServerEndpoint.secretHeader) { return .localHelper }
        if policy == .never { return .policyNever }
        if policy == .sameOriginWhenSecret, !secretHeaders.contains(where: has) { return nil }
        guard let from = sent?.url, let fromHost = from.host?.lowercased(),
              let target, let toHost = target.host?.lowercased() else { return .notAnAddress }
        if fromHost != toHost { return .otherHost }
        if isSecure(from), !isSecure(target) { return .httpsToHttp }
        if isLoopback(fromHost), port(from) != port(target) { return .otherLoopbackPort }
        return nil
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // What was actually sent last (after an earlier, allowed redirect: that request).
        let sent = task.currentRequest ?? task.originalRequest
        completionHandler(Self.refusal(policy: policy, sent: sent, to: request.url) == nil ? request : nil)
    }
}

/// The one place the app's sessions are made. See the top of this file.
public enum SecretSession {
    /// A session whose redirects are held to `policy`. `delegate`-less sessions are not made.
    public static func make(_ configuration: URLSessionConfiguration = .default, policy: RedirectPolicy) -> URLSession {
        URLSession(configuration: configuration, delegate: RedirectGuard(policy: policy), delegateQueue: nil)
    }

    /// The session for a client of the Flimmer server at `baseURL` (`APIClient`, and what goes
    /// through its `secretSession`): `serverOnThisMac` when the server is on this Mac
    /// (127.0.0.1, localhost, ::1), else `server`. The address is fixed for a client: a new
    /// server address makes a new client (AppSession), which chooses again.
    public static func forServer(at baseURL: URL) -> URLSession {
        RedirectGuard.isLoopback(baseURL.host ?? "") ? serverOnThisMac : server
    }
    /// For a Flimmer server: the session token goes to that server's host only. The default
    /// configuration, as `URLSession.shared` has (shared cookies and cache).
    public static let server: URLSession = make(policy: .sameOrigin)
    /// For a Flimmer server on this Mac (the default address is http://localhost:3001): `server`
    /// without a URL cache (see the top of this file: a port on this Mac changes hands, so a kept
    /// 308 must not answer its next owner). NOT ephemeral: the default configuration, so the
    /// cookies, the credentials and the login are shared as for any other server.
    public static let serverOnThisMac: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        return make(config, policy: .sameOrigin)
    }()
    /// For the local helper: no redirect at all, and no URL cache, not even in memory (see the
    /// top of this file). Its cookies are its own, in memory: every request to the helper carries
    /// the secret in a header (`APIClient.prepare`); the media cookies are for the system's
    /// players (`LocalServerEndpoint.installMediaCookies`).
    public static let local: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        return make(config, policy: .never)
    }()
    /// For media and files by address (the server's own, or anywhere): the rule applies to a
    /// request that carries a secret.
    public static let media: URLSession = make(policy: .sameOriginWhenSecret)

    /// The statuses that are a redirect which was not followed.
    public static func isRefusedRedirect(_ response: URLResponse?) -> Bool {
        guard let http = response as? HTTPURLResponse else { return false }
        return [301, 302, 303, 307, 308].contains(http.statusCode)
    }

    /// The host a refused redirect pointed at, for the error's text. Never the whole address.
    public static func redirectTarget(_ response: URLResponse?) -> String {
        guard let http = response as? HTTPURLResponse, let location = http.value(forHTTPHeaderField: "Location"),
              let url = URL(string: location, relativeTo: http.url), let host = url.host else { return L("server.redirect.unknownAddress") }
        return url.port.map { "\(host):\($0)" } ?? host
    }
}
