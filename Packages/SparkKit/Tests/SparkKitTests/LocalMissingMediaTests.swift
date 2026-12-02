import Foundation
import Testing
@testable import SparkKit

// Missing media in local mode: the helper's answers (`GET /local/media/missing`,
// `POST /local/media/restore-missing`, and the two new fields of `GET /local/backups`), and the
// Swedish lines of Inställningar › Arbetssätt.

@Suite struct LocalMissingMediaTests {
    static let missing = #"""
    {"checkedAt":"2026-11-15T13:40:00.000Z","referenced":57,"missing":3,"restorable":2,
     "files":[{"path":"audio/c.wav","inBackup":true},{"path":"user/a.png","inBackup":true},{"path":"user/new.png","inBackup":false}],
     "truncated":false,"durationMs":12}
    """#
    static let restored = #"""
    {"restored":2,"restoredFiles":["audio/c.wav","user/a.png"],"notRestored":1,
     "notRestoredFiles":[{"path":"user/new.png","reason":"not_in_backup"}],
     "missingMedia":{"checkedAt":"2026-11-15T13:41:00.000Z","referenced":57,"missing":1,"restorable":0,
                     "files":[{"path":"user/new.png","inBackup":false}],"truncated":false,"durationMs":9}}
    """#

    static func media(_ missing: Int, _ restorable: Int, files: [String] = []) -> LocalMissingMedia {
        LocalMissingMedia(referenced: 100, missing: missing, restorable: restorable,
                          files: files.map { .init(path: $0, inBackup: true) })
    }

    @Test func theCheckAndTheRestoreAreAskedForWithTheSecretAndDecoded() async throws {
        let host = "local-missing-\(UUID().uuidString.prefix(6).lowercased())"
        let seen = LocalBackupReportTests.Seen()
        StubProtocol.setHandler({ request in
            seen.add("\(request.httpMethod ?? "") \(request.url?.path ?? "") \(request.value(forHTTPHeaderField: "X-Flimmer-Secret") ?? "-")")
            return (200, request.httpMethod == "POST" ? Self.restored : Self.missing)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: InMemoryTokenStore(), session: StubProtocol.session,
                            extraHeaders: ["X-Flimmer-Secret": "s3cret"])
        await api.adopt(AuthTokens(accessToken: "a", refreshToken: "r"))

        let check = try await api.localMissingMedia()
        #expect(check.referenced == 57 && check.missing == 3 && check.restorable == 2 && !check.truncated)
        #expect(check.files.map(\.path) == ["audio/c.wav", "user/a.png", "user/new.png"])
        #expect(check.files.map(\.inBackup) == [true, true, false])
        #expect(check.checkedAt != nil)

        let result = try await api.localRestoreMissingMedia()
        #expect(result.restored == 2 && result.restoredFiles == ["audio/c.wav", "user/a.png"])
        #expect(result.notRestored == 1 && result.notRestoredFiles.map(\.reason) == ["not_in_backup"])
        #expect(result.missingMedia.missing == 1 && result.missingMedia.restorable == 0)
        #expect(seen.all == ["GET /local/media/missing s3cret", "POST /local/media/restore-missing s3cret"])
    }

    @Test(.swedish) func theLineSaysHowManyAreMissingAndHowManyCanComeBack() {
        #expect(LocalMissingMediaText.summary(nil) == nil)
        #expect(LocalMissingMediaText.summary(Self.media(0, 0)) == nil, "nothing is shown when nothing is missing")
        #expect(LocalMissingMediaText.summary(Self.media(3, 2)) == "3 mediefiler saknas. 2 kan återställas från säkerhetskopian.")
        #expect(LocalMissingMediaText.summary(Self.media(3, 1)) == "3 mediefiler saknas. 1 kan återställas från säkerhetskopian.")
        #expect(LocalMissingMediaText.summary(Self.media(3, 3)) == "3 mediefiler saknas. Alla kan återställas från säkerhetskopian.")
        #expect(LocalMissingMediaText.summary(Self.media(3, 0)) == "3 mediefiler saknas. Ingen av dem finns i säkerhetskopian.")
        #expect(LocalMissingMediaText.summary(Self.media(1, 1)) == "1 mediefil saknas. Den kan återställas från säkerhetskopian.")
        #expect(LocalMissingMediaText.summary(Self.media(1, 0)) == "1 mediefil saknas. Den finns inte i säkerhetskopian.")
        #expect(LocalMissingMediaText.canRestore(Self.media(3, 2)) && !LocalMissingMediaText.canRestore(Self.media(3, 0)) && !LocalMissingMediaText.canRestore(nil))
        #expect(LocalMissingMediaText.accessibilityText(Self.media(0, 0)) == "Inga mediefiler saknas.")
        #expect(LocalMissingMediaText.accessibilityText(Self.media(1, 1)) == "1 mediefil saknas. Den kan återställas från säkerhetskopian.")
    }

    @Test(.swedish) func theNamesAreBounded() {
        #expect(LocalMissingMediaText.names(Self.media(0, 0)) == nil)
        #expect(LocalMissingMediaText.names(Self.media(2, 2, files: ["user/a.png", "audio/b.wav"])) == "Saknas: user/a.png, audio/b.wav")
        #expect(LocalMissingMediaText.names(Self.media(40, 2, files: ["a", "b", "c", "d", "e"])) == "Saknas: a, b, c och 37 till")
        #expect(LocalMissingMediaText.names(Self.media(4, 0)) == nil, "a count without names (an answer that lists none)")
    }

    @Test(.swedish) func theMessageAfterRestoring() throws {
        func result(_ restored: Int, _ reasons: [String]) -> LocalMediaRestore {
            LocalMediaRestore(restored: restored, restoredFiles: [], notRestored: reasons.count,
                              notRestoredFiles: reasons.map { .init(path: "p", reason: $0, message: nil) },
                              missingMedia: Self.media(reasons.count, 0))
        }
        #expect(LocalMissingMediaText.result(result(2, [])) == "2 mediefiler återställdes från säkerhetskopian.")
        #expect(LocalMissingMediaText.result(result(1, [])) == "1 mediefil återställdes från säkerhetskopian.")
        #expect(LocalMissingMediaText.result(result(2, ["not_in_backup"]))
                == "2 mediefiler återställdes från säkerhetskopian. 1 saknas fortfarande: den finns inte i säkerhetskopian.")
        #expect(LocalMissingMediaText.result(result(1, ["not_in_backup", "not_in_backup"]))
                == "1 mediefil återställdes från säkerhetskopian. 2 saknas fortfarande: de finns inte i säkerhetskopian.")
        #expect(LocalMissingMediaText.result(result(1, ["failed"])) == "1 mediefil återställdes från säkerhetskopian. 1 saknas fortfarande.")
        #expect(LocalMissingMediaText.result(result(0, ["not_in_backup"])) == "Filen finns inte i säkerhetskopian och kunde inte återställas.")
        #expect(LocalMissingMediaText.result(result(0, ["not_in_backup", "not_in_backup"])) == "Filerna finns inte i säkerhetskopian och kunde inte återställas.")
        #expect(LocalMissingMediaText.result(result(0, ["failed"])) == "Filerna kunde inte återställas. De ligger kvar i säkerhetskopian.")
        #expect(LocalMissingMediaText.result(result(0, [])) == "Inga filer saknas längre.")
        // The helper's real answer.
        let decoded = try APIClient.decoder.decode(LocalMediaRestore.self, from: Data(Self.restored.utf8))
        #expect(LocalMissingMediaText.result(decoded) == "2 mediefiler återställdes från säkerhetskopian. 1 saknas fortfarande: den finns inte i säkerhetskopian.")
    }

    /// `GET /local/backups` from the helper that checks: the latest check and how the media were copied.
    @Test(.swedish) func theBackupReportCarriesTheLatestCheckAndWhetherTheMediaWereClonedOrCopied() throws {
        func report(_ extra: String) throws -> LocalBackupReport {
            let json = LocalBackupReportTests.answer.trimmingCharacters(in: .whitespacesAndNewlines).dropLast() + extra + "}"
            return try APIClient.decoder.decode(LocalBackupReport.self, from: Data(json.utf8))
        }
        // An older helper says neither: nothing is shown.
        let old = try LocalBackupReportTests.report()
        #expect(old.mediaCopy == nil && old.missingMedia == nil)
        #expect(LocalBackupSummary(report: old).mediaCopyText == nil)
        #expect(LocalBackupSummary(report: nil).mediaCopyText == nil)

        let cloned = try report(#","mediaCopy":{"method":"cloned","cloned":40,"copied":0,"reused":0,"bytes":1000000000,"spaceUsed":0,"reason":null,"backup":"flimmer-20261115T133200000Z.tar.gz"},"missingMedia":null,"missingMediaError":null"#)
        #expect(cloned.mediaCopy == LocalMediaCopy(method: .cloned, cloned: 40, bytes: 1_000_000_000, backup: "flimmer-20261115T133200000Z.tar.gz"))
        #expect(cloned.missingMedia == nil)
        #expect(LocalBackupSummary(report: cloned).mediaCopyText == "Den senaste kopian klonade mediefilerna (ingen kopiering behövdes).")

        let copied = try report(#","mediaCopy":{"method":"copied","cloned":0,"copied":40,"reused":0,"bytes":1000000000,"spaceUsed":1000000000,"reason":"the backup folder is on another volume than the media","backup":"b"},"missingMedia":\#(Self.missing)"#)
        #expect(copied.mediaCopy?.method == .copied && copied.mediaCopy?.copied == 40)
        #expect(LocalBackupSummary(report: copied).mediaCopyText
                == "Den senaste kopian kopierade mediefilerna i stället för att klona dem (säkerhetskopiorna ligger på en annan volym än projekten). De tar sin storlek en gång till.")
        #expect(copied.missingMedia?.missing == 3 && copied.missingMedia?.restorable == 2)
        // A copy is a copy: the detail line does not claim the room is shared, whatever was measured.
        var all = copied
        all.mediaOnlyInBackupsBytes = 0
        #expect(LocalBackupSummary(report: all, onDisk: .init(bytes: 1_010_000_000, exact: true, files: 43)).detailText
                == "Databasen: 10 MB i 2 kopior. Bilder, ljud och video: 1 GB i en egen kopia.")

        // The other reasons, and one the app does not know (said without a reason).
        func why(_ reason: String?) -> String? { LocalMediaCopy(method: .copied, copied: 1, reason: reason).reasonText }
        #expect(why("/bin/cp may not be run (EPERM)") == "systemets kopieringsverktyg gick inte att använda")
        #expect(why("/bin/cp is not available") == "systemets kopieringsverktyg gick inte att använda")
        #expect(why("the volume did not clone the files (its free space fell by their size)") == "volymen kan inte klona filer")
        #expect(why("cp: clonefile failed: Operation not supported") == nil && why(nil) == nil)
        #expect(LocalMediaCopy(method: .copied, copied: 1, reason: "something new").detailText
                == "Den senaste kopian kopierade mediefilerna i stället för att klona dem. De tar sin storlek en gång till.")
        // Nothing new in any backup yet, or a method from a newer helper: no line.
        #expect(LocalMediaCopy(method: .unchanged).detailText == nil)
        let unknown = try APIClient.decoder.decode(LocalMediaCopy.self, from: Data(#"{"method":"hardlinked"}"#.utf8))
        #expect(unknown.method == .unchanged && unknown.detailText == nil)
    }
}
