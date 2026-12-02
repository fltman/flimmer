import CryptoKit
import Foundation
import os

private let uploadLog = Logger(subsystem: "com.brattoo.flimmer", category: "agent-uploads")

// UPLOADS OF THE AGENT API (the series' Send to Flimmer contract): raw WAV in, an id out.
//
//   POST   /api/v1/uploads?name=…            the file as the body (at most `maxChunkBytes`): 201, complete
//   POST   /api/v1/uploads?name=…&bytes=<n>  no body: 201, an open upload of n bytes
//   PUT    /api/v1/uploads/{id}?offset=<n>   the next chunk, at exactly the bytes received so far
//   POST   /api/v1/uploads/{id}/complete     closes it: the WAV is checked by its content
//   GET    /api/v1/uploads/{id}              shows it
//   DELETE /api/v1/uploads/{id}              removes it
//
// Every body is streamed to a file by the HTTP server (`AgentHTTPServer`, `AgentUploads.streamPlan`)
// and never held in memory: a one-hour 24-bit mix is about 1 GB. An upload no plan has used is
// removed an hour after it was last written, and all are removed when Flimmer quits (and at the
// next start, after a crash). An upload a plan used is kept an hour more, for redo, then removed.
//
// The debug log (subsystem com.brattoo.flimmer, category agent-uploads, level debug) says when an
// upload is opened, when each chunk is taken (the upload's id, its offset and length) and when the
// upload is complete (how many chunks). Never a byte of the file, its name or a token.

/// One upload.
public struct AgentUpload: Sendable, Equatable {
    public enum Status: String, Sendable { case open, complete, used }

    public var id: String
    public var name: String
    public var status: Status
    /// Bytes received so far.
    public var received: Int64
    /// The total announced with `bytes=` (an upload in chunks); nil for one sent whole.
    public var declared: Int64?
    /// Hex SHA-256 of the whole file, once complete.
    public var sha256: String?
    /// The WAV's header, once complete.
    public var wav: WAVFileInfo?
    public var expiresAt: Date
    /// Where its bytes are.
    public var file: URL

    /// `{"upload": …}` as the API answers it.
    public var json: JSONValue {
        var object: [String: JSONValue] = [
            "id": .string(id), "name": .string(name), "status": .string(status.rawValue),
            "bytes": .number(Double(declared ?? received)), "received": .number(Double(received)),
            "expiresAt": .string(AgentUploads.iso(expiresAt)),
        ]
        object["sha256"] = sha256.map(JSONValue.string) ?? .null
        if let wav {
            object["format"] = .object([
                "sampleRate": .number(Double(wav.sampleRate)), "channels": .number(Double(wav.channels)),
                "bitDepth": .number(Double(wav.bitsPerSample)), "duration": .number((wav.duration * 1_000_000).rounded() / 1_000_000),
            ])
        }
        return .object(["upload": .object(object)])
    }
}

/// What the HTTP server does with a request's body before the request is handled.
public enum AgentStreamPlan: Sendable, Equatable {
    /// Read it into memory, as every other request (at most `AgentHTTPParser.maxBodyBytes`).
    case buffer
    /// Write it to this file as it arrives; the request reaches the handler with `bodyFile`.
    case file(URL)
    /// Answer at once without reading the body (too large, no room, refused for security).
    case refuse(AgentHTTPResponse)
}

/// The uploads, in a folder of their own (`directory`), on no actor's thread but their own.
public actor AgentUploads {
    public struct Limits: Sendable, Equatable {
        /// The largest file: the server's limit for a WAV (videoproducer `WAV_UPLOAD_MAX_BYTES`).
        public var maxBytes: Int64
        /// The largest body of one request (a file sent whole, or one chunk).
        public var maxChunkBytes: Int64
        /// How long an unused upload is kept after it was last written, and a used one after its plan.
        public var keep: TimeInterval
        /// Room left free on the disk beside an upload.
        public var margin: Int64

        public init(maxBytes: Int64 = 2 * 1024 * 1024 * 1024, maxChunkBytes: Int64 = 64 * 1024 * 1024,
                    keep: TimeInterval = 3600, margin: Int64 = 256 * 1024 * 1024) {
            self.maxBytes = maxBytes
            self.maxChunkBytes = maxChunkBytes
            self.keep = keep
            self.margin = margin
        }
    }

    public static let shared = AgentUploads(directory: FileManager.default.temporaryDirectory.appendingPathComponent("flimmer-agent-uploads", isDirectory: true))

    public let directory: URL
    public let limits: Limits
    private let now: @Sendable () -> Date
    private let freeSpace: @Sendable (URL) -> Int64?
    private var uploads: [String: AgentUpload] = [:]
    private var hashers: [String: SHA256] = [:]
    /// The chunks each open upload has taken, for the log line when it is complete.
    private var chunks: [String: Int] = [:]
    private let log: @Sendable (String) -> Void

    /// `log` takes the debug lines (ids and numbers only); by default the app's unified log.
    public init(directory: URL, limits: Limits = Limits(), now: @escaping @Sendable () -> Date = { .now },
                freeSpace: @escaping @Sendable (URL) -> Int64? = AgentUploads.availableBytes,
                log: @escaping @Sendable (String) -> Void = AgentUploads.debugLog) {
        self.directory = directory
        self.limits = limits
        self.now = now
        self.freeSpace = freeSpace
        self.log = log
    }

    /// The unified log at level debug (`log stream --level debug --predicate 'category == "agent-uploads"'`).
    public static let debugLog: @Sendable (String) -> Void = { line in uploadLog.debug("\(line, privacy: .public)") }

    /// `uploads` in `GET /api/v1/operations`: what a sender must keep to.
    public nonisolated var listing: JSONValue {
        .object([
            "maxBytes": .number(Double(limits.maxBytes)), "maxChunkBytes": .number(Double(limits.maxChunkBytes)),
            "wavBitDepths": .array(SiblingWAV.bitDepths.map { .number(Double($0)) }),
            "wavSampleRates": .array(SiblingWAV.sampleRates.map { .number(Double($0)) }),
            "keptSeconds": .number(limits.keep),
        ])
    }

    nonisolated static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    public static func availableBytes(_ url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    // MARK: Errors

    static func tooLarge(_ message: String) -> AgentAPIError { AgentAPIError(.tooLarge, message) }
    static func noSpace(_ needed: Int64, _ free: Int64) -> AgentAPIError {
        AgentAPIError(.noSpace, "The disk Flimmer writes uploads to is too full: \(needed) bytes are needed and \(free) are free.",
                      extra: ["needed": .number(Double(needed)), "available": .number(Double(free))])
    }
    static func unknown(_ id: String) -> AgentAPIError {
        AgentAPIError(.notFound, "No upload with id \(id). Uploads that no plan used are removed after an hour and when Flimmer quits.")
    }

    // MARK: Before a body is read

    /// Where the HTTP server streams the body of `request`, or why it refuses it, decided from
    /// its head alone: the security checks of every request first, then the size and the room
    /// on the disk. Requests that are not an upload with a body are read as usual.
    public func streamPlan(for request: AgentHTTPRequest, port: Int) -> AgentStreamPlan {
        let parts = AgentRouter.segments(request.path)
        let isCreate = request.method == "POST" && parts == ["api", "v1", "uploads"]
        let isAppend = request.method == "PUT" && parts.count == 4 && parts.prefix(3) == ["api", "v1", "uploads"]
        let length = Int64(request.header("content-length") ?? "") ?? 0
        guard isCreate || isAppend, length > 0 else { return .buffer }
        if let refusal = AgentSecurity.check(request, port: port) { return .refuse(.error(refusal)) }
        do {
            if isAppend {
                guard let upload = live(parts[3]) else { throw Self.unknown(parts[3]) }
                guard upload.status == .open else {
                    throw AgentAPIError.unprocessable("upload_not_open", "The upload \(upload.id) is \(upload.status.rawValue); only an open upload takes chunks.")
                }
                if let total = upload.declared, upload.received + length > total {
                    throw Self.tooLarge("The chunk would take the upload past the \(total) bytes it was opened for.")
                }
            }
            guard length <= limits.maxChunkBytes else {
                throw Self.tooLarge(isCreate
                    ? "The file is \(length) bytes; a file sent whole may have at most \(limits.maxChunkBytes). Send it in chunks: POST /api/v1/uploads?name=…&bytes=<total>, then PUT …?offset=, then POST …/complete."
                    : "A chunk may have at most \(limits.maxChunkBytes) bytes.")
            }
            try requireSpace(length)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return .file(directory.appendingPathComponent("incoming-\(UUID().uuidString)"))
        } catch {
            return .refuse(.error(error as? AgentAPIError ?? AgentAPIError(.internal, error.localizedDescription)))
        }
    }

    private func requireSpace(_ bytes: Int64) throws(AgentAPIError) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let free = freeSpace(directory) else { return }
        let needed = bytes + limits.margin
        if free < needed { throw Self.noSpace(needed, free) }
    }

    // MARK: The operations

    /// `POST /api/v1/uploads`: with `body` (the file, streamed to disk) a complete upload;
    /// without, an open one of `bytes` bytes.
    public func create(name: String, bytes: Int64?, body: URL?) throws(AgentAPIError) -> AgentUpload {
        expire()
        let clean = Self.cleanName(name)
        guard !clean.isEmpty else { throw AgentAPIError(.badRequest, "\"name\" must be the file's name, e.g. berattare-jammer.wav.") }
        let id = "up_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(24)
        let file = directory.appendingPathComponent("\(id).wav")
        if let body {
            let size = Self.size(of: body)
            if let bytes, bytes != size {
                try? FileManager.default.removeItem(at: body)
                throw AgentAPIError(.badRequest, "\"bytes\" is \(bytes) but the body has \(size) bytes; send one or the other.")
            }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: body, to: file)
            } catch {
                throw AgentAPIError(.internal, "The upload could not be stored: \(error.localizedDescription)")
            }
            var upload = AgentUpload(id: String(id), name: clean, status: .open, received: size, declared: nil, sha256: nil, wav: nil,
                                     expiresAt: now().addingTimeInterval(limits.keep), file: file)
            do { upload = try finish(upload, hash: nil) } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
            uploads[upload.id] = upload
            log("upload \(upload.id) complete: sent whole, \(upload.received) bytes")
            return upload
        }
        guard let bytes else {
            throw AgentAPIError(.badRequest, "Send the WAV file as the body, or open an upload in chunks with bytes=<total> and no body.")
        }
        guard bytes > 0 else { throw AgentAPIError(.badRequest, "\"bytes\" must be the file's size, more than 0.") }
        guard bytes <= limits.maxBytes else { throw Self.tooLarge("The file is \(bytes) bytes; Flimmer takes at most \(limits.maxBytes).") }
        try requireSpace(bytes)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        } catch { throw AgentAPIError(.internal, "The upload could not be opened: \(error.localizedDescription)") }
        let upload = AgentUpload(id: String(id), name: clean, status: .open, received: 0, declared: bytes, sha256: nil, wav: nil,
                                 expiresAt: now().addingTimeInterval(limits.keep), file: file)
        uploads[upload.id] = upload
        hashers[upload.id] = SHA256()
        chunks[upload.id] = 0
        log("upload \(upload.id) opened for \(bytes) bytes")
        return upload
    }

    /// `PUT /api/v1/uploads/{id}?offset=`: the chunk in `body` goes at the end, which must be `offset`.
    public func append(_ id: String, offset: Int64, body: URL?) throws(AgentAPIError) -> AgentUpload {
        defer { if let body { try? FileManager.default.removeItem(at: body) } }
        expire()
        guard var upload = uploads[id] else { throw Self.unknown(id) }
        guard upload.status == .open, let total = upload.declared else {
            throw AgentAPIError.unprocessable("upload_not_open", "The upload \(id) is \(upload.status.rawValue); only an open upload takes chunks.")
        }
        guard let body else { throw AgentAPIError(.badRequest, "The chunk must be the body of the request.") }
        guard offset == upload.received else {
            var error = AgentAPIError(.unprocessable, "The upload \(id) has \(upload.received) bytes; send the next chunk at offset=\(upload.received).",
                                      reason: "wrong_offset")
            error.fields["expected"] = .number(Double(upload.received))
            throw error
        }
        let size = Self.size(of: body)
        guard upload.received + size <= total else { throw Self.tooLarge("The chunk would take the upload past the \(total) bytes it was opened for.") }
        var hasher = hashers[id] ?? SHA256()
        do {
            let out = try FileHandle(forWritingTo: upload.file)
            defer { try? out.close() }
            try out.seekToEnd()
            let input = try FileHandle(forReadingFrom: body)
            defer { try? input.close() }
            while let piece = try input.read(upToCount: 1 << 20), !piece.isEmpty {
                hasher.update(data: piece)
                try out.write(contentsOf: piece)
            }
        } catch {
            // What was appended of a failed chunk is cut off again: the upload stays at its offset.
            if let handle = try? FileHandle(forWritingTo: upload.file) { try? handle.truncate(atOffset: UInt64(upload.received)); try? handle.close() }
            throw AgentAPIError(.internal, "The chunk could not be stored: \(error.localizedDescription)")
        }
        hashers[id] = hasher
        upload.received += size
        upload.expiresAt = now().addingTimeInterval(limits.keep)
        uploads[id] = upload
        chunks[id, default: 0] += 1
        log("upload \(id) chunk \(chunks[id] ?? 0) taken: offset \(offset), length \(size), \(upload.received) of \(total) bytes")
        return upload
    }

    /// `POST /api/v1/uploads/{id}/complete`: all bytes are there, and the file is a WAV Flimmer takes.
    public func complete(_ id: String) throws(AgentAPIError) -> AgentUpload {
        expire()
        guard let upload = uploads[id] else { throw Self.unknown(id) }
        guard upload.status == .open else { return upload }
        if let total = upload.declared, upload.received != total {
            var error = AgentAPIError(.unprocessable, "The upload \(id) has \(upload.received) of its \(total) bytes; send the rest first.",
                                      reason: "upload_incomplete")
            error.fields = ["received": .number(Double(upload.received)), "expected": .number(Double(total))]
            throw error
        }
        do {
            let done = try finish(upload, hash: hashers[id])
            uploads[id] = done
            hashers[id] = nil
            let count = chunks.removeValue(forKey: id) ?? 0
            log("upload \(id) complete: \(count) \(count == 1 ? "chunk" : "chunks"), \(done.received) bytes")
            return done
        } catch {
            remove(id)
            throw error
        }
    }

    /// Checks the content and closes the upload. A file Flimmer does not take is 415 `unsupported_media`.
    private func finish(_ upload: AgentUpload, hash: SHA256?) throws(AgentAPIError) -> AgentUpload {
        let info = WAVFileInfo.read(upload.file)
        if let why = SiblingWAV.refusal(info) {
            throw AgentAPIError(.unsupportedMedia, "\(why) Flimmer takes WAV only: integer PCM, 16 or 24 bit, mono or stereo, 44.1 or 48 kHz.")
        }
        var done = upload
        done.wav = info
        done.status = .complete
        done.received = Self.size(of: upload.file)
        done.declared = nil
        done.sha256 = hash.map { Self.hex($0.finalize()) } ?? Self.sha256(of: upload.file)
        done.expiresAt = now().addingTimeInterval(limits.keep)
        return done
    }

    public func get(_ id: String) throws(AgentAPIError) -> AgentUpload {
        expire()
        guard let upload = uploads[id] else { throw Self.unknown(id) }
        return upload
    }

    public func delete(_ id: String) throws(AgentAPIError) {
        expire()
        guard uploads[id] != nil else { throw Self.unknown(id) }
        remove(id)
    }

    /// The upload as a plan sees it (nil: unknown or expired). Does not change it.
    public func lookup(_ id: String) -> AgentUpload? {
        expire()
        return uploads[id]
    }

    /// A plan that succeeded used these: no other plan may (`upload_used`). Their files stay
    /// for redo until `keep` has passed or Flimmer quits.
    public func markUsed(_ ids: [String]) {
        for id in ids {
            guard var upload = uploads[id] else { continue }
            upload.status = .used
            upload.expiresAt = now().addingTimeInterval(limits.keep)
            uploads[id] = upload
        }
    }

    /// A plan that reserved these failed or was canceled: they may be used again.
    public func release(_ ids: [String]) {
        for id in ids {
            guard var upload = uploads[id], upload.status == .used else { continue }
            upload.status = .complete
            uploads[id] = upload
        }
    }

    /// Removes every upload's file at once, without waiting for the actor: Flimmer is quitting.
    public nonisolated func removeFilesNow() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The file of an upload that is still kept, for redo; nil once it is gone.
    public func keptFile(_ id: String) -> URL? {
        expire()
        guard let upload = uploads[id], FileManager.default.fileExists(atPath: upload.file.path) else { return nil }
        return upload.file
    }

    /// Removes every upload whose time is up.
    public func expire() {
        let now = now()
        for (id, upload) in uploads where upload.expiresAt <= now { remove(id) }
    }

    /// When Flimmer quits, and at start (what a crash left): every upload and every partial body.
    public func removeAll() {
        uploads.removeAll()
        hashers.removeAll()
        chunks.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    private func remove(_ id: String) {
        if let upload = uploads.removeValue(forKey: id) { try? FileManager.default.removeItem(at: upload.file) }
        hashers[id] = nil
        chunks[id] = nil
    }

    private func live(_ id: String) -> AgentUpload? {
        expire()
        return uploads[id]
    }

    // MARK: Helpers

    static func cleanName(_ name: String) -> String {
        let scalars = name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0 != "/" && $0 != "\\" }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces).prefix(200).description
    }

    static func size(of url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    static func sha256(of url: URL) -> String? {
        guard let input = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? input.close() }
        var hasher = SHA256()
        while let piece = try? input.read(upToCount: 1 << 20), !piece.isEmpty { hasher.update(data: piece) }
        return hex(hasher.finalize())
    }
}

/// The upload operations' work, for the app's `perform` (after its own checks: someone signed
/// in who may edit the open project).
public enum AgentUploadOperations {
    public static let names: Set<String> = ["uploads.create", "uploads.append", "uploads.complete", "uploads.get", "uploads.delete"]

    public static func perform(_ name: String, _ params: [String: JSONValue], store: AgentUploads, body: URL?) async throws -> JSONValue {
        switch name {
        case "uploads.create":
            let bytes = params["bytes"]?.doubleValue.map { Int64($0) }
            return try await store.create(name: params["name"]?.stringValue ?? "", bytes: bytes, body: body).json
        case "uploads.append":
            let offset = Int64(params["offset"]?.doubleValue ?? -1)
            return try await store.append(params["id"]?.stringValue ?? "", offset: offset, body: body).json
        case "uploads.complete":
            return try await store.complete(params["id"]?.stringValue ?? "").json
        case "uploads.get":
            return try await store.get(params["id"]?.stringValue ?? "").json
        case "uploads.delete":
            let id = params["id"]?.stringValue ?? ""
            try await store.delete(id)
            return .object(["deleted": .string(id)])
        default:
            throw AgentAPIError(.notFound, "\(name) is not an upload operation.")
        }
    }
}
