import Foundation
import UniformTypeIdentifiers

public struct UploadedFile: Decodable, Sendable, Hashable {
    public var url: String
    public var filename: String
    public var mimeType: String
    public var size: Int
    /// An HLG or PQ film (the server read its tags). Nil for anything else, and from a server
    /// from before that.
    public var hdr: HDRKind? = nil

    enum CodingKeys: String, CodingKey { case url, filename, mimeType, size, hdr }

    public init(url: String, filename: String, mimeType: String, size: Int, hdr: HDRKind? = nil) {
        self.url = url
        self.filename = filename
        self.mimeType = mimeType
        self.size = size
        self.hdr = hdr
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        filename = try c.decode(String.self, forKey: .filename)
        mimeType = try c.decode(String.self, forKey: .mimeType)
        size = try c.decode(Int.self, forKey: .size)
        // A value this version does not know is not HDR to it.
        hdr = (try? c.decodeIfPresent(String.self, forKey: .hdr)).flatMap { $0 }.flatMap(HDRKind.init(rawValue:))
    }
}

public enum UploadError: Error, LocalizedError, Equatable {
    case unsupportedType(String)
    /// A file that is not one of the sound formats the timeline takes (`APIClient.audioTypes`).
    case unsupportedSound(String)
    case tooLarge(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedType(let name): L("error.upload.unsupportedType", name)
        case .unsupportedSound(let name): L("error.upload.unsupportedSound", name)
        case .tooLarge(let name): L("error.upload.tooLarge", name)
        }
    }
}

/// What an upload to `POST /api/assets/upload` is. It decides one thing: whether a server
/// whose owner turned on automatic image analysis (`AUTO_ANALYZE_UPLOADS=true`, a paid vision
/// call per image on the owner's key) may analyse it.
///
/// The rule: a new version of something that already exists is never analysed automatically;
/// new material in the project follows the server's setting. And nothing an agent uploads
/// starts a paid call unless its request carried `"allowPaid": true`.
public enum AssetUploadKind: Sendable, Equatable {
    /// A version or derivative of what the project already has: each save from a linked edit
    /// (Glimmer, Photoshop), an unreturned edit fetched in ("Hämta in"), and what a sibling app
    /// makes of the project's own material and sends back (the cover from Glimmer, drawn from
    /// the episode's title and sound). The upload says `autoAnalyze=0`, so it costs the
    /// server's owner nothing. This is what an upload is unless the caller says otherwise.
    case version
    /// New material: files the user adds (a drop from Finder, takes from files, a picture
    /// taken of a 3D view, a ComfyUI result). The server's setting decides.
    case newMaterial

    /// New material as `origin` adds it: the user's own follows the server's setting, and so
    /// does an agent's with `"allowPaid": true`; an agent's without it is never analysed.
    public static func newMaterial(from origin: PaidActionOrigin) -> AssetUploadKind {
        switch origin {
        case .user, .agent(allowPaid: true): .newMaterial
        case .agent(allowPaid: false): .version
        }
    }

    /// The multipart fields the kind adds to the upload. The server reads `autoAnalyze` as
    /// "off for this upload" only (`0`); it has no value that turns analysis on.
    public var fields: [String: String] {
        switch self {
        case .version: [Self.autoAnalyzeField: "0"]
        case .newMaterial: [:]
        }
    }

    public static let autoAnalyzeField = "autoAnalyze"
}

public extension APIClient {
    /// MIME types `POST /api/assets/upload` accepts; anything else is silently dropped server-side.
    /// MOV (`video/quicktime`) is what an iPhone and a screen recording on a Mac make. MKV and
    /// AVI are not taken.
    static let uploadableTypes: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp",
        "gif": "image/gif", "mp4": "video/mp4", "mov": "video/quicktime", "webm": "video/webm",
    ]

    /// The film types among `uploadableTypes`, by file name extension.
    static let filmExtensions: Set<String> = Set(uploadableTypes.filter { $0.value.hasPrefix("video/") }.keys)

    /// Is the file at this address or path a film Flimmer takes, by its extension (`.mp4`,
    /// `.mov`, `.webm`)? The one answer for "is this a video": no caller keeps a list of its own.
    static func isFilmFile(_ path: String) -> Bool {
        let name = path.split(separator: "?").first.map(String.init) ?? path
        return filmExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// The MIME type of a film by its address (`video/quicktime` for `.mov`), nil when it is not a film.
    static func filmMimeType(for path: String) -> String? {
        let name = path.split(separator: "?").first.map(String.init) ?? path
        let type = uploadableTypes[(name as NSString).pathExtension.lowercased()]
        return type?.hasPrefix("video/") == true ? type : nil
    }

    static func uploadMimeType(for file: URL) -> String? {
        uploadableTypes[file.pathExtension.lowercased()]
    }

    /// Uploads local files (multipart field `files`) and registers them as project assets.
    ///
    /// `kind`: an upload is a version (never analysed automatically) unless the caller says it
    /// is new material; see `AssetUploadKind`. So a call site that says nothing can never make
    /// the server's owner pay, and the linked edits and the coming "Send to Flimmer" uploads
    /// take the version path by calling this as it is.
    func upload(files: [URL], workspaceId: String, projectId: String?,
                as kind: AssetUploadKind = .version) async throws -> [UploadedFile] {
        var fields = kind.fields.merging(["workspaceId": workspaceId]) { $1 }
        if let projectId { fields["projectId"] = projectId }
        return try await uploadMultipart(path: "/api/assets/upload", fileField: "files", files: files,
                                         fields: fields, allowedTypes: Self.uploadableTypes)
    }

    /// Multipart POST of local files plus text fields; decodes the `data` envelope.
    func uploadMultipart<T: Decodable>(path: String, fileField: String, files: [URL], fields: [String: String],
                                       allowedTypes: [String: String]) async throws -> T {
        let boundary = "SparkBoundary-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        for (k, v) in fields.sorted(by: { $0.key < $1.key }) { field(k, v) }
        for file in files {
            let name = file.lastPathComponent
            guard let mime = allowedTypes[file.pathExtension.lowercased()] else { throw UploadError.unsupportedType(name) }
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= 500 << 20 else { throw UploadError.tooLarge(name) }
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(fileField)\"; \(Self.fileNameParameters(name))\r\nContent-Type: \(mime)\r\n\r\n".utf8))
            body.append(data)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return try await sendRaw("POST", path, body: body, contentType: "multipart/form-data; boundary=\(boundary)")
    }

    /// `filename="…"`, plus `filename*=UTF-8''…` (RFC 5987) when the name is not ASCII, so the
    /// server reads "Repliken (Jämmer).wav" as UTF-8 instead of Latin-1.
    static func fileNameParameters(_ name: String) -> String {
        // Composed (NFC): file URLs hand back decomposed names ("a" + U+0308 for "ä").
        let plain = name.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        guard plain.unicodeScalars.contains(where: { !$0.isASCII }) else { return "filename=\"\(plain)\"" }
        let ascii = String(plain.unicodeScalars.map { $0.isASCII ? Character($0) : "_" })
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = plain.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ascii
        return "filename=\"\(ascii)\"; filename*=UTF-8''\(encoded)"
    }
}
