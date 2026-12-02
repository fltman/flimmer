import Foundation

/// What the helper reports about its backups (`GET /local/backups`; videoproducer
/// `docs/STANDALONE.md`). A backup is a copy of the database plus a list of the media at that
/// instant; the media themselves are in one store that all backups share.
public struct LocalBackupReport: Decodable, Sendable, Equatable {
    public struct Backup: Decodable, Sendable, Equatable, Identifiable {
        public var name: String
        public var createdAt: Date
        /// Bytes of the database copy.
        public var size: Int
        /// False for a backup from before media were covered.
        public var media: Bool?
        public var mediaFiles: Int?
        public var mediaBytes: Int?
        /// False when the helper read it and it is not what was written; nil from a helper that
        /// does not check. A damaged backup is never offered for restoring.
        public var intact: Bool?
        /// Why: "length", "checksum" or "unreadable".
        public var damage: String?
        public var id: String { name }
    }

    public var backupDir: String
    public var lastBackupAt: Date?
    public var backupError: String?
    /// True when something was written since the last backup.
    public var unsavedChanges: Bool
    /// Newest first.
    public var backups: [Backup]
    /// The database copies, added up.
    public var databaseBytes: Int
    /// The media store: the sizes of its files as Finder lists them. On APFS most of it shares
    /// its blocks with the live files and takes no room of its own.
    public var mediaBytes: Int
    public var mediaFiles: Int
    /// The part of `mediaBytes` whose original is gone or changed: only the backups have it.
    public var mediaOnlyInBackupsBytes: Int
    /// Whether the newest backup that added media cloned or copied them. Nil from a helper
    /// that does not say, and before any backup has media.
    public var mediaCopy: LocalMediaCopy?
    /// The helper's latest check for missing media (it does not run one for this answer; see
    /// `APIClient.localMissingMedia`). Nil before the first check and from an older helper.
    public var missingMedia: LocalMissingMedia?
}

public extension APIClient {
    /// Local mode: when the latest backup was taken and what the backups hold.
    func localBackups() async throws -> LocalBackupReport {
        try await getEnvelope("/local/backups")
    }
}

/// How much room a folder really takes on disk.
public enum DiskFootprint {
    public struct Measure: Sendable, Equatable {
        /// Bytes that deleting the folder would free.
        public var bytes: Int64
        /// True when every file reported its private size (APFS): blocks shared with a clone
        /// elsewhere are not counted. False: allocated sizes, where a clone counts in full.
        public var exact: Bool
        public var files: Int

        public init(bytes: Int64, exact: Bool, files: Int) {
            self.bytes = bytes
            self.exact = exact
            self.files = files
        }
    }

    /// The bytes of `file` that no other file shares (`ATTR_CMNEXT_PRIVATESIZE`): what deleting
    /// it would free. Nil where the file system does not say.
    public static func privateSize(of file: URL) -> Int64? {
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // The answer: a 4-byte length, then the 8-byte size (not aligned).
        var buffer = [UInt8](repeating: 0, count: 16)
        let result = file.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return getattrlist(path, &attributes, &buffer, buffer.count, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW))
        }
        guard result == 0 else { return nil }
        let length = buffer.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        guard length >= 12 else { return nil }
        return buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) }
    }

    /// Adds up the regular files under `folder`, each once (a hard link counts once). Reads
    /// metadata only. Nil when the folder cannot be listed.
    public static func measure(_ folder: URL, fileManager: FileManager = .default) -> Measure? {
        guard let walker = fileManager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: []) else { return nil }
        var measure = Measure(bytes: 0, exact: true, files: 0)
        var seen = Set<UInt64>()
        for case let file as URL in walker {
            var info = stat()
            guard file.withUnsafeFileSystemRepresentation({ $0.map { lstat($0, &info) } ?? -1 }) == 0,
                  (info.st_mode & S_IFMT) == S_IFREG, seen.insert(UInt64(info.st_ino)).inserted else { continue }
            measure.files += 1
            if let own = privateSize(of: file) {
                measure.bytes += own
            } else {
                measure.exact = false
                measure.bytes += Int64(info.st_blocks) * 512
            }
        }
        return measure
    }
}

/// The backup lines of Inställningar › Arbetssätt, as text: when the latest backup was taken
/// and how much room the backups take.
public struct LocalBackupSummary: Sendable, Equatable {
    public var report: LocalBackupReport?
    /// The backup folder as measured on disk (`DiskFootprint.measure`), when it could be.
    public var onDisk: DiskFootprint.Measure?

    public init(report: LocalBackupReport?, onDisk: DiskFootprint.Measure? = nil) {
        self.report = report
        self.onDisk = onDisk
    }

    public var latest: Date? { report?.lastBackupAt ?? report?.backups.first?.createdAt }
    public var count: Int { report?.backups.count ?? 0 }

    /// "12 kopior", "1 kopia", "Ingen än"; "–" before the helper has answered.
    public var countText: String {
        guard let report else { return "–" }
        return report.backups.isEmpty ? L("backup.none") : L("backup.count", count: report.backups.count)
    }

    /// When the latest backup was taken, in words: "idag 14:32", "igår 09:05", "12 nov. 2026 18:40".
    public func latestText(now: Date = Date(), calendar: Calendar = .current, locale: Locale = Localization.locale) -> String {
        guard report != nil else { return "–" }
        guard let latest else { return L("backup.none") }
        let time = latest.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(latest, inSameDayAs: now) { return L("backup.latest.today", time) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(latest, inSameDayAs: yesterday) { return L("backup.latest.yesterday", time) }
        let day = latest.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        return "\(day) \(time)"
    }

    /// The room the backups take. Measured on disk when it could be ("106 MB på disken");
    /// otherwise the helper's numbers, said for what they are.
    public var sizeText: String {
        guard let report else { return "–" }
        if report.backups.isEmpty, (onDisk?.bytes ?? 0) == 0 { return L("backup.size.nothing") }
        if let onDisk, onDisk.exact { return L("backup.size.onDisk", Self.bytes(onDisk.bytes)) }
        if let onDisk { return L("backup.size.fileSizes", Self.bytes(onDisk.bytes)) }
        return L("backup.size.estimated", Self.bytes(Int64(report.databaseBytes + report.mediaOnlyInBackupsBytes)))
    }

    /// What the number is made of, for the line below it.
    public var detailText: String? {
        guard let report, !report.backups.isEmpty else { return nil }
        // Whole sentences, one after the other.
        var parts = [L("backup.detail.database", Self.bytes(Int64(report.databaseBytes)), countText)]
        if report.mediaFiles > 0 {
            let shared = max(0, report.mediaBytes - report.mediaOnlyInBackupsBytes)
            let media = Self.bytes(Int64(report.mediaBytes))
            if onDisk?.exact == false || report.mediaCopy?.method == .copied {
                parts.append(L("backup.detail.media.ownCopy", media))
            } else if report.mediaOnlyInBackupsBytes > 0 {
                parts.append(L("backup.detail.media.partlyShared", media, Self.bytes(Int64(shared)), Self.bytes(Int64(report.mediaOnlyInBackupsBytes))))
            } else {
                parts.append(L("backup.detail.media.shared", media))
            }
        } else if report.backups.contains(where: { $0.media == false }) {
            parts.append(L("backup.detail.beforeMedia"))
        }
        let damaged = report.backups.filter { $0.intact == false }.count
        if damaged > 0 { parts.append(L("backup.damaged", count: damaged)) }
        if let error = report.backupError, !error.isEmpty { parts.append(L("backup.detail.lastFailed")) }
        return parts.joined(separator: " ")
    }

    /// Whether the media were cloned or copied into the backups, as one short line. Nil when
    /// the helper has not said.
    public var mediaCopyText: String? { report?.mediaCopy?.detailText }

    /// One sentence for VoiceOver on the row.
    public func accessibilityText(now: Date = Date(), calendar: Calendar = .current) -> String {
        guard report != nil else { return L("backup.spoken.loading") }
        guard latest != nil else { return L("backup.spoken.none") }
        return L("backup.spoken.summary", latestText(now: now, calendar: calendar), countText, sizeText)
    }

    /// "0 kB", "512 kB", "5,1 MB", "81 MB", "1,2 GB": decimal units as Finder counts them, with the
    /// region's decimal mark, one decimal below ten.
    public static func bytes(_ count: Int64) -> String {
        let value = Double(max(0, count))
        let units: [(String, Double)] = [("GB", 1e9), ("MB", 1e6), ("kB", 1e3)]
        for (unit, size) in units where value >= size * 0.9995 { // 999,6 MB is "1 GB", not "1000 MB"
            let amount = value / size
            let text = amount < 9.95 ? Localization.number(amount, fractionDigits: 0...1) : Localization.number(amount, fractionDigits: 0...0)
            return "\(text) \(unit)"
        }
        return value == 0 ? "0 kB" : "1 kB"
    }
}
