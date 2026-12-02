import Foundation

/// The `app` object of `status.get`: which program answers. `bundleID` tells a debug build, a
/// release build and a guest copy apart; `pid` and `port` let the one who started a copy talk
/// to the process it started and not to whatever answers on the first port (the series' shared rules).
public enum AgentStatus {
    public static func app(name: String, version: String, build: String, bundleID: String, pid: Int, port: Int?) -> [String: JSONValue] {
        ["name": .string(name), "version": .string(version), "build": .string(build), "bundleID": .string(bundleID),
         "pid": .number(Double(pid)), "port": port.map { .number(Double($0)) } ?? .null]
    }
}

// MEDIA BY ADDRESS ON THE AGENT API ITSELF (`media.get`, GET /api/v1/media?path=/uploads/…).
//
// A media `url` in an answer is the stored value: `/uploads/…`, or in an older library an
// absolute address that points nowhere once the server has moved. And in standalone mode the
// file is only served to Flimmer itself (the helper's secret), on a port that changes. So
// beside every such `url` an answer carries:
//   - `mediaPath`: the own file's path, `/uploads/…`, whatever form was stored; null when the
//     address is not one of the server's own files (a provider's address, another host);
//   - `mediaUrl`: an address on the agent API that returns the bytes; null exactly when
//     `mediaPath` is.
// Flimmer fetches the file itself, in the user's session, and passes the bytes on. One form
// for both modes; a caller never gets the helper's address, its secret or a cookie.
//
// WHAT IS SERVED: only a file the OPEN PROJECT shows (its canvas, its shots' takes, its sound,
// its cover): the narrowest reading of "a file the signed-in user may see". A reader (viewer)
// of the project gets exactly what the project shows them and nothing else on the server; any
// other path is 404, with no hint of whether it exists, and the server is not asked.
//
// WHAT IS NEVER FOLLOWED: a path with `..`, `.` or an empty segment (also percent-encoded, to
// three levels), a backslash, a query or a fragment is 400 before anything is asked. A
// redirect from the server is never followed (the bytes come from the server's own `/uploads`
// or not at all). A link in the storage folder that leads out of it is refused by the server
// that serves `/uploads` (videoproducer lib/uploads-static.ts: 404); the agent API itself
// never opens a file on disk.
public enum AgentMedia {
    /// The most one answer carries: 64 MB (the agent API holds an answer in memory). A larger
    /// file is not sent whole: ask for parts of it with `Range`, each at most this large. A
    /// larger answer is 422 `too_large`, with the file's size.
    public static let maxAnswerBytes: Int64 = 64 * 1024 * 1024

    /// How many bytes a `Range` (already checked by `range(_:)`) asks for of a file of `total`
    /// bytes; nil when the file has no such range (the server answers 416).
    public static func partLength(range: String, total: Int64) -> Int64? {
        let spec = range.dropFirst("bytes=".count).split(separator: "-", omittingEmptySubsequences: false)
        guard spec.count == 2, total > 0 else { return nil }
        if spec[0].isEmpty { return Int64(spec[1]).map { min($0, total) } }   // the last n bytes
        guard let first = Int64(spec[0]), first < total else { return nil }
        let last = spec[1].isEmpty ? total - 1 : min(Int64(spec[1]) ?? total - 1, total - 1)
        return last >= first ? last - first + 1 : nil
    }

    private static let anyServer = URL(string: "http://127.0.0.1")!

    /// The own file's path of a stored address, `/uploads/…` without query or fragment; nil
    /// when the address is not one of the server's own files. `server`: the connected server
    /// (an old absolute address on its host counts; one on loopback always does).
    public static func mediaPath(of stored: String, server: URL?) -> String? {
        guard case .own(let path) = OwnMediaAddress.classify(stored, server: server ?? anyServer) else { return nil }
        return String(path.prefix { $0 != "?" && $0 != "#" })
    }

    /// The address on the agent API that returns the bytes of `path`.
    public static func mediaURL(path: String, port: Int) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return "http://127.0.0.1:\(port)/api/v1/media?path=\(path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path)"
    }

    /// `mediaPath` and `mediaUrl` for a stored address (both null together).
    public static func fields(for stored: String?, server: URL?, port: Int?) -> (mediaPath: JSONValue, mediaUrl: JSONValue) {
        guard let stored, let port, let path = mediaPath(of: stored, server: server) else { return (.null, .null) }
        return (.string(path), .string(mediaURL(path: path, port: port)))
    }

    /// Adds `mediaPath` and `mediaUrl` beside `url` in an object that has one.
    public static func adding(to object: [String: JSONValue], server: URL?, port: Int?) -> [String: JSONValue] {
        var object = object
        let fields = fields(for: object["url"]?.stringValue, server: server, port: port)
        object["mediaPath"] = fields.mediaPath
        object["mediaUrl"] = fields.mediaUrl
        return object
    }

    /// What `canvas.get` adds to a node that has a file (a picture, a film, a sound, a model):
    /// `url` as it is stored, `mediaPath` and `mediaUrl` beside it (the same three as an entry
    /// of a job's `media` list), `fileMissing` (always, true or false) and, when the file is
    /// missing, `state` (`thumbnailOnly` or `gone`, as `media.missing`). A node without a
    /// file (a note, a text, a frame) gets none of them. A file that is `gone` keeps its
    /// `mediaUrl`: asking for it answers 404, which is the truth about it.
    public static func canvasNodeFields(url: String?, missing: MediaAvailability?, server: URL?, port: Int?) -> [String: JSONValue] {
        guard let url, !url.isEmpty else { return [:] }
        var fields = adding(to: ["url": .string(url)], server: server, port: port)
        fields["fileMissing"] = .bool(missing != nil)
        if let missing { fields["state"] = .string(AgentMissingMedia.state(missing)) }
        return fields
    }

    /// Adds `media` beside a list `urls`: ONE list of objects, one per address in the same
    /// order, each `{url, mediaPath, mediaUrl}` (`url` as it is stored; the other two null
    /// where the address is not an own file). `urls` stays as it was. An object without
    /// `urls` is returned as it is.
    public static func addingMedia(to object: [String: JSONValue], server: URL?, port: Int?) -> [String: JSONValue] {
        guard case .array(let urls)? = object["urls"] else { return object }
        var object = object
        object["media"] = .array(urls.map { url in
            let found = fields(for: url.stringValue, server: server, port: port)
            return .object(["url": url, "mediaPath": found.mediaPath, "mediaUrl": found.mediaUrl])
        })
        return object
    }

    /// The `path` parameter as an own file's path; 400 `bad_request` for anything else.
    public static func requestedPath(_ raw: String) throws -> String {
        let refusal = AgentAPIError(.badRequest, "\"path\" must be the path of one of the server's own files: it starts with /uploads/, and has no \"..\", no query and no other host. Use the mediaPath of an answer as it is.")
        guard raw.hasPrefix("/uploads/"), !raw.contains("?"), !raw.contains("#"), !raw.contains("%"),
              case .own(let path) = OwnMediaAddress.classify(raw, server: anyServer), path == raw else { throw refusal }
        return raw
    }

    /// A `Range` header the API passes on: one range of bytes (`bytes=0-99`, `bytes=100-`,
    /// `bytes=-500`). Nil for no header; 400 for anything else (several ranges, another unit).
    public static func range(_ header: String?) throws -> String? {
        guard let header = header?.trimmingCharacters(in: .whitespaces), !header.isEmpty else { return nil }
        guard let match = header.wholeMatch(of: /bytes=(\d*)-(\d*)/), !(match.1.isEmpty && match.2.isEmpty) else {
            throw AgentAPIError(.badRequest, "The Range header must be one range of bytes: bytes=0-99, bytes=100- or bytes=-500.")
        }
        if let first = Int64(match.1), let last = Int64(match.2), last < first {
            throw AgentAPIError(.badRequest, "The Range header's last byte is before its first.")
        }
        return "bytes=\(match.1)-\(match.2)"
    }

    /// The own paths among `addresses` (what the open project shows), each in its one form.
    public static func ownPaths(in addresses: some Sequence<String>, server: URL?) -> Set<String> {
        Set(addresses.compactMap { mediaPath(of: $0, server: server) })
    }

    /// Every string under `value` that could be a media address (it has `uploads/` in it).
    public static func addresses(in value: JSONValue, into found: inout [String]) {
        switch value {
        case .string(let s): if s.contains("uploads/") { found.append(s) }
        case .array(let list): for item in list { addresses(in: item, into: &found) }
        case .object(let object): for item in object.values { addresses(in: item, into: &found) }
        default: break
        }
    }

    /// 422 `too_large` for a whole file over the limit: its size, and that `Range` is the way.
    static func tooLarge(file length: Int64, limit: Int64) -> AgentAPIError {
        .unprocessable("too_large", "The file is \(length) bytes, more than one answer carries (\(limit) bytes, \(limit / 1_048_576) MB): ask for it in parts with a Range header (bytes=0-\(limit - 1), then bytes=\(limit)-…), each at most \(limit) bytes.")
    }

    /// 422 `too_large` for a part over the limit.
    static func tooLarge(part: Int64, of length: Int64, limit: Int64) -> AgentAPIError {
        .unprocessable("too_large", "The Range asks for \(part) bytes of a file of \(length) bytes, more than one answer carries (\(limit) bytes, \(limit / 1_048_576) MB): ask for a smaller part.")
    }

    /// Serves `path` when it is one of `shown` (the open project's own files), from the
    /// connected server, with `range` passed on. Errors as the sketch says: 404 `not_found`
    /// for a file that is not shown or not on the server, 422 `too_large`, 400 for a range the
    /// server cannot satisfy.
    public static func serve(path raw: String, range header: String?, shown: Set<String>, api: APIClient,
                             session: URLSession = SecretSession.local, limit: Int64 = maxAnswerBytes) async throws -> AgentHTTPResponse {
        let path = try requestedPath(raw)
        let range = try range(header)
        let missing = AgentAPIError(.notFound, "No such file among the open project's media: \(path).")
        guard shown.contains(path), let url = api.resolveMediaURL(path), api.isOwnServer(url) else { throw missing }

        func ask(_ method: String, range: String?) async throws -> (Data, HTTPURLResponse) {
            var request = api.mediaRequest(for: url)
            request.httpMethod = method
            request.cachePolicy = .reloadIgnoringLocalCacheData
            if let range { request.setValue(range, forHTTPHeaderField: "Range") }
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw AgentAPIError(.internal, "The server's answer was not HTTP.") }
                return (data, http)
            } catch let error as AgentAPIError {
                throw error
            } catch {
                throw AgentAPIError(.internal, "The file could not be fetched from the server: \(AgentAPIError.serverWords(error))").carrying(error)
            }
        }
        func refuse(_ status: Int) -> AgentAPIError {
            switch status {
            // A redirect is never followed: the file is on the server's own /uploads or nowhere.
            case 404, 300..<400: missing
            case 416: AgentAPIError(.badRequest, "The file has no such range of bytes.", status: 416)
            default: AgentAPIError(.internal, "The server answered \(status) for the file.")
            }
        }
        // How large the answer would be, before any of it is fetched.
        let (_, head) = try await ask("HEAD", range: nil)
        guard head.statusCode == 200 else { throw refuse(head.statusCode) }
        let length = head.expectedContentLength
        // Nothing larger than the limit is fetched: the answer would be held in memory.
        if let range {
            if length > 0, let part = partLength(range: range, total: length), part > limit { throw tooLarge(part: part, of: length, limit: limit) }
        } else if length > limit {
            throw tooLarge(file: length, limit: limit)
        }
        let (data, answer) = try await ask("GET", range: range)
        guard answer.statusCode == 200 || answer.statusCode == 206 else { throw refuse(answer.statusCode) }
        // A server that did not say the length, or ignored the range: the same refusal, after the fact.
        guard Int64(data.count) <= limit else {
            throw range == nil ? tooLarge(file: Int64(data.count), limit: limit) : tooLarge(part: Int64(data.count), of: max(length, Int64(data.count)), limit: limit)
        }
        var headers = ["Accept-Ranges": "bytes"]
        if answer.statusCode == 206, let contentRange = answer.value(forHTTPHeaderField: "Content-Range") { headers["Content-Range"] = contentRange }
        return AgentHTTPResponse(status: answer.statusCode, contentType: answer.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream",
                                 body: data, headers: headers)
    }
}
