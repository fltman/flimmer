import Foundation
import Testing
@testable import SparkKit

// The backup lines of Inställningar › Arbetssätt in local mode: the helper's report
// (`GET /local/backups`), the room the backup folder really takes, and the Swedish text.

@Suite struct LocalBackupReportTests {
    static let answer = #"""
    {"backupDir":"/c/Backups","lastBackupAt":"2026-11-15T13:32:00.000Z","backupError":null,"unsavedChanges":false,
     "backups":[{"name":"flimmer-20261115T133200000Z.tar.gz","createdAt":"2026-11-15T13:32:00.000Z","size":5100000,"media":true,"mediaFiles":40,"mediaBytes":1000000000},
                {"name":"flimmer-20261114T080500000Z.tar.gz","createdAt":"2026-11-14T08:05:00.000Z","size":5000000,"media":false,"mediaFiles":0,"mediaBytes":0}],
     "databaseBytes":10100000,"mediaBytes":1025000000,"mediaFiles":41,"mediaOnlyInBackupsBytes":25000000}
    """#

    static func report() throws -> LocalBackupReport {
        try APIClient.decoder.decode(LocalBackupReport.self, from: Data(answer.utf8))
    }

    @Test func theHelpersReportIsDecodedAndAskedForWithTheSecret() async throws {
        let host = "local-backups-\(UUID().uuidString.prefix(6).lowercased())"
        let seen = Seen()
        StubProtocol.setHandler({ request in
            seen.add("\(request.httpMethod ?? "") \(request.url?.path ?? "") \(request.value(forHTTPHeaderField: "X-Flimmer-Secret") ?? "-")")
            return (200, Self.answer)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: InMemoryTokenStore(), session: StubProtocol.session,
                            extraHeaders: ["X-Flimmer-Secret": "s3cret"])
        await api.adopt(AuthTokens(accessToken: "a", refreshToken: "r"))
        let report = try await api.localBackups()
        #expect(seen.all == ["GET /local/backups s3cret"])
        #expect(report.backupDir == "/c/Backups" && !report.unsavedChanges && report.backupError == nil)
        #expect(report.backups.map(\.size) == [5_100_000, 5_000_000])
        #expect(report.backups.map(\.media) == [true, false])
        #expect(report.backups[0].mediaFiles == 40 && report.backups[0].mediaBytes == 1_000_000_000)
        #expect(report.databaseBytes == 10_100_000 && report.mediaBytes == 1_025_000_000 && report.mediaFiles == 41)
        #expect(report.mediaOnlyInBackupsBytes == 25_000_000)
        #expect(report.lastBackupAt == report.backups[0].createdAt)
    }

    /// A helper from before media were covered answers without the new fields per backup.
    @Test func backupsWithoutMediaFieldsDecode() throws {
        let old = #"{"backupDir":"/c","lastBackupAt":null,"backupError":"disk full","unsavedChanges":true,"backups":[{"name":"n","createdAt":"2026-11-15T13:32:00.000Z","size":1}],"databaseBytes":1,"mediaBytes":0,"mediaFiles":0,"mediaOnlyInBackupsBytes":0}"#
        let report = try APIClient.decoder.decode(LocalBackupReport.self, from: Data(old.utf8))
        #expect(report.backups[0].media == nil && report.backups[0].mediaFiles == nil && report.backupError == "disk full")
    }

    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }
}

@Suite struct LocalBackupSummaryTests {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        c.locale = Locale(identifier: "sv_SE")
        return c
    }
    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @Test func bytesAreWrittenAsFinderCountsThemWithADecimalComma() {
        #expect(LocalBackupSummary.bytes(0) == "0 kB")
        #expect(LocalBackupSummary.bytes(1) == "1 kB")
        #expect(LocalBackupSummary.bytes(512_000) == "512 kB")
        #expect(LocalBackupSummary.bytes(5_100_000) == "5,1 MB")
        #expect(LocalBackupSummary.bytes(5_000_000) == "5 MB")
        #expect(LocalBackupSummary.bytes(81_100_000) == "81 MB")
        #expect(LocalBackupSummary.bytes(999_600_000) == "1 GB")
        #expect(LocalBackupSummary.bytes(999_400_000) == "999 MB")
        #expect(LocalBackupSummary.bytes(999_700) == "1 MB")
        #expect(LocalBackupSummary.bytes(1_200_000_000) == "1,2 GB")
        #expect(LocalBackupSummary.bytes(25_400_000_000) == "25 GB")
        #expect(LocalBackupSummary.bytes(-5) == "0 kB")
    }

    @Test(.swedish) func whenTheLatestBackupWasTaken() throws {
        let report = try LocalBackupReportTests.report() // 15 Nov 2026, 14:32 in Stockholm
        let summary = LocalBackupSummary(report: report)
        let c = Self.calendar
        #expect(summary.latestText(now: Self.date(2026, 11, 15, 18, 0), calendar: c) == "idag 14:32")
        #expect(summary.latestText(now: Self.date(2026, 11, 16, 0, 5), calendar: c) == "igår 14:32")
        #expect(summary.latestText(now: Self.date(2026, 11, 20, 9, 0), calendar: c) == "15 nov. 2026 14:32")
        #expect(summary.countText == "2 kopior")

        var one = report
        one.backups.removeLast()
        #expect(LocalBackupSummary(report: one).countText == "1 kopia")
        // The newest backup's own time when the helper has not taken one in this run.
        one.lastBackupAt = nil
        #expect(LocalBackupSummary(report: one).latestText(now: Self.date(2026, 11, 15, 18, 0), calendar: c) == "idag 14:32")
    }

    @Test(.swedish) func beforeTheHelperAnswersAndBeforeTheFirstBackup() throws {
        let nothing = LocalBackupSummary(report: nil)
        #expect(nothing.latestText() == "–" && nothing.countText == "–" && nothing.sizeText == "–" && nothing.detailText == nil)
        #expect(nothing.accessibilityText() == "Säkerhetskopior: läser in.")

        var empty = try LocalBackupReportTests.report()
        empty.backups = []
        empty.lastBackupAt = nil
        empty.databaseBytes = 0; empty.mediaBytes = 0; empty.mediaFiles = 0; empty.mediaOnlyInBackupsBytes = 0
        let none = LocalBackupSummary(report: empty, onDisk: .init(bytes: 0, exact: true, files: 0))
        #expect(none.latestText() == "Ingen än" && none.countText == "Ingen än" && none.sizeText == "Inget än" && none.detailText == nil)
        #expect(none.accessibilityText() == "Ingen säkerhetskopia har tagits än.")
    }

    @Test(.swedish) func theSizeSaysWhatTheNumberIs() throws {
        let report = try LocalBackupReportTests.report()
        // Measured on APFS: what deleting the folder would free.
        let measured = LocalBackupSummary(report: report, onDisk: .init(bytes: 35_100_000, exact: true, files: 43))
        #expect(measured.sizeText == "35 MB på disken")
        #expect(measured.detailText == "Databasen: 10 MB i 2 kopior. Bilder, ljud och video: 1 GB, varav 1 GB delar plats med originalen och 25 MB bara finns i kopiorna.")
        #expect(measured.accessibilityText(now: Self.date(2026, 11, 15, 18, 0), calendar: Self.calendar)
                == "Senaste säkerhetskopia idag 14:32. 2 kopior tar 35 MB på disken.")
        // A volume that does not say what is shared: the files' allocated sizes, named as such.
        let allocated = LocalBackupSummary(report: report, onDisk: .init(bytes: 1_035_000_000, exact: false, files: 43))
        #expect(allocated.sizeText == "1 GB (filernas storlek på disken)")
        #expect(allocated.detailText == "Databasen: 10 MB i 2 kopior. Bilder, ljud och video: 1 GB i en egen kopia.")
        // The folder could not be measured: the helper's numbers, as an estimate.
        #expect(LocalBackupSummary(report: report).sizeText == "35 MB (uppskattat)")

        var shared = report
        shared.mediaOnlyInBackupsBytes = 0
        #expect(LocalBackupSummary(report: shared, onDisk: .init(bytes: 10_100_000, exact: true, files: 43)).detailText
                == "Databasen: 10 MB i 2 kopior. Bilder, ljud och video: 1 GB, som delar plats med originalen och inte tar någon egen.")
        var old = report
        old.mediaFiles = 0; old.mediaBytes = 0; old.mediaOnlyInBackupsBytes = 0
        #expect(LocalBackupSummary(report: old).detailText == "Databasen: 10 MB i 2 kopior. Kopiorna är från innan bilder, ljud och video kom med.")
        var failed = shared
        failed.backupError = "ENOSPC"
        #expect(LocalBackupSummary(report: failed).detailText?.hasSuffix("Den senaste kopieringen misslyckades.") == true)
        #expect(LocalBackupSummary(report: failed).detailText?.contains("ENOSPC") == false)
    }

    /// A backup cut short was listed like the others. The helper now marks it.
    @Test(.swedish) func aDamagedBackupIsSaidAndCounted() throws {
        let marked = #"{"backupDir":"/c","lastBackupAt":null,"backupError":null,"unsavedChanges":false,"backups":[{"name":"n","createdAt":"2026-11-15T13:32:00.000Z","size":1,"media":true,"intact":false,"damage":"length"},{"name":"m","createdAt":"2026-11-14T13:32:00.000Z","size":1,"media":true,"intact":true,"damage":null}],"databaseBytes":2,"mediaBytes":0,"mediaFiles":0,"mediaOnlyInBackupsBytes":0}"#
        let report = try APIClient.decoder.decode(LocalBackupReport.self, from: Data(marked.utf8))
        #expect(report.backups.map(\.intact) == [false, true] && report.backups[0].damage == "length")
        #expect(LocalBackupSummary(report: report).detailText?.hasSuffix("1 kopia är skadad och erbjuds inte för återställning.") == true)
        var two = report
        two.backups[1].intact = false
        #expect(LocalBackupSummary(report: two).detailText?.contains("2 kopior är skadade och erbjuds inte för återställning.") == true)
        // From a helper that does not check: nothing is said.
        let unchecked = try LocalBackupReportTests.report()
        #expect(unchecked.backups.allSatisfy { $0.intact == nil })
        #expect(LocalBackupSummary(report: unchecked).detailText?.contains("skadad") == false)
    }

    @Test(.english) func aDamagedBackupIsSaidInEnglish() throws {
        var report = try LocalBackupReportTests.report()
        report.backups[0].intact = false
        #expect(LocalBackupSummary(report: report).detailText?.hasSuffix("1 backup is damaged and is not offered for restoring.") == true)
    }
}

@Suite struct DiskFootprintTests {
    /// A clone takes no room of its own while its original is there, and all of it once the
    /// original is gone; a hard link is counted once. Needs a volume that clones (APFS): the
    /// temporary folder of a Mac is one. On another volume the test checks the fallback instead.
    @Test func aCloneCountsOnlyWhatItDoesNotShare() throws {
        let fm = FileManager.default
        let root = TestTemp.root.appendingPathComponent("footprint-\(UUID().uuidString)", isDirectory: true)
        let live = root.appendingPathComponent("live", isDirectory: true)
        let backups = root.appendingPathComponent("Backups", isDirectory: true)
        try fm.createDirectory(at: live, withIntermediateDirectories: true)
        try fm.createDirectory(at: backups.appendingPathComponent("media/user", isDirectory: true), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let megabyte = 1 << 20
        var bytes = Data(count: 4 * megabyte)
        bytes.withUnsafeMutableBytes { raw in
            var generator = SystemRandomNumberGenerator()
            for i in stride(from: 0, to: raw.count, by: 8) { raw.storeBytes(of: generator.next(), toByteOffset: i, as: UInt64.self) }
        }
        let original = live.appendingPathComponent("a.bin")
        try bytes.write(to: original)
        let clone = backups.appendingPathComponent("media/user/a.bin")
        try fm.copyItem(at: original, to: clone) // FileManager clones on APFS
        let own = backups.appendingPathComponent("flimmer-x.tar.gz")
        try Data(count: megabyte).write(to: own)
        try fm.linkItem(at: own, to: backups.appendingPathComponent("second-name.tar.gz"))
        sync()

        let measure = try #require(DiskFootprint.measure(backups))
        #expect(measure.files == 2, "the hard link is the same file")
        guard measure.exact, DiskFootprint.privateSize(of: clone) == 0 else {
            // Not a cloning volume: every file counts with what it has allocated.
            #expect(measure.bytes >= Int64(5 * megabyte))
            return
        }
        #expect(measure.bytes >= Int64(megabyte) && measure.bytes < Int64(megabyte + megabyte / 2), "only the file of its own: \(measure.bytes)")

        // The original is deleted: now the backups hold those blocks alone.
        try fm.removeItem(at: original)
        sync()
        let after = try #require(DiskFootprint.measure(backups))
        #expect(after.bytes >= Int64(5 * megabyte) && after.bytes < Int64(6 * megabyte), "\(after.bytes)")
        #expect(after.exact)
        #expect(DiskFootprint.measure(root.appendingPathComponent("nowhere")) == nil || DiskFootprint.measure(root.appendingPathComponent("nowhere"))?.files == 0)
    }
}
