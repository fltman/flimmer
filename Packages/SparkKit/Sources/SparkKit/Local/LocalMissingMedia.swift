import Foundation

/// Media files the local database refers to that are not on disk (videoproducer
/// `docs/STANDALONE.md`, "Missing media"). The helper looks for them after start, before every
/// backup and when asked; the backups' media store is where they can be restored from.
public struct LocalMissingMedia: Decodable, Sendable, Equatable {
    public struct File: Decodable, Sendable, Equatable, Identifiable {
        /// The path under the uploads folder, e.g. `user/4f0c….png`.
        public var path: String
        /// True when the backups hold a copy.
        public var inBackup: Bool
        public var id: String { path }

        public init(path: String, inBackup: Bool) {
            self.path = path
            self.inBackup = inBackup
        }
    }

    public var checkedAt: Date?
    /// Files the database refers to.
    public var referenced: Int
    /// Of those, not on disk.
    public var missing: Int
    /// Of the missing, in the backups.
    public var restorable: Int
    /// Some of the missing (the helper lists at most 20); `truncated` when there are more.
    public var files: [File]
    public var truncated: Bool

    public init(checkedAt: Date? = nil, referenced: Int, missing: Int, restorable: Int, files: [File] = [], truncated: Bool = false) {
        self.checkedAt = checkedAt
        self.referenced = referenced
        self.missing = missing
        self.restorable = restorable
        self.files = files
        self.truncated = truncated
    }

    private enum CodingKeys: String, CodingKey { case checkedAt, referenced, missing, restorable, files, truncated }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        checkedAt = try c.decodeIfPresent(Date.self, forKey: .checkedAt)
        referenced = try c.decodeIfPresent(Int.self, forKey: .referenced) ?? 0
        missing = try c.decode(Int.self, forKey: .missing)
        restorable = try c.decodeIfPresent(Int.self, forKey: .restorable) ?? 0
        files = try c.decodeIfPresent([File].self, forKey: .files) ?? []
        truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
    }
}

/// What `POST /local/media/restore-missing` did. Nothing is ever deleted or overwritten.
public struct LocalMediaRestore: Decodable, Sendable, Equatable {
    public struct NotRestored: Decodable, Sendable, Equatable {
        public var path: String
        /// `not_in_backup`: no backup ever held the file. `failed`: the copy could not be made.
        public var reason: String
        public var message: String?
    }

    public var restored: Int
    public var restoredFiles: [String]
    public var notRestored: Int
    public var notRestoredFiles: [NotRestored]
    /// The check, run again afterwards.
    public var missingMedia: LocalMissingMedia
}

/// How the newest backup that added media got them into the backup folder: as clones (APFS:
/// no room of their own) or as ordinary copies, because cloning was refused or not possible.
public struct LocalMediaCopy: Decodable, Sendable, Equatable {
    public enum Method: String, Sendable { case cloned, copied, unchanged }

    public var method: Method
    public var cloned: Int
    public var copied: Int
    /// The new files' sizes added up.
    public var bytes: Int
    /// The helper's reason for copying, in English (for the log; see `reasonText`).
    public var reason: String?
    /// The backup this is about.
    public var backup: String?

    public init(method: Method, cloned: Int = 0, copied: Int = 0, bytes: Int = 0, reason: String? = nil, backup: String? = nil) {
        self.method = method
        self.cloned = cloned
        self.copied = copied
        self.bytes = bytes
        self.reason = reason
        self.backup = backup
    }

    private enum CodingKeys: String, CodingKey { case method, cloned, copied, bytes, reason, backup }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A method this app does not know is treated as "nothing to say".
        method = Method(rawValue: try c.decodeIfPresent(String.self, forKey: .method) ?? "") ?? .unchanged
        cloned = try c.decodeIfPresent(Int.self, forKey: .cloned) ?? 0
        copied = try c.decodeIfPresent(Int.self, forKey: .copied) ?? 0
        bytes = try c.decodeIfPresent(Int.self, forKey: .bytes) ?? 0
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        backup = try c.decodeIfPresent(String.self, forKey: .backup)
    }

    /// Why the files were copied, for the reasons the helper is known to give.
    public var reasonText: String? {
        guard method == .copied, let reason = reason?.lowercased() else { return nil }
        // The helper's own English reasons (`reason` is the helper's word, never a text of the app).
        if reason.contains("another volume") { return L("backup.copyReason.otherVolume") } // i18n:ok the helper's own English words
        if reason.contains("free space") { return L("backup.copyReason.cannotClone") } // i18n:ok the helper's own English words
        if reason.contains("not available") || reason.contains("may not be run") || reason.contains("no cloning cp") { // i18n:ok the helper's own English words
            return L("backup.copyReason.toolUnavailable")
        }
        return nil
    }

    /// The line under the backup facts in Inställningar › Arbetssätt. Nil when no backup has
    /// added media yet.
    public var detailText: String? {
        switch method {
        case .unchanged: return nil
        case .cloned:
            return L("backup.media.cloned")
        case .copied:
            return reasonText.map { L("backup.media.copied.reason", $0) } ?? L("backup.media.copied")
        }
    }
}

public extension APIClient {
    /// Local mode: checks now which media files the database refers to are not on disk.
    func localMissingMedia() async throws -> LocalMissingMedia {
        try await getEnvelope("/local/media/missing")
    }

    /// Local mode: puts the missing media files back from the backups. Never deletes or
    /// overwrites; the answer says what was restored and what could not be.
    func localRestoreMissingMedia() async throws -> LocalMediaRestore {
        struct NoBody: Encodable {}
        return try await postEnvelope("/local/media/restore-missing", NoBody())
    }
}

/// The missing-files line of Inställningar › Arbetssätt, as text.
public enum LocalMissingMediaText {

    /// "3 mediefiler saknas. 2 kan återställas från säkerhetskopian." Nil when nothing is missing.
    public static func summary(_ media: LocalMissingMedia?) -> String? {
        guard let media, media.missing > 0 else { return nil }
        let first = L("localMedia.missing", count: media.missing)
        let second: String
        switch (media.missing, media.restorable) {
        case (1, 0): second = L("localMedia.one.notInBackup")
        case (1, _): second = L("localMedia.one.restorable")
        case (_, 0): second = L("localMedia.many.noneInBackup")
        case let (missing, restorable) where restorable >= missing: second = L("localMedia.many.allRestorable")
        case let (_, restorable): second = L("localMedia.many.someRestorable", count: restorable)
        }
        return "\(first) \(second)"
    }

    /// True when the button "Återställ saknade filer" has something to do.
    public static func canRestore(_ media: LocalMissingMedia?) -> Bool { (media?.restorable ?? 0) > 0 }

    /// The names under the line: "Saknas: user/a.png, audio/b.wav och 3 till". Nil when nothing is missing.
    public static func names(_ media: LocalMissingMedia?, limit: Int = 3) -> String? {
        guard let media, media.missing > 0, !media.files.isEmpty else { return nil }
        let shown = media.files.prefix(limit).map(\.path)
        let more = media.missing - shown.count
        let names = shown.joined(separator: ", ")
        return more > 0 ? L("localMedia.names.more", count: more, names) : L("localMedia.names", names)
    }

    /// What to say after "Återställ saknade filer".
    public static func result(_ restore: LocalMediaRestore) -> String {
        let failed = restore.notRestoredFiles.contains { $0.reason != "not_in_backup" }
        if restore.restored == 0 {
            if restore.notRestored == 0 { return L("localMedia.result.noneMissing") }
            // The number is not written out, so the two forms are two keys.
        return failed ? L("localMedia.result.failed")
                      : (restore.notRestored == 1 ? L("localMedia.result.notInBackup.one") : L("localMedia.result.notInBackup.many"))
        }
        let restored = L("localMedia.result.restored", count: restore.restored)
        guard restore.notRestored > 0 else { return restored }
        // Two whole sentences, one after the other.
        return restored + " " + (failed ? L("localMedia.result.stillMissing", count: restore.notRestored)
                                        : L("localMedia.result.stillMissing.notInBackup", count: restore.notRestored))
    }

    /// One sentence for VoiceOver on the row.
    public static func accessibilityText(_ media: LocalMissingMedia?) -> String {
        summary(media) ?? L("localMedia.noneMissing")
    }
}
