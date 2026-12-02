import Foundation
import CryptoKit

/// Last-known state on disk, shown read-only when the server can't be reached: the project
/// list, each project's structure (stories, scenes, shots) and its canvas nodes.
///
/// One folder per server + user under Application Support; one JSON file per entry; total
/// size is capped (oldest entries are evicted). Only model values are stored — never
/// tokens or API keys (those live in the Keychain and never pass through here).
public actor OfflineCache {
    /// A cached value and when it was saved.
    public struct Entry<Value: Sendable>: Sendable {
        public var value: Value
        public var savedAt: Date
    }

    public struct Limits: Sendable {
        /// Larger entries are not stored (e.g. a canvas full of inline images).
        public var maxEntryBytes: Int
        /// Oldest entries are removed until the folder is below this.
        public var maxTotalBytes: Int
        public init(maxEntryBytes: Int = 16 << 20, maxTotalBytes: Int = 96 << 20) {
            self.maxEntryBytes = maxEntryBytes
            self.maxTotalBytes = maxTotalBytes
        }
    }

    public enum Key: Sendable, Hashable {
        case projects(workspaceId: String)
        case structure(projectId: String)
        case canvas(projectId: String)

        var fileName: String {
            switch self {
            case .projects(let id): "projects-\(OfflineCache.safe(id)).json"
            case .structure(let id): "structure-\(OfflineCache.safe(id)).json"
            case .canvas(let id): "canvas-\(OfflineCache.safe(id)).json"
            }
        }
    }

    private struct Envelope<Value: Codable>: Codable {
        var version: Int
        var savedAt: Date
        var payload: Value
    }
    private static let version = 1

    public nonisolated let directory: URL
    private let limits: Limits
    private let fileManager = FileManager()

    /// `directory` is this cache's own folder (created on first write).
    public init(directory: URL, limits: Limits = Limits()) {
        self.directory = directory
        self.limits = limits
    }

    /// The cache for one user on one server, under
    /// `Application Support/<bundle id>/OfflineCache/<hash of server + user>`.
    public init(server: URL, userId: String, root: URL? = nil, limits: Limits = Limits()) {
        let base = root ?? Self.defaultRoot
        self.init(directory: base.appendingPathComponent(Self.scope(server: server, userId: userId), isDirectory: true), limits: limits)
    }

    public static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Spark", isDirectory: true)
            .appendingPathComponent("OfflineCache", isDirectory: true)
    }

    /// Folder name for a server + user: a hash, so neither the address nor the id is on disk
    /// as a path and two servers (or two accounts) never share entries.
    public static func scope(server: URL, userId: String) -> String {
        var origin = (server.scheme ?? "http").lowercased() + "://" + (server.host() ?? "").lowercased()
        if let port = server.port { origin += ":\(port)" }
        let digest = SHA256.hash(data: Data("\(origin)|\(userId)".utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Ids become file names: keep `[A-Za-z0-9_-]`, hash anything else.
    static func safe(_ id: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        if !id.isEmpty, id.count <= 80, id.unicodeScalars.allSatisfy(allowed.contains) { return id }
        return "h" + SHA256.hash(data: Data(id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Read / write

    /// Stores `value`. Returns false when it was too large or couldn't be written (the cache
    /// is best effort: callers never fail because of it).
    @discardableResult
    public func save<Value: Codable & Sendable>(_ value: Value, for key: Key, now: Date = .now) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(Envelope(version: Self.version, savedAt: now, payload: value)),
              data.count <= limits.maxEntryBytes else {
            return false
        }
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(key.fileName)
            try data.write(to: url, options: .atomic)
            // Keep the cache out of backups; it can always be fetched again.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutable = url
            try? mutable.setResourceValues(values)
        } catch {
            return false
        }
        evict(keeping: key.fileName)
        return true
    }

    public func load<Value: Codable & Sendable>(_ type: Value.Type = Value.self, for key: Key) -> Entry<Value>? {
        let url = directory.appendingPathComponent(key.fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let envelope = try? decoder.decode(Envelope<Value>.self, from: data), envelope.version == Self.version else {
            // Unreadable or from another version: drop it rather than fail every time.
            try? fileManager.removeItem(at: url)
            return nil
        }
        return Entry(value: envelope.payload, savedAt: envelope.savedAt)
    }

    public func remove(_ key: Key) {
        try? fileManager.removeItem(at: directory.appendingPathComponent(key.fileName))
    }

    /// Removes everything this cache has stored (e.g. on logout).
    public func removeAll() {
        try? fileManager.removeItem(at: directory)
    }

    /// Bytes on disk.
    public func totalBytes() -> Int { files().reduce(0) { $0 + $1.size } }

    // MARK: Size cap

    private func files() -> [(url: URL, size: Int, modified: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return urls.filter { $0.pathExtension == "json" }.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return (url, values?.fileSize ?? 0, values?.contentModificationDate ?? .distantPast)
        }
    }

    private func evict(keeping kept: String) {
        var all = files()
        var total = all.reduce(0) { $0 + $1.size }
        guard total > limits.maxTotalBytes else { return }
        all.sort { $0.modified < $1.modified }
        for file in all where total > limits.maxTotalBytes && file.url.lastPathComponent != kept {
            try? fileManager.removeItem(at: file.url)
            total -= file.size
        }
    }
}

// MARK: - What is cached

/// Stories, scenes and shots of a project as `ProjectStore` holds them.
public struct CachedProjectStructure: Codable, Sendable, Equatable {
    public var project: ProjectDetail
    public var shotsByScene: [String: [Shot]]
    public init(project: ProjectDetail, shotsByScene: [String: [Shot]]) {
        self.project = project
        self.shotsByScene = shotsByScene
    }
}

/// A value that came from the server, or from the cache because the server was unreachable.
public struct OfflineResult<Value: Sendable>: Sendable {
    public var value: Value
    /// True when `value` is the last saved state, not a fresh answer.
    public var isOffline: Bool
    /// When the cached state was saved (nil for fresh answers).
    public var savedAt: Date?
    public init(value: Value, isOffline: Bool, savedAt: Date? = nil) {
        self.value = value
        self.isOffline = isOffline
        self.savedAt = savedAt
    }
}

public enum OfflineState {
    /// Shown wherever cached state is displayed.
    public static var notice: String { L("offline.notice") }

    /// Errors that mean "the server can't be reached" (as opposed to "the server said no"):
    /// only these fall back to the cache.
    public static func isUnreachable(_ error: Error) -> Bool {
        switch error {
        case APIError.transport: true
        case APIError.server(let status, _, _): status == 502 || status == 503 || status == 504
        case is URLError: true
        default: false
        }
    }
}

public extension APIClient {
    /// The cache for this server and user; nil without a user id (nothing is cached then).
    nonisolated func offlineCache(userId: String?) -> OfflineCache? {
        guard let userId, !userId.isEmpty else { return nil }
        return OfflineCache(server: baseURL, userId: userId)
    }

    /// Runs `fetch` and remembers the answer; when the server is unreachable, returns the
    /// last remembered answer instead (marked `isOffline`). Other errors are thrown as usual.
    func cached<Value: Codable & Sendable>(_ key: OfflineCache.Key, in cache: OfflineCache?,
                                           fetch: @Sendable () async throws -> Value) async throws -> OfflineResult<Value> {
        do {
            let value = try await fetch()
            await cache?.save(value, for: key)
            return OfflineResult(value: value, isOffline: false)
        } catch where OfflineState.isUnreachable(error) {
            guard let entry = await cache?.load(Value.self, for: key) else { throw error }
            return OfflineResult(value: entry.value, isOffline: true, savedAt: entry.savedAt)
        }
    }

    /// The project list, or the last saved one when the server is unreachable.
    func projectsOrCached(in workspaceId: String, userId: String?) async throws -> OfflineResult<[Project]> {
        try await cached(.projects(workspaceId: workspaceId), in: offlineCache(userId: userId)) {
            try await self.projects(in: workspaceId)
        }
    }

    /// A project's canvas nodes, or the last saved snapshot when the server is unreachable.
    func canvasNodesOrCached(projectId: String, userId: String?) async throws -> OfflineResult<[CanvasNode]> {
        try await cached(.canvas(projectId: projectId), in: offlineCache(userId: userId)) {
            try await self.canvasNodes(projectId: projectId)
        }
    }
}
