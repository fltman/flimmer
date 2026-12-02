import Foundation

/// What never leaves Flimmer for a sibling app.
///
/// Glimmer and Jämmer get media as bytes (an upload to their own API) or as a file (a working
/// copy opened through LaunchServices). They never get the address of Flimmer's local helper,
/// its one-time secret or a session token: the helper answers nobody but Flimmer, and a sibling
/// that had its address could only be refused.
///
/// `SiblingClient` asks `check` before every request it sends, whatever built the request: the
/// round trips, the cover flow, or an assistant that put something it saw into a tool call. A
/// request that contains one of the registered values is not sent.
public final class SiblingPrivacy: @unchecked Sendable {
    public static let shared = SiblingPrivacy()

    private let lock = NSLock()
    private var fixed: [String: [String]] = [:]
    private var live: [String: @Sendable () -> [String]] = [:]

    public init() {}

    /// The local helper is running: its address in every form a URL takes, and its secret.
    public func protect(_ endpoint: LocalServerEndpoint) {
        set(["127.0.0.1:\(endpoint.port)", "localhost:\(endpoint.port)", "[::1]:\(endpoint.port)", endpoint.secret], for: "local-helper")
    }

    /// The local helper is gone (the app works against a server).
    public func forgetLocalHelper() { set([], for: "local-helper") }

    /// Registers values under a name; an empty list removes them. Values shorter than eight
    /// characters are ignored: they would match by accident.
    public func set(_ values: [String], for key: String) {
        let usable = values.filter { $0.count >= 8 }
        lock.withLock { fixed[key] = usable.isEmpty ? nil : usable }
    }

    /// Values that change (the session tokens): asked for at every request.
    public func setProvider(_ provider: (@Sendable () -> [String])?, for key: String) {
        lock.withLock { live[key] = provider }
    }

    var values: [String] {
        let (fixed, live) = lock.withLock { (self.fixed.values.flatMap { $0 }, Array(self.live.values)) }
        return fixed + live.flatMap { $0() }.filter { $0.count >= 8 }
    }

    /// Throws when `request` (its URL, headers or body) contains a protected value, or carries a
    /// header that belongs to the helper. The error never repeats the value.
    public func check(_ request: URLRequest, to sibling: Sibling) throws {
        let headers = request.allHTTPHeaderFields ?? [:]
        for name in headers.keys {
            let lower = name.lowercased()
            if lower == LocalServerEndpoint.secretHeader.lowercased() || lower == "authorization" || lower == "cookie" {
                throw SiblingError.privateData(sibling, L("siblingPrivacy.header", name))
            }
        }
        let values = values
        guard !values.isEmpty else { return }
        let url = request.url?.absoluteString ?? ""
        let decodedURL = url.removingPercentEncoding ?? url
        let headerText = headers.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        let body = request.httpBody ?? Data()
        // Text bodies (JSON steps, names) are compared without regard to case, like the URL; a
        // big binary body (audio) byte for byte. A JSON body writes "/" as "\/": both spellings.
        let bodyText = body.count <= 1 << 20 ? String(decoding: body, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/") : nil
        for value in values {
            let found = url.localizedCaseInsensitiveContains(value) || decodedURL.localizedCaseInsensitiveContains(value)
                || headerText.localizedCaseInsensitiveContains(value)
                || bodyText?.localizedCaseInsensitiveContains(value) ?? (body.range(of: Data(value.utf8)) != nil)
            if found { throw SiblingError.privateData(sibling, L("siblingPrivacy.localServer")) }
        }
    }
}
