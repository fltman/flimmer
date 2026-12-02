import Foundation
import Compression
import Observation

/// The project package, `.flimmerproject`: one project from one Flimmer to another (a server,
/// or Flimmer on a Mac alone). The format and its rules are the server's (videoproducer
/// `docs/PROJECT-PACKAGE.md`); the app exports through `POST /api/projects/:id/package`,
/// imports through `POST /api/projects/import-package`, and reads a package's manifest itself
/// for the question before an import (`ProjectPackageSummary`).
public enum ProjectPackage {
    public static let fileExtension = "flimmerproject"
    /// The uniform type (project.yml declares it, exported, with the document type).
    public static let typeIdentifier = "com.brattoo.flimmer.project"
    /// The newest format version this app reads.
    public static let formatVersion = 1
    /// Room kept free beside what a package needs (the server keeps the same).
    public static let spaceMargin: Int64 = 256 * 1024 * 1024

    /// "Sjön i dimma.flimmerproject": what a file name cannot have is replaced, and a leading dot
    /// (a hidden file) goes (`ExportFileName.safe`); an empty name becomes the catalog's word for a project.
    public static func fileName(project name: String) -> String {
        ExportFileName.file(name, ext: fileExtension, fallback: L("packageExport.fileName.project"))
    }

    /// Whether `url` names a package by its extension.
    public static func isPackage(_ url: URL) -> Bool { url.pathExtension.lowercased() == fileExtension }
}

// MARK: - The server's job

/// A package job on the server (`/api/project-packages/:jobId`).
public struct ProjectPackageJob: Decodable, Sendable, Equatable {
    public enum Status: String, Decodable, Sendable {
        case queued, running, done, failed, canceled
        public var isFinished: Bool { self == .done || self == .failed || self == .canceled }
    }

    public struct Failure: Decodable, Sendable, Equatable {
        public var code: String
        public var message: String
        public var reason: String?
        public var file: String?
    }

    public struct Result: Decodable, Sendable, Equatable {
        public var fileName: String?
        public var size: Int64?
        public var download: String?
        public var projectId: String?
        public var name: String?
        public var mediaFiles: Int?
        public var ignoredFields: [String]?
        /// Media files left out of an exported package because they are not the user's files (`SkippedMedia`).
        public var skippedMedia: Int?
    }

    public var id: String
    public var kind: String
    public var status: Status
    public var phase: String?
    public var progress: Double
    public var error: Failure?
    public var result: Result?
}

struct ProjectPackageJobEnvelope: Decodable, Sendable { let job: ProjectPackageJob }

// MARK: - The manifest, read from the file

/// What a package says about itself (its `manifest.json`), for the question before an import:
/// the project's name, how much of each thing it has, what it left out, and how large it is.
public struct ProjectPackageSummary: Sendable, Equatable {
    public var name: String
    public var formatVersion: Int
    public var counts: [String: Int]
    public var omitted: [String: Int]
    /// The file itself.
    public var fileSize: Int64
    /// The media in it.
    public var mediaBytes: Int64

    public enum ReadError: Error, Equatable {
        /// Not a zip, no manifest, or a manifest that is not a Flimmer project package's.
        case notAPackage
        /// Written by a newer Flimmer than this one reads.
        case newerFormat(Int)
        case unreadable(String)
    }

    /// Reads the manifest of the package at `url`. Nothing is unpacked.
    public static func read(_ url: URL) throws(ReadError) -> ProjectPackageSummary {
        let size = ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)) ?? 0
        let data: Data
        do { data = try ZipDirectory.entry(named: "manifest.json", in: url, maxBytes: 64 * 1024 * 1024) } catch ZipDirectory.Failure.notZip {
            throw .notAPackage
        } catch ZipDirectory.Failure.missing {
            throw .notAPackage
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        guard case .object(let manifest)? = try? JSONDecoder().decode(JSONValue.self, from: data),
              manifest["format"]?.stringValue == "flimmer.project" else { throw .notAPackage }
        let version = manifest["formatVersion"]?.doubleValue.map { Int($0) } ?? 0
        if version > ProjectPackage.formatVersion { throw .newerFormat(version) }
        guard version >= 1 else { throw .notAPackage }
        func counts(_ key: String) -> [String: Int] {
            guard case .object(let o)? = manifest[key] else { return [:] }
            return o.compactMapValues { $0.doubleValue.map { Int($0) } }
        }
        var mediaBytes: Int64 = 0
        if case .array(let media)? = manifest["media"] {
            for item in media { if case .object(let m) = item { mediaBytes += Int64(m["size"]?.doubleValue ?? 0) } }
        }
        var name = ""
        if case .object(let project)? = manifest["project"] { name = project["name"]?.stringValue ?? "" }
        return ProjectPackageSummary(name: name, formatVersion: version, counts: counts("counts"), omitted: counts("omitted"),
                                     fileSize: size, mediaBytes: mediaBytes)
    }
}

/// Just enough of a zip reader to find one entry by name (stored or deflated): the manifest of a
/// package, read before anything is sent anywhere.
enum ZipDirectory {
    enum Failure: Error { case notZip, missing, tooLarge, unsupported }

    static func entry(named wanted: String, in url: URL, maxBytes: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size >= 22 else { throw Failure.notZip }
        let tailLength = min(size, 22 + 0xffff)
        try handle.seek(toOffset: size - tailLength)
        let tail = try handle.read(upToCount: Int(tailLength)) ?? Data()
        let bytes = [UInt8](tail)
        func u16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ b: [UInt8], _ i: Int) -> Int { u16(b, i) | u16(b, i + 2) << 16 }
        var eocd = -1
        var i = bytes.count - 22
        while i >= 0 {
            if u32(bytes, i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw Failure.notZip }
        let total = u16(bytes, eocd + 10), cdSize = u32(bytes, eocd + 12), cdOffset = u32(bytes, eocd + 16)
        guard UInt64(cdOffset + cdSize) <= size else { throw Failure.notZip }
        try handle.seek(toOffset: UInt64(cdOffset))
        let cd = [UInt8](try handle.read(upToCount: cdSize) ?? Data())
        var p = 0
        for _ in 0..<total {
            guard p + 46 <= cd.count, u32(cd, p) == 0x02014b50 else { throw Failure.notZip }
            let method = u16(cd, p + 10), compressed = u32(cd, p + 20), uncompressed = u32(cd, p + 24)
            let nameLength = u16(cd, p + 28), extra = u16(cd, p + 30), comment = u16(cd, p + 32), local = u32(cd, p + 42)
            guard p + 46 + nameLength <= cd.count else { throw Failure.notZip }
            let name = String(decoding: cd[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
            p += 46 + nameLength + extra + comment
            guard name == wanted else { continue }
            guard uncompressed <= maxBytes, compressed <= maxBytes else { throw Failure.tooLarge }
            try handle.seek(toOffset: UInt64(local))
            let header = [UInt8](try handle.read(upToCount: 30) ?? Data())
            guard header.count == 30, u32(header, 0) == 0x04034b50 else { throw Failure.notZip }
            try handle.seek(toOffset: UInt64(local + 30 + u16(header, 26) + u16(header, 28)))
            let raw = try handle.read(upToCount: compressed) ?? Data()
            guard raw.count == compressed else { throw Failure.notZip }
            switch method {
            case 0: return raw
            case 8: return try inflate(raw, size: uncompressed)
            default: throw Failure.unsupported
            }
        }
        throw Failure.missing
    }

    /// Raw DEFLATE (`COMPRESSION_ZLIB` is RFC 1951 without a header).
    private static func inflate(_ data: Data, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw Failure.notZip }
        return out
    }
}

// MARK: - Free space

public enum FreeSpace {
    /// What a test says the volume has instead of asking it (never set outside the tests).
    nonisolated(unsafe) static var testOverride: Int64?

    /// The bytes free for important use on the volume that holds `url` (or its nearest existing
    /// folder); nil when the system cannot say.
    public static func available(at url: URL) -> Int64? {
        if let forced = testOverride { return forced }
        var at = url
        while !FileManager.default.fileExists(atPath: at.path), at.pathComponents.count > 1 { at = at.deletingLastPathComponent() }
        let values = try? at.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    /// Whether `bytes` plus the margin fit there; true when the system cannot say.
    public static func fits(_ bytes: Int64, at url: URL) -> (fits: Bool, available: Int64?) {
        guard let free = available(at: url) else { return (true, nil) }
        return (free >= bytes + ProjectPackage.spaceMargin, free)
    }
}

// MARK: - Texts

/// The texts of an export and an import, in the app's language.
public enum ProjectPackageText {
    /// "12,3 MB" / "1,2 GB".
    public static func size(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000
        if mb >= 1000 { return "\(Localization.number(mb / 1000, fractionDigits: 1...1)) GB" }
        return mb < 10 ? "\(Localization.number(mb, fractionDigits: 1...1)) MB" : "\(Int(mb.rounded())) MB"
    }

    /// "1 berättelse, 2 scener, 3 shots, 5 canvasnoder, 1 manus, 2 ljudklipp och 5 mediefiler".
    public static func contents(_ counts: [String: Int]) -> String {
        let parts: [(String, Int)] = [("stories", counts["stories"] ?? 0), ("scenes", counts["scenes"] ?? 0), ("shots", counts["shots"] ?? 0),
                                      ("takes", counts["takes"] ?? 0), ("canvasNodes", counts["canvasNodes"] ?? 0),
                                      ("scripts", counts["scripts"] ?? 0), ("audioClips", counts["audioClips"] ?? 0),
                                      ("mediaFiles", counts["mediaFiles"] ?? 0)]
        let said = parts.filter { $0.1 > 0 }.map { part -> String in
            switch part.0 {
            case "stories": L("projectPackage.count.stories", count: part.1)
            case "scenes": L("projectPackage.count.scenes", count: part.1)
            case "shots": L("projectPackage.count.shots", count: part.1)
            case "takes": L("projectPackage.count.takes", count: part.1)
            case "canvasNodes": L("projectPackage.count.canvasNodes", count: part.1)
            case "scripts": L("projectPackage.count.scripts", count: part.1)
            case "audioClips": L("projectPackage.count.audioClips", count: part.1)
            default: L("projectPackage.count.mediaFiles", count: part.1)
            }
        }
        return said.isEmpty ? L("projectPackage.count.empty") : Localization.list(said)
    }

    /// What a failed read of a package file says.
    public static func readFailure(_ error: ProjectPackageSummary.ReadError) -> String {
        switch error {
        case .notAPackage: L("projectPackage.notAPackage")
        case .newerFormat: L("serverError.packageNewerFormat")
        case .unreadable(let why): L("projectPackage.unreadable", why)
        }
    }

    /// The fields a newer Flimmer wrote that this one left out of an import.
    public static func ignored(_ fields: [String]) -> String? {
        fields.isEmpty ? nil : L("projectPackage.ignoredFields", fields.joined(separator: ", "))
    }
}

// MARK: - The server's routes

public extension APIClient {
    /// Starts an export of the project on the server (202 with the job).
    func startProjectPackageExport(projectId: String) async throws -> ProjectPackageJob {
        let envelope: ProjectPackageJobEnvelope = try await post("/api/projects/\(projectId)/package")
        return envelope.job
    }

    func projectPackageJob(_ id: String) async throws -> ProjectPackageJob {
        let envelope: ProjectPackageJobEnvelope = try await get("/api/project-packages/\(id)")
        return envelope.job
    }

    /// Cancels a running job, or discards a finished one (its package on the server).
    @discardableResult
    func cancelProjectPackageJob(_ id: String) async throws -> ProjectPackageJob {
        let envelope: ProjectPackageJobEnvelope = try await deleteReturning("/api/project-packages/\(id)")
        return envelope.job
    }

    /// Downloads a done export's package to a temporary file (the caller moves it).
    func downloadProjectPackage(jobId: String, progress: @escaping @Sendable (_ received: Int64, _ total: Int64?) -> Void) async throws -> URL {
        try await downloadRaw("GET", "/api/project-packages/\(jobId)/file", body: Data(), contentType: "", progress: progress)
    }

    /// The header an import names its own job id in (videoproducer routes/project-package.ts,
    /// ): the import can then be stopped by that id before its 202 has been read.
    static let packageJobHeader = "X-Flimmer-Package-Job"

    /// A new job id of the server's form (`pkg_` and 32 hex digits), for `jobId`.
    static func newPackageJobId() -> String { "pkg_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }

    /// Sends the package at `file` (streamed from disk) to be imported into `workspaceId`; the
    /// server checks it before it answers (400 `package_invalid` …) and then works on it as a job.
    /// `jobId`: the job's id, chosen here (`newPackageJobId`); an older server ignores it and
    /// answers with its own.
    func uploadProjectPackage(file: URL, workspaceId: String, jobId: String? = nil,
                              progress: @escaping @Sendable (_ sent: Int64, _ total: Int64) -> Void) async throws -> ProjectPackageJob {
        let data = try await uploadFileRaw("POST", "/api/projects/import-package", query: ["workspaceId": workspaceId], file: file,
                                           contentType: "application/zip", progress: progress,
                                           headers: jobId.map { [Self.packageJobHeader: $0] } ?? [:])
        struct Answer: Decodable { let data: ProjectPackageJobEnvelope }
        do { return try APIClient.decoder.decode(Answer.self, from: data).data.job } catch {
            throw APIError.decoding("POST /api/projects/import-package: \(error)")
        }
    }
}

// MARK: - One export or import, as the window and the agent API follow it

/// One export or one import of a project package, start to end: the server's job, the
/// download or the upload, the free space, and cancelling. The window shows it
/// (`ProjectPackageSheet` in the app) and the agent API's job follows it
/// (`project.exportPackage`, `project.importPackage`).
@MainActor
@Observable
public final class ProjectPackageTransfer {
    public enum Kind: String, Sendable { case export, `import` }

    public enum Step: String, Sendable, Equatable {
        /// Asking the server to start.
        case starting
        /// The server writes the package (export) or checks and imports it (import).
        case working
        case downloading
        case uploading
    }

    /// Why it did not end well: the user's sentence, and the agent API's code and English words.
    public struct Failure: Sendable, Equatable {
        public var message: String
        public var agentCode: AgentAPIError.Code
        public var agentMessage: String
        public var reason: String?
    }

    public enum State: Sendable, Equatable {
        case idle
        case running(Kind, Step, fraction: Double?)
        case exported(URL, bytes: Int64)
        case imported(projectId: String, name: String, ignoredFields: [String])
        case failed(Kind, Failure)
        case canceled(Kind)
    }

    public private(set) var state: State = .idle
    /// Media files the last exported package left out (`SkippedMedia`); 0 until an export ends.
    public private(set) var skippedMedia = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var serverJob: String?
    @ObservationIgnored private var api: APIClient?
    /// How often the server's job is asked (tests make it short).
    @ObservationIgnored public var pollInterval: Duration = .milliseconds(500)
    /// Told once when it ends (exported, imported, failed or canceled): the project list reloads.
    @ObservationIgnored public var onFinish: (@MainActor (State) -> Void)?

    private func end(_ final: State) {
        state = final
        onFinish?(final)
    }

    public init() {}

    public var isRunning: Bool { if case .running = state { true } else { false } }

    /// The whole of it, 0…1, for a progress bar (the server's part and the transfer's part).
    public var overallFraction: Double? {
        guard case .running(let kind, let step, let fraction) = state else { return nil }
        let f = fraction ?? 0
        switch (kind, step) {
        case (_, .starting): return 0
        case (.export, .working): return 0.7 * f
        case (.export, _): return 0.7 + 0.3 * f
        case (.import, .uploading): return 0.5 * f
        case (.import, _): return 0.5 + 0.5 * f
        }
    }

    // MARK: Export

    /// Exports the project to `destination`. A file there is replaced only with `overwrite`.
    /// `saveCanvasFirst`: the project's canvas is saved before the server is asked for the package
    /// (`CanvasSaveBeforeExport`, block agentready); a save that did not land stops the export
    /// with the reason (`failed`), never a package without the change.
    public func export(api: APIClient, projectId: String, to destination: URL, overwrite: Bool,
                       saveCanvasFirst: (@MainActor () async -> CanvasSaveBeforeExport.Outcome)? = nil) {
        guard !isRunning else { return }
        self.api = api
        serverJob = nil
        skippedMedia = 0
        state = .running(.export, .starting, fraction: nil)
        task = Task { [weak self] in
            await self?.runExport(api: api, projectId: projectId, destination: destination, overwrite: overwrite, saveCanvasFirst: saveCanvasFirst)
        }
    }

    private func runExport(api: APIClient, projectId: String, destination: URL, overwrite: Bool,
                           saveCanvasFirst: (@MainActor () async -> CanvasSaveBeforeExport.Outcome)?) async {
        do {
            if !overwrite, FileManager.default.fileExists(atPath: destination.path) { throw Refusal.fileExists(destination) }
            // The canvas on the server first: the package is made from what the server has.
            if let saveCanvasFirst, let refused = Self.failure(await saveCanvasFirst()) { throw Refusal.canvas(refused) }
            try Task.checkCancellation()
            let started = try await api.startProjectPackageExport(projectId: projectId)
            serverJob = started.id
            let done = try await follow(api: api, job: started, kind: .export)
            let size = done.result?.size ?? 0
            let room = FreeSpace.fits(size, at: destination.deletingLastPathComponent())
            if !room.fits { throw Refusal.notEnoughSpace(needed: size + ProjectPackage.spaceMargin, available: room.available ?? 0) }
            state = .running(.export, .downloading, fraction: 0)
            let temp = try await api.downloadProjectPackage(jobId: started.id) { received, total in
                Task { @MainActor [weak self] in self?.reportTransfer(.export, .downloading, received, total) }
            }
            try Task.checkCancellation()
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: destination.path) {
                    guard overwrite else { throw Refusal.fileExists(destination) }
                    _ = try fm.replaceItemAt(destination, withItemAt: temp)
                } else {
                    try fm.moveItem(at: temp, to: destination)
                }
            } catch {
                try? FileManager.default.removeItem(at: temp)
                throw error
            }
            // The package on the server is no longer needed.
            _ = try? await api.cancelProjectPackageJob(started.id)
            serverJob = nil
            skippedMedia = max(0, done.result?.skippedMedia ?? 0)
            end(.exported(destination, bytes: size))
        } catch {
            finish(.export, error)
        }
    }

    // MARK: Import

    /// Imports the package at `file` into `workspaceId` as a new project. `local`: the app's own
    /// helper does the work on this Mac, so its free space is this Mac's.
    public func importPackage(api: APIClient, file: URL, workspaceId: String, summary: ProjectPackageSummary?, local: Bool) {
        guard !isRunning else { return }
        self.api = api
        serverJob = nil
        state = .running(.import, .uploading, fraction: 0)
        task = Task { [weak self] in await self?.runImport(api: api, file: file, workspaceId: workspaceId, summary: summary, local: local) }
    }

    private func runImport(api: APIClient, file: URL, workspaceId: String, summary: ProjectPackageSummary?, local: Bool) async {
        do {
            if local {
                // The helper keeps the upload, and then the files read out of it.
                let size = summary?.fileSize ?? 0
                let data = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
                let room = FreeSpace.fits(2 * size, at: data)
                if !room.fits { throw Refusal.notEnoughSpace(needed: 2 * size + ProjectPackage.spaceMargin, available: room.available ?? 0) }
            }
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            // The job's id is chosen here and known before the server answers: a
            // stop while the package goes up, or after the server answered 202 and before that
            // answer is read, is sent for it (`cancel`). Before, nothing was sent then, and the
            // import went on and made the project.
            let ownId = APIClient.newPackageJobId()
            serverJob = ownId
            let started = try await api.uploadProjectPackage(file: file, workspaceId: workspaceId, jobId: ownId) { sent, total in
                Task { @MainActor [weak self] in self?.reportTransfer(.import, .uploading, sent, total) }
            }
            serverJob = started.id
            let done = try await follow(api: api, job: started, kind: .import)
            serverJob = nil
            guard let projectId = done.result?.projectId else { throw Refusal.server(done.error) }
            end(.imported(projectId: projectId, name: done.result?.name ?? summary?.name ?? "", ignoredFields: done.result?.ignoredFields ?? []))
        } catch {
            finish(.import, error)
        }
    }

    // MARK: Following the server's job, cancelling

    private func follow(api: APIClient, job: ProjectPackageJob, kind: Kind) async throws -> ProjectPackageJob {
        var job = job
        while !job.status.isFinished {
            state = .running(kind, .working, fraction: job.progress)
            try await Task.sleep(for: pollInterval)
            job = try await api.projectPackageJob(job.id)
        }
        switch job.status {
        case .done: return job
        case .canceled: throw CancellationError()
        default: throw Refusal.server(job.error)
        }
    }

    private func reportTransfer(_ kind: Kind, _ step: Step, _ done: Int64, _ total: Int64?) {
        guard case .running(let k, let s, let old) = state, k == kind, s == step else { return }
        let fraction = total.map { $0 > 0 ? min(1, Double(done) / Double($0)) : 0 }
        if let fraction, let old, fraction < old { return }
        state = .running(kind, step, fraction: fraction)
    }

    /// Stops it: the upload or download ends, and the server's job is canceled (an import
    /// leaves nothing; an export's package is removed).
    public func cancel() {
        guard case .running(let kind, _, _) = state else { return }
        task?.cancel()
        task = nil
        if let job = serverJob, let api {
            Task { _ = try? await api.cancelProjectPackageJob(job) }
        }
        serverJob = nil
        end(.canceled(kind))
    }

    /// Back to idle once the result has been seen.
    public func dismiss() { if !isRunning { state = .idle } }

    private func finish(_ kind: Kind, _ error: Error) {
        if case .canceled = state { return }
        if error is CancellationError || Task.isCancelled {
            if let job = serverJob, let api { Task { _ = try? await api.cancelProjectPackageJob(job) } }
            serverJob = nil
            end(.canceled(kind))
            return
        }
        if let job = serverJob, let api, kind == .export { Task { _ = try? await api.cancelProjectPackageJob(job) } }
        serverJob = nil
        end(.failed(kind, Self.failure(error)))
    }

    enum Refusal: Error {
        case fileExists(URL)
        case notEnoughSpace(needed: Int64, available: Int64)
        case server(ProjectPackageJob.Failure?)
        /// The canvas could not be saved first (`CanvasSaveBeforeExport`).
        case canvas(Failure)
    }

    static func failure(_ error: Error) -> Failure {
        switch error {
        case Refusal.canvas(let failure):
            return failure
        case Refusal.fileExists(let url):
            return Failure(message: L("projectPackage.fileExists", url.lastPathComponent), agentCode: .unprocessable,
                           agentMessage: "A file is already at \(url.path); send \"overwrite\": true to replace it.", reason: "file_exists")
        case Refusal.notEnoughSpace(let needed, let available):
            return Failure(message: L("projectPackage.notEnoughSpace", ProjectPackageText.size(needed), ProjectPackageText.size(available)),
                           agentCode: .unprocessable, agentMessage: "Not enough free space: \(needed) bytes are needed and \(available) are free.",
                           reason: "not_enough_space")
        case Refusal.server(let failure):
            guard let failure else {
                return Failure(message: L("projectPackage.failed"), agentCode: .internal, agentMessage: "The package job failed.", reason: nil)
            }
            let message = ServerErrorText.jobFailure(error: failure.message, code: failure.code, provider: nil)
            let agent: AgentAPIError.Code = failure.code == "internal_error" ? .internal : .unprocessable
            return Failure(message: message, agentCode: agent, agentMessage: failure.message, reason: failure.code)
        default:
            let message = error.localizedDescription
            var code: AgentAPIError.Code = .internal
            var reason: String?
            if case APIError.server(let status, _, let answer) = error {
                reason = answer?.code
                code = status == 400 || status == 413 || status == 415 ? .badRequest : status == 403 ? .notAvailable : status == 404 ? .notFound : status == 507 ? .unprocessable : .internal
            }
            return Failure(message: message, agentCode: code, agentMessage: AgentAPIError.serverWords(error), reason: reason)
        }
    }
}
