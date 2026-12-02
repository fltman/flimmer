import Foundation

// A FLIMMER SERVER'S MEDIA NEED THE SESSION (videoproducer block F: `/uploads` serves a file only
// to a signed-in user who reaches it, middleware/uploads-access.ts).
//
// Two ways the session goes with a media request, both from here:
//  - `Authorization: Bearer <access token>` on every request the app builds itself for its own
//    server's media (`APIClient.mediaRequest(for:)`: the agent's `media.get`, `mediaBytes`,
//    `downloadAudio`, SoundFailureWatch). The token is copied here, behind a lock, so that
//    `mediaRequest` can stay `nonisolated`;
//  - the cookie `flimmer_media` in `HTTPCookieStorage.shared`, for what cannot add a header
//    (AVPlayer, AVURLAsset, AsyncImage, ImagePipeline and every session with the default
//    configuration). Local mode already works this way with the helper's secret
//    (`LocalServerEndpoint.installMediaCookies`). The cookie holds a MEDIA token
//    (`POST /api/auth/media-cookie`), which reads `/uploads` and nothing else; it is
//      * host-only: `.originURL` is the server's address, there is no `.domain`, so it goes to
//        that host and no other name (also for `localhost`: MediaCredentialTests);
//      * for the server's own port, and for the path `/uploads` only, never the API;
//      * HttpOnly, SameSite=Strict, and Secure only when the server's address is https, as the
//        server sets it (videoproducer 3e706fd: Secure follows how the request came, so plain
//        http, to this Mac or to a LAN address, gets a cookie the players still send);
//      * kept for the session only, never written to disk.
//    A new cookie replaces every earlier one (another server's too); signing out, or a session
//    that ended, removes it, and empties the media cache (`MediaCache`), so that the next
//    account on this Mac never sees the last one's pictures.
//  - AVPlayer cannot recover from a 401 in the middle of a film, so the cookie is renewed BEFORE
//    it expires: `APIClient.keepMediaCookieFresh`, when less than `refreshMargin` is left
//    (AppSession asks every five minutes and when the Mac wakes).

/// The session's media credentials for one `APIClient`. See the top of this file.
public final class MediaCredential: @unchecked Sendable {
    public static let cookieName = "flimmer_media"
    public static let cookiePath = "/uploads"
    /// How long before the cookie expires a new one is asked for.
    public static let refreshMargin: TimeInterval = 3600

    private let lock = NSLock()
    private var token: String?
    private var expiry: Date?
    public let storage: HTTPCookieStorage
    /// The server whose cookie `remove()` takes out (nil: every media cookie).
    public let server: URL?

    public init(storage: HTTPCookieStorage = .shared, server: URL? = nil) {
        self.storage = storage
        self.server = server
    }

    /// The access token a media request to the own server carries as Bearer (nil: none).
    public var bearer: String? {
        get { lock.withLock { token } }
        set { lock.withLock { token = newValue } }
    }

    /// When the installed cookie expires (nil: no cookie installed by this client).
    public var cookieExpiresAt: Date? { lock.withLock { expiry } }

    /// The cookie for `server`, or nil when its address has no host. See the top of this file.
    public static func cookie(value: String, server: URL) -> HTTPCookie? {
        guard let host = server.host, !host.isEmpty else { return nil }
        let https = server.scheme?.lowercased() == "https"
        let port = server.port ?? (https ? 443 : 80)
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: cookieName, .value: value, .originURL: server, .path: cookiePath,
            .port: String(port), .version: "1", .discard: "TRUE",
            HTTPCookiePropertyKey("HttpOnly"): "TRUE",
            .sameSitePolicy: HTTPCookieStringPolicy.sameSiteStrict.rawValue,
        ]
        if https { properties[.secure] = "TRUE" }
        return HTTPCookie(properties: properties)
    }

    /// Puts the cookie for `server` in the store, replacing every earlier media cookie.
    public func install(value: String, expiresAt: Date, server: URL) {
        Self.removeAll(from: storage)
        guard let cookie = Self.cookie(value: value, server: server) else { return }
        storage.setCookie(cookie)
        lock.withLock { expiry = expiresAt }
    }

    /// Removes the media cookie of this credential's server (signing out, a session that ended).
    public func remove() {
        if let server, let host = server.host?.lowercased() {
            let port = NSNumber(value: server.port ?? (server.scheme?.lowercased() == "https" ? 443 : 80))
            for cookie in storage.cookies ?? [] where cookie.name == Self.cookieName && cookie.domain.lowercased() == host
                && (cookie.portList ?? [port]).contains(port) {
                storage.deleteCookie(cookie)
            }
        } else {
            Self.removeAll(from: storage)
        }
        lock.withLock { expiry = nil }
    }

    /// Removes every media cookie in `storage`, of any server.
    public static func removeAll(from storage: HTTPCookieStorage = .shared) {
        for cookie in storage.cookies ?? [] where cookie.name == cookieName { storage.deleteCookie(cookie) }
    }

    /// When a JWT expires (its `exp`), read from its payload without checking it: the server decides.
    public static func expiry(ofJWT token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = object["exp"] as? Double else { return nil }
        return Date(timeIntervalSince1970: exp)
    }
}

/// The media the app keeps on disk and in memory for the signed-in user: ImagePipeline's URL
/// cache (1 GB) and what has registered here (its decoded pictures). `clear()` at sign-out.
public enum MediaCache {
    /// ImagePipeline's cache of fetched pictures (the canvas tiles), on disk only.
    ///
    /// No memory of its own: `removeAllCachedResponses` empties URLCache's
    /// memory at once and its disk on its own queue, and a read in between finds the answer on
    /// the disk and puts it back in the memory, where it stays after the disk is empty (macOS
    /// 27). A canvas tile asked for at sign-out kept the last account's picture for the rest of
    /// the run (`.returnCacheDataElseLoad` serves it without asking the server); so did
    /// MediaCredentialTests' own polling under load, when the picture had reached the disk
    /// before the sign-out. Without the memory a read in that moment still finds the picture
    /// on the disk, and nothing keeps it once the disk is empty. ImagePipeline keeps the
    /// decoded pictures itself (512 MB), so the bytes in memory were a second copy.
    public static let images = URLCache(memoryCapacity: 0, diskCapacity: 1 << 30)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [@Sendable () -> Void] = []

    /// `handler` runs at every `clear()`.
    public static func onClear(_ handler: @escaping @Sendable () -> Void) {
        lock.withLock { handlers.append(handler) }
    }

    /// Empties the cache (URLCache empties the disk on its own queue: an answer may be readable
    /// for a moment after this returns, and is gone for good when that is done, see `images`)
    /// and tells every handler.
    public static func clear() {
        images.removeAllCachedResponses()
        for handler in lock.withLock({ handlers }) { handler() }
    }
}
