import Foundation

// A small HTTP/1.1 parser and response writer for the local agent API (`AgentHTTPServer`).
// It understands exactly what the agent API needs: a request line, headers and a body framed
// by Content-Length. Everything else (chunked bodies, absolute-form targets, header folding,
// pipelining) is refused, and every response closes the connection.

/// One parsed request.
public struct AgentHTTPRequest: Sendable, Equatable {
    /// Upper-case method, e.g. `GET`.
    public var method: String
    /// The request target as sent (`/api/v1/scripts/abc?format=blocks`).
    public var target: String
    /// The percent-decoded path without the query (`/api/v1/scripts/abc`).
    public var path: String
    /// Query parameters, percent-decoded (`+` is a space). A repeated name keeps the last value.
    public var query: [String: String]
    /// `HTTP/1.1` or `HTTP/1.0`.
    public var version: String
    /// Header fields by lower-cased name. Repeated fields (other than Host and Content-Length,
    /// which may not repeat) are joined with ", ".
    public var headers: [String: String]
    public var body: Data
    /// Where the body was written as it arrived, for an upload (`AgentStreamPlan.file`); `body`
    /// is then empty. The handler moves or removes the file; what is left is removed after.
    public var bodyFile: URL?

    public init(method: String, target: String, path: String, query: [String: String] = [:],
                version: String = "HTTP/1.1", headers: [String: String] = [:], body: Data = Data(), bodyFile: URL? = nil) {
        self.method = method
        self.target = target
        self.path = path
        self.query = query
        self.version = version
        self.headers = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
        self.body = body
        self.bodyFile = bodyFile
    }

    /// The length the request says its body has (0 without a Content-Length).
    public var contentLength: Int64 { Int64(header("content-length") ?? "") ?? 0 }

    /// The value of a header field, by case-insensitive name.
    public func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// Why a request could not be parsed. Each maps to a JSON error response.
public enum AgentHTTPParseError: Error, Sendable, Equatable {
    case malformed(String)
    case headersTooLarge
    case bodyTooLarge
    case unsupported(String)

    public var apiError: AgentAPIError {
        switch self {
        case .malformed(let why): AgentAPIError(.badRequest, "Malformed HTTP request: \(why)")
        case .headersTooLarge:
            AgentAPIError(.badRequest, "The request headers are larger than \(AgentHTTPParser.maxHeaderBytes / 1024) KB.", status: 431)
        case .bodyTooLarge:
            AgentAPIError(.badRequest, "The request body is larger than \(AgentHTTPParser.maxBodyBytes / 1024) KB.", status: 413)
        case .unsupported(let what): AgentAPIError(.badRequest, "Not supported: \(what)")
        }
    }
}

public enum AgentHTTPParser {
    /// The request line and headers together may not be larger than this.
    public static let maxHeaderBytes = 32 * 1024
    /// Bodies are capped at 1 MB.
    public static let maxBodyBytes = 1024 * 1024

    public enum Result: Sendable, Equatable {
        /// More bytes are needed.
        case incomplete
        /// A whole request; `consumed` bytes of the buffer belong to it.
        case complete(AgentHTTPRequest, consumed: Int)
        case failure(AgentHTTPParseError)
    }

    private static let headerTerminator = Data("\r\n\r\n".utf8)

    public enum HeadResult: Sendable, Equatable {
        case incomplete
        /// The request line and headers (`body` empty); its body starts `bodyStart` bytes into
        /// the buffer and has `length` bytes.
        case complete(AgentHTTPRequest, bodyStart: Int, length: Int64)
        case failure(AgentHTTPParseError)
    }

    /// The request line and headers alone, whatever the body's size: for a body that is
    /// streamed to a file instead of read (`AgentHTTPServer`, uploads).
    public static func parseHead(_ buffer: Data) -> HeadResult {
        guard let end = buffer.range(of: headerTerminator) else {
            return buffer.count > maxHeaderBytes ? .failure(.headersTooLarge) : .incomplete
        }
        let headEnd = end.lowerBound - buffer.startIndex
        guard headEnd <= maxHeaderBytes else { return .failure(.headersTooLarge) }
        guard let head = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else {
            return .failure(.malformed("the request line and headers are not UTF-8"))
        }
        let lines = head.components(separatedBy: "\r\n")
        // Request line: METHOD SP target SP version
        let parts = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return .failure(.malformed("expected \"METHOD /path HTTP/1.1\"")) }
        let method = String(parts[0]), target = String(parts[1]), version = String(parts[2])
        guard !method.isEmpty, method.allSatisfy({ $0.isASCII && $0.isUppercase }) else {
            return .failure(.malformed("invalid method"))
        }
        guard version == "HTTP/1.1" || version == "HTTP/1.0" else { return .failure(.unsupported("\(version); use HTTP/1.1")) }
        guard target.hasPrefix("/") else { return .failure(.unsupported("request targets other than a path")) }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if line.isEmpty { continue }
            if line.first == " " || line.first == "\t" { return .failure(.unsupported("folded header lines")) }
            guard let colon = line.firstIndex(of: ":") else { return .failure(.malformed("header line without a colon")) }
            let name = line[..<colon].lowercased()
            guard !name.isEmpty, name.allSatisfy({ $0.isASCII && !$0.isWhitespace && $0 != "\"" }) else {
                return .failure(.malformed("invalid header name"))
            }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if let existing = headers[name] {
                if name == "host" || name == "content-length" { return .failure(.malformed("repeated \(name) header")) }
                headers[name] = existing + ", " + value
            } else {
                headers[name] = value
            }
        }
        if headers["transfer-encoding"] != nil { return .failure(.unsupported("Transfer-Encoding; send a Content-Length body")) }

        var length: Int64 = 0
        if let raw = headers["content-length"] {
            guard !raw.isEmpty, raw.count <= 12, raw.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int64(raw) else {
                return .failure(.malformed("invalid Content-Length"))
            }
            length = n
        }
        let (rawPath, rawQuery) = splitTarget(target)
        guard let path = rawPath.removingPercentEncoding else { return .failure(.malformed("invalid percent-encoding in the path")) }
        guard let query = parseQuery(rawQuery) else { return .failure(.malformed("invalid percent-encoding in the query")) }
        let request = AgentHTTPRequest(method: method, target: target, path: path, query: query, version: version, headers: headers)
        return .complete(request, bodyStart: end.upperBound - buffer.startIndex, length: length)
    }

    /// Parses the bytes received so far. Call again with more bytes after `.incomplete`.
    public static func parse(_ buffer: Data) -> Result {
        switch parseHead(buffer) {
        case .incomplete: return .incomplete
        case .failure(let failure): return .failure(failure)
        case .complete(var request, let bodyStart, let length):
            guard length <= Int64(maxBodyBytes) else { return .failure(.bodyTooLarge) }
            let start = buffer.startIndex + bodyStart
            guard buffer.endIndex - start >= Int(length) else { return .incomplete }
            request.body = Data(buffer[start..<(start + Int(length))])
            return .complete(request, consumed: bodyStart + Int(length))
        }
    }

    private static func splitTarget(_ target: String) -> (String, String?) {
        let noFragment = target.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let pieces = noFragment.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        return (String(pieces[0]), pieces.count > 1 ? String(pieces[1]) : nil)
    }

    static func parseQuery(_ raw: String?) -> [String: String]? {
        guard let raw, !raw.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for pair in raw.split(separator: "&") where !pair.isEmpty {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            func decode(_ s: Substring) -> String? { s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding }
            guard let key = decode(kv[0]), let value = kv.count > 1 ? decode(kv[1]) : "" else { return nil }
            result[key] = value
        }
        return result
    }
}

/// A response; always closes the connection.
public struct AgentHTTPResponse: Sendable, Equatable {
    public var status: Int
    public var contentType: String
    public var body: Data
    /// More header fields (a file's `Content-Range` and `Accept-Ranges`).
    public var headers: [String: String]

    public init(status: Int, contentType: String, body: Data, headers: [String: String] = [:]) {
        self.status = status
        self.contentType = contentType
        self.body = body
        self.headers = headers
    }

    public static let jsonType = "application/json; charset=utf-8"
    public static let markdownType = "text/markdown; charset=utf-8"

    /// Pretty-printed, sorted keys, so a person reading curl output can follow it.
    public static func json(_ value: JSONValue, status: Int = 200) -> AgentHTTPResponse {
        AgentHTTPResponse(status: status, contentType: jsonType, body: encodeJSON(value))
    }

    public static func error(_ error: AgentAPIError) -> AgentHTTPResponse {
        json(error.json, status: error.status)
    }

    public static func markdown(_ text: String) -> AgentHTTPResponse {
        AgentHTTPResponse(status: 200, contentType: markdownType, body: Data(text.utf8))
    }

    public static func encodeJSON(_ value: JSONValue) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = (try? encoder.encode(value)) ?? Data("{}".utf8)
        data.append(0x0A)
        return data
    }

    /// The bytes on the wire. Every answer says `Cache-Control: no-store`, and a handler's own
    /// `Cache-Control` is left out: nothing the agent API answers is kept in a client's cache (a
    /// port on 127.0.0.1 changes hands between launches, so a kept answer could answer another
    /// program's request on it later).
    public func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(for: status))\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "X-Content-Type-Options: nosniff\r\n"
        for (name, value) in headers.sorted(by: { $0.key < $1.key })
        where !value.contains("\r") && !value.contains("\n") && name.caseInsensitiveCompare("Cache-Control") != .orderedSame {
            head += "\(name): \(value)\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    public static func reason(for status: Int) -> String {
        switch status {
        case 200: "OK"
        case 201: "Created"
        case 202: "Accepted"
        case 206: "Partial Content"
        case 400: "Bad Request"
        case 402: "Payment Required"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 409: "Conflict"
        case 413: "Content Too Large"
        case 415: "Unsupported Media Type"
        case 416: "Range Not Satisfiable"
        case 422: "Unprocessable Content"
        case 431: "Request Header Fields Too Large"
        case 500: "Internal Server Error"
        case 503: "Service Unavailable"
        case 507: "Insufficient Storage"
        default: "Status"
        }
    }
}
