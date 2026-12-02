import Foundation

/// Keeps the session in memory only. Local mode has no account: every launch gets a new
/// session from the helper with the one-time secret, so there is nothing to keep in the Keychain.
public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: AuthTokens?

    public init() {}
    public func load() -> AuthTokens? { lock.withLock { tokens } }
    public func save(_ tokens: AuthTokens?) { lock.withLock { self.tokens = tokens } }
}

/// What the helper reports about itself (`GET /local/status`).
public struct LocalLibraryStatus: Decodable, Sendable, Equatable {
    public struct Ffmpeg: Decodable, Sendable, Equatable {
        public var available: Bool
    }
    public var dataDir: String
    public var backupDir: String
    public var lastBackupAt: Date?
    public var backupError: String?
    /// True when something was written since the last backup.
    public var unsavedChanges: Bool
    /// Newest first.
    public var backups: [LocalBackup]
    public var ffmpeg: Ffmpeg
    /// What this start of the helper migrated, nil when nothing (or an older helper).
    public var migration: LocalMigration?
}

/// The helper migrated the database at this start (`GET /local/status` `migration`):
/// from and to which schema version, and the backup it took before (in Säkerhetskopior).
public struct LocalMigration: Decodable, Sendable, Equatable {
    public var from: Int
    public var to: Int
    public var backup: String?
    public init(from: Int, to: Int, backup: String?) { self.from = from; self.to = to; self.backup = backup }

    /// "Databasen uppdaterades till version 12. En kopia från före uppdateringen finns i Säkerhetskopior."
    public var line: String { L("localMigration.line", Localization.number(Double(to))) }

    /// Said once (per backup, on this Mac): nil when this one has been shown, else the line, and
    /// it counts as shown from now on.
    public static func lineOnce(_ migration: LocalMigration?, defaults: UserDefaults = .standard) -> String? {
        guard let migration else { return nil }
        let key = "localMigration.shown"
        let id = migration.backup ?? "\(migration.from)-\(migration.to)"
        var shown = defaults.stringArray(forKey: key) ?? []
        guard !shown.contains(id) else { return nil }
        shown.append(id)
        defaults.set(Array(shown.suffix(20)), forKey: key)
        return migration.line
    }
}

public extension APIClient {
    /// A client for the local helper: the secret on every request, the session in memory.
    static func local(_ endpoint: LocalServerEndpoint, session: URLSession = SecretSession.local) -> APIClient {
        APIClient(baseURL: endpoint.baseURL, tokenStore: InMemoryTokenStore(), session: session, extraHeaders: endpoint.headers)
    }

    /// Local mode: folders, backups and what is missing (ffmpeg).
    func localStatus() async throws -> LocalLibraryStatus {
        try await getEnvelope("/local/status")
    }

    /// Local mode: takes a backup of the database now. Returns its name.
    @discardableResult
    func localBackupNow() async throws -> String {
        struct Answer: Decodable { var name: String }
        struct NoBody: Encodable {}
        let answer: Answer = try await postEnvelope("/local/backup", NoBody())
        return answer.name
    }
}
