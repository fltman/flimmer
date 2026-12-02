import Foundation

/// Links into Flimmer's public documentation. Defined once; the app shows them next to
/// connection errors.
public enum FlimmerLinks {
    /// The manual on Flimmer's site, its first page: Hjälp › Flimmer Manual (`CommandID.helpManual`).
    public static let manual = URL(string: "https://flimmer.brattoo.com/manual/")!

    /// The manual chapter "Köra en egen server": every user hosts their own Flimmer server.
    public static let runningServerManual = URL(string: "https://flimmer.brattoo.com/manual/15-running-the-server.html")!
    public static var runningServerTitle: String { L("links.runningServer.title") }

    /// The manual chapter on working on this Mac alone: no account, where the files are,
    /// backups and how to restore.
    public static let localModeManual = URL(string: "https://flimmer.brattoo.com/manual/22-working-on-this-mac.html")!
    public static var localModeTitle: String { L("links.localMode.title") }

    /// "<lead> Se Köra en egen server." with the chapter title as a link.
    public static func serverHint(lead: String) -> AttributedString {
        Localization.markdown(L("links.runningServer.hint", lead, runningServerTitle, runningServerManual.absoluteString))
    }
}

/// What answers at the configured server address, from its health endpoint.
///
/// The Flimmer server (videoproducer, `server/src/index.ts`) answers `GET /health` with
/// `{"status":"ok","timestamp":"<ISO 8601>","version":"1.0.0"}`. There is no `/api/health`.
/// The version is compared with `ServerCheck.minimumVersion`. Servers from before 1.0.0 send
/// no version at all, so a Flimmer-shaped answer without one counts as too old; a version
/// that isn't numeric (a development build, "nightly") is let through.
public enum ServerCheck: Sendable, Equatable {
    /// A Flimmer server answered (with its version when it reports one).
    case flimmer(version: String?)
    /// A Flimmer server answered, but older than this app supports. `version` is nil when the
    /// server reports none (every server before 1.0.0).
    case outdated(version: String?, minimum: String)
    /// Something answered, but not like a Flimmer server (HTML, 404, JSON of another shape).
    case notFlimmer
    /// Nothing answered: no connection, wrong host or port, or a proxy with nothing behind it.
    /// (Something that accepts the connection but doesn't speak HTTP is `notFlimmer`.)
    case unreachable

    public static let healthPath = "/health"
    /// The oldest server version this app works with. The one place it is set.
    public static let minimumVersion = "1.0.0"

    public var isFlimmer: Bool { if case .flimmer = self { true } else { false } }
    public var isOutdated: Bool { if case .outdated = self { true } else { false } }

    /// The text for the sign-in card and connection errors; nil when all is well.
    public var message: String? {
        switch self {
        case .flimmer: nil
        case .outdated(let version?, let minimum):
            L("server.outdated.version", version, minimum)
        case .outdated(nil, let minimum):
            L("server.outdated.noVersion", minimum)
        case .notFlimmer:
            L("server.notFlimmer")
        case .unreachable:
            ServerCheck.unreachableMessage
        }
    }

    /// Shown whenever the server cannot be reached.
    public static var unreachableMessage: String { L("server.unreachable") }

    /// `<server>/health`, keeping scheme, host and port (a path in the address is replaced, as
    /// for every API call).
    public static func healthURL(for server: URL) -> URL? {
        guard var comps = URLComponents(url: server, resolvingAgainstBaseURL: false), comps.host?.isEmpty == false
        else { return nil }
        comps.path = healthPath
        comps.query = nil
        comps.fragment = nil
        return comps.url
    }

    /// Whether an error from a sign-in style call may mean the address is wrong (nothing there,
    /// or something that isn't Flimmer), so the health endpoint is worth asking. Answers a
    /// Flimmer server gives on purpose (wrong password, validation, rate limit) are not.
    public static func worthChecking(after error: Error) -> Bool {
        switch error {
        case APIError.transport, APIError.decoding: true
        case APIError.server(let status, _, _): status == 0 || status == 404 || status == 405 || status >= 500
        case APIError.unauthorized, APIError.invalidCredentials: false
        case is URLError: true
        default: (error as NSError).domain == NSURLErrorDomain
        }
    }

    /// Classifies an HTTP answer from the health endpoint.
    public static func classify(status: Int, body: Data) -> ServerCheck {
        // A reverse proxy in front of a stopped server: as good as unreachable.
        if [502, 503, 504].contains(status) { return .unreachable }
        guard status == 200,
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              object["status"] as? String == "ok",
              object["timestamp"] is String
        else { return .notFlimmer }
        // Every server since 1.0.0 reports a version; one without is from before that.
        guard let version = (object["version"] as? String)?.trimmingCharacters(in: .whitespaces), !version.isEmpty
        else { return .outdated(version: nil, minimum: minimumVersion) }
        if let order = compareVersions(version, minimumVersion), order == .orderedAscending {
            return .outdated(version: version, minimum: minimumVersion)
        }
        return .flimmer(version: version)
    }

    /// Classifies a health request that failed without an HTTP answer. A connection that was
    /// accepted but answered with something that isn't HTTP (a database port such as
    /// http://localhost:5432, which simply hangs up) is something else listening, not a server
    /// that is down. Everything else (refused, unknown host, timeout, offline) is unreachable.
    public static func classify(error: Error) -> ServerCheck {
        switch (error as? URLError)?.code {
        case .badServerResponse?, .cannotParseResponse?, .networkConnectionLost?: .notFlimmer
        default: .unreachable
        }
    }

    /// Asks the server's health endpoint (no credentials, short timeout).
    public static func check(_ server: URL, session: URLSession = SecretSession.media, timeout: TimeInterval = 6) async -> ServerCheck {
        guard let url = healthURL(for: server) else { return .unreachable }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // A dropped connection is asked once more before it counts as "not Flimmer": a real
        // server restarting, or a network hiccup, rarely hangs up twice in a row.
        for attempt in 1...2 {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { return .notFlimmer }
                return classify(status: http.statusCode, body: data)
            } catch {
                if attempt == 1, (error as? URLError)?.code == .networkConnectionLost { continue }
                return classify(error: error)
            }
        }
        return .unreachable
    }

    /// Compares dotted numeric versions ("1.2" == "1.2.0"; a "v" prefix and a "-beta" suffix are
    /// ignored). Nil when either is not a numeric version, so the check is skipped.
    public static func compareVersions(_ a: String, _ b: String) -> ComparisonResult? {
        guard let left = numericParts(a), let right = numericParts(b) else { return nil }
        for i in 0..<max(left.count, right.count) {
            let l = i < left.count ? left[i] : 0
            let r = i < right.count ? right[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    private static func numericParts(_ version: String) -> [Int]? {
        var core = Substring(version.trimmingCharacters(in: .whitespaces))
        if core.first == "v" || core.first == "V" { core = core.dropFirst() }
        if let cut = core.firstIndex(where: { $0 == "-" || $0 == "+" }) { core = core[..<cut] }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.map { $0! }
    }
}
