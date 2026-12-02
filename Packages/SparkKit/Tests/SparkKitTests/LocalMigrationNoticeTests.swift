import Foundation
import Testing
@testable import SparkKit

/// Work on This Mac backs the database up before a pending
/// migration (videoproducer test/premigration-backup.test.ts and local-premigration.test.ts).
/// The helper says what this start migrated in `GET /local/status` (`migration`), and the project
/// browser shows one line about it, once; a backup that could not be taken means no migration and
/// the recovery view says why (`backup_failed`).
@Suite(.swedish) struct LocalMigrationNoticeTests {
    @Test func radenVisasEnGångPerUppdatering() throws {
        let defaults = try #require(UserDefaults(suiteName: "k1e-local-migration-\(UUID().uuidString)"))
        let json = #"""
        {"dataDir":"/d","backupDir":"/b","lastBackupAt":null,"backupError":null,"unsavedChanges":false,"backups":[],"ffmpeg":{"available":true},
         "migration":{"from":11,"to":12,"backup":"flimmer-20261125T100000000Z-before-0012.tar.gz"}}
        """#
        let status = try APIClient.decoder.decode(LocalLibraryStatus.self, from: Data(json.utf8))
        #expect(status.migration == LocalMigration(from: 11, to: 12, backup: "flimmer-20261125T100000000Z-before-0012.tar.gz"))
        #expect(LocalMigration.lineOnce(status.migration, defaults: defaults)
                == "Databasen uppdaterades till version 12. En kopia från före uppdateringen finns i Säkerhetskopior.")
        #expect(LocalMigration.lineOnce(status.migration, defaults: defaults) == nil, "en gång")
        // The next migration has its own line.
        #expect(LocalMigration.lineOnce(LocalMigration(from: 12, to: 13, backup: "flimmer-20270101T100000000Z-before-0013.tar.gz"), defaults: defaults) != nil)
        // An older helper, or a start that migrated nothing: no line.
        let older = #"{"dataDir":"/d","backupDir":"/b","lastBackupAt":null,"backupError":null,"unsavedChanges":false,"backups":[],"ffmpeg":{"available":true}}"#
        #expect(try APIClient.decoder.decode(LocalLibraryStatus.self, from: Data(older.utf8)).migration == nil)
        #expect(LocalMigration.lineOnce(nil, defaults: defaults) == nil)
        let english = bothLanguages { LocalMigration(from: 11, to: 12, backup: nil).line }.en
        #expect(english == "The database was updated to version 12. A copy from before the update is in Backups.")
    }

    @Test func enKopiaSomInteGickAttTaGerÅterställningsvyn() throws {
        let body = #"{"status":"recovery","mode":"local","recovery":{"reason":"backup_failed","message":"The database could not be backed up before the update to schema 12, so it was not migrated (it is at 11): EACCES","backups":[]}}"#
        guard case .recovery(let info)? = HTTPHelperProbe.parseHealth(Data(body.utf8)) else {
            Issue.record("inte återställningsläget"); return
        }
        #expect(info.reason == .backupFailed)
        #expect(info.explanation.hasPrefix("Flimmer kunde inte ta en kopia av databasen före uppdateringen")) // i18n:ok the test reads the Swedish text
        let browser = try AppSource.read("App/Sources/Projects/ProjectBrowserView.swift")
        #expect(browser.contains("LocalMigration.lineOnce(status.migration)"))
    }
}
