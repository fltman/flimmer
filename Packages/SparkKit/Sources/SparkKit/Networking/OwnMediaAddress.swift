import Foundation

// AN OWN FILE'S ADDRESS IS RESOLVED AGAINST THE SERVER THE APP IS CONNECTED TO.
//
// The one definition, shared in spirit with the server (videoproducer
// `server/src/lib/own-address.ts`): a media address names one of the server's own files when
// its path starts with `/uploads/`, and
//   - it has no host (`/uploads/…`: what the server stores today), or
//   - its host is loopback (`localhost`, `127.0.0.1`, `[::1]`) on ANY port: what older server
//     code stored (`http://localhost:3001/uploads/…`), or
//   - its host is the connected server's own, on whatever port or scheme (the server has
//     moved to another port, or behind TLS).
//
// WHY. A server that moved left every stored absolute address pointing at its old place: the
// canvas went grey, the lightbox could not play. And worse than grey: `localhost:3001` is THIS
// Mac to the app, whatever the server meant by it, so fetching the address as written sends a
// request to whatever program listens on that port here. So:
//   - an own address is fetched from the connected server, never as written;
//   - a loopback or own-host address under `/uploads/` that cannot be an own file (user info,
//     `..` or `.` segments, also percent-encoded, a backslash) is not fetched at all (nil);
//   - every other absolute address (a provider's CDN, a ComfyUI on this Mac at
//     `http://localhost:8188/view?…`) is left exactly as it is.
//
// What the app cannot know: a former host NAME of the server (it was `nas.local`, it is
// `flimmer.example.com`). Such an address stays as written; the operator's
// `npm run normalize:urls -- --also-host` rewrites those in the database.
public enum OwnMediaAddress {
    /// What an address is to the app.
    public enum Kind: Equatable, Sendable {
        /// One of the server's own files: this path (with its query, as written) on the connected server.
        case own(path: String)
        /// Looks like an own file but cannot be one. Never fetched.
        case refused
        /// Anything else: left alone.
        case other
    }

    /// `localhost`, `127.0.0.1` or `::1` (with or without brackets).
    public static func isLoopback(host: String) -> Bool {
        ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
    }

    /// See the top of this file. `server`: the address the app is connected to.
    public static func classify(_ address: String, server: URL) -> Kind {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/uploads/") { return safeUploadsPath(trimmed) ? .own(path: trimmed) : .refused }
        guard let range = trimmed.range(of: #"^https?://"#, options: [.regularExpression, .caseInsensitive]) else { return .other }
        // The authority as written (up to the first `/`, `?`, `#` or `\`), not as a parser folds it.
        let rest = trimmed[range.upperBound...]
        let end = rest.firstIndex(where: { "/?#\\".contains($0) }) ?? rest.endIndex
        let authority = String(rest[..<end])
        let path = String(rest[end...])
        let hasUserInfo = authority.contains("@")
        let hostPort = authority.split(separator: "@", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        let host = hostOnly(hostPort)
        let ownHost = isLoopback(host: host) || (!host.isEmpty && host == (server.host ?? "").lowercased())
        guard ownHost, path.hasPrefix("/uploads/") || path.hasPrefix("\\uploads") else { return .other }
        if hasUserInfo || !safeUploadsPath(path) { return .refused }
        return .own(path: path)
    }

    /// The address a media reference is fetched from, or nil when it must not be fetched (or is
    /// not an address). An own file: on `server`. Another absolute address: itself. A relative
    /// path that is not under `/uploads/`: joined with `server`, as before.
    public static func resolve(_ address: String, server: URL) -> URL? {
        switch classify(address, server: server) {
        case .own(let path): return URL(string: path, relativeTo: server)?.absoluteURL
        case .refused: return nil
        case .other:
            let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("//") { return nil }   // a protocol-relative address is another host
            if trimmed.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) != nil { return URL(string: trimmed) }
            return URL(string: trimmed, relativeTo: server)?.absoluteURL
        }
    }

    /// `host` of `host:port`, lowercased; an IPv6 literal keeps its brackets.
    private static func hostOnly(_ hostPort: String) -> String {
        let lower = hostPort.lowercased()
        if lower.hasPrefix("["), let close = lower.firstIndex(of: "]") { return String(lower[...close]) }
        return lower.split(separator: ":", omittingEmptySubsequences: false).first.map(String.init) ?? lower
    }

    /// A path under `/uploads/` with no `.`/`..` segment (also percent-encoded, also encoded
    /// twice), no backslash and no empty segment. Query and fragment are not part of the path.
    private static func safeUploadsPath(_ pathAndMore: String) -> Bool {
        let path = String(pathAndMore.prefix(while: { $0 != "?" && $0 != "#" }))
        var forms = [path]
        var current = path
        for _ in 0..<3 {
            guard let decoded = current.removingPercentEncoding, decoded != current else { break }
            forms.append(decoded)
            current = decoded
        }
        for form in forms {
            if form.contains("\\") || form.contains("\0") { return false }
            let segments = form.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
            if segments.first != "uploads" || segments.count < 2 { return false }
            if segments.contains(where: { $0 == "." || $0 == ".." }) || segments.contains(where: { $0.isEmpty }) { return false }
        }
        return true
    }
}
