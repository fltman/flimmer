import Foundation
import Testing
@testable import SparkKit

// The marks follow while the project is open (Sources/SparkKit/Models/MissingMediaRefresh.swift):
// when the report is read again, what a newer report changes, and the project list's number.
@Suite struct MissingMediaRefreshTests {
    static let server = URL(string: "http://localhost:3001")!
    static func file(_ id: String, thumbnail: Bool = true) -> MissingMediaFile {
        MissingMediaFile(assetId: id, name: id, kind: "image", url: "/uploads/user/\(id).png", thumbnailUrl: "/uploads/thumbs/\(id).webp", hasThumbnail: thumbnail)
    }
    static func asset(_ id: String, missing: Bool) throws -> Asset {
        try APIClient.decoder.decode(Asset.self, from: Data(#"{"id":"\#(id)","type":"image","url":"/uploads/user/\#(id).png","thumbnailUrl":"/uploads/thumbs/\#(id).webp","filename":"\#(id).png"\#(missing ? #","fileMissing":true"# : "")}"#.utf8))
    }

    // MARK: When the report is read

    @Test func oneReadAtATimeAndWhatHappensMeanwhileAsksForOneMore() {
        var refresh = MissingMediaRefresh()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let first = refresh.request(.projectOpened, now: t0)
        #expect(first)
        #expect(refresh.isReading)
        // An upload ends while the first answer is on its way: no second request beside it…
        let r1 = refresh.request(.uploadFinished, now: t0.addingTimeInterval(1))
        #expect(!r1)
        let r2 = refresh.request(.generationFinished, now: t0.addingTimeInterval(1))
        #expect(!r2)
        // …but one more read when the first has ended, and only one.
        let r3 = refresh.finished(now: t0.addingTimeInterval(2))
        #expect(r3)
        #expect(refresh.isReading)
        let r4 = refresh.finished(now: t0.addingTimeInterval(3))
        #expect(!r4)
        #expect(!refresh.isReading && refresh.lastRead == t0.addingTimeInterval(3))
    }

    @Test func everyTriggerReadsWhenNothingIsBeingRead() {
        for trigger in MissingMediaRefresh.Trigger.allCases {
            var refresh = MissingMediaRefresh()
            let r5 = refresh.request(trigger, now: Date(timeIntervalSince1970: 0))
            #expect(r5, "\(trigger)")
            let r6 = refresh.finished(now: Date(timeIntervalSince1970: 1))
            #expect(!r6)
            // Right after a read, an upload, a generation and the list still read again.
            if trigger != .becameActive { let r7 = refresh.request(trigger, now: Date(timeIntervalSince1970: 2)); #expect(r7, "\(trigger)") }
        }
    }

    @Test func comingBackToTheAppAgainAndAgainReadsOnce() {
        var refresh = MissingMediaRefresh()
        let t0 = Date(timeIntervalSince1970: 5_000)
        let first = refresh.request(.becameActive, now: t0)
        #expect(first)
        // Active again during the read: nothing more is asked for.
        let r8 = refresh.request(.becameActive, now: t0.addingTimeInterval(0.5))
        #expect(!r8)
        let r9 = refresh.finished(now: t0.addingTimeInterval(1))
        #expect(!r9)
        let r10 = refresh.request(.becameActive, now: t0.addingTimeInterval(5))
        #expect(!r10, "within the spacing")
        let r11 = refresh.request(.becameActive, now: t0.addingTimeInterval(1 + MissingMediaRefresh.activeSpacing - 0.1))
        #expect(!r11)
        let r12 = refresh.request(.becameActive, now: t0.addingTimeInterval(1 + MissingMediaRefresh.activeSpacing))
        #expect(r12)
        // Nothing here reads by itself: without a trigger there is no read (no timer).
        #expect(MissingMediaRefresh().lastRead == nil && !MissingMediaRefresh().isReading)
    }

    // MARK: What a newer report changes

    @Test func aFileThatCameBackIsNoLongerMarkedThoughItsOldAnswerSaysMissing() throws {
        let first = MissingMediaIndex(ProjectMissingMedia(files: [Self.file("a1"), Self.file("a2", thumbnail: false)]), server: Self.server)
        let a1 = try Self.asset("a1", missing: true), a2 = try Self.asset("a2", missing: true)
        #expect(first.availability(of: a1) == .originalMissing(thumbnail: "/uploads/thumbs/a1.webp"))
        #expect(first.availability(of: a2) == .missing, "the report's state, not the older answer's")
        // a1 was replaced by an upload: the next report lists only a2.
        let second = MissingMediaIndex(ProjectMissingMedia(files: [Self.file("a2", thumbnail: false)]), server: Self.server, replacing: first)
        #expect(second.availability(of: a1) == nil, "the asset answer fetched earlier still says fileMissing")
        #expect(second.returned == ["a1"])
        #expect(second.availability(assetId: "a1", url: "/uploads/user/a1.png") == nil)
        #expect(second.availability(of: a2) == .missing)
        #expect(second.count == 1 && second.listCount == 1)
        // It goes missing again: marked again, and no longer "returned".
        let third = MissingMediaIndex(ProjectMissingMedia(files: [Self.file("a1"), Self.file("a2", thumbnail: false)]), server: Self.server, replacing: second)
        #expect(third.availability(of: a1) != nil && third.returned.isEmpty)
        // Everything is back: nothing is marked and the list's number is 0.
        let none = MissingMediaIndex(ProjectMissingMedia(files: []), server: Self.server, replacing: third)
        #expect(none.availability(of: a1) == nil && none.availability(of: a2) == nil)
        #expect(none.isEmpty && none.listCount == 0 && none.returned == ["a1", "a2"])
    }

    @Test func aFileThatWentMissingWhileTheProjectWasOpenIsMarked() throws {
        let fine = try Self.asset("b1", missing: false)
        let first = MissingMediaIndex(ProjectMissingMedia(files: []), server: Self.server)
        #expect(first.availability(of: fine) == nil && first.wasRead)
        let second = MissingMediaIndex(ProjectMissingMedia(files: [Self.file("b1")], canvasFiles: [
            MissingCanvasFile(nodeId: "n1", kind: "video", url: "/uploads/generated/n1.mp4"),
        ]), server: Self.server, replacing: first)
        #expect(second.availability(of: fine) == .originalMissing(thumbnail: "/uploads/thumbs/b1.webp"))
        #expect(second.availability(nodeId: "n1", url: nil) == .missing, "a canvas node's own file too")
        #expect(second.listCount == 2)
        #expect(second != first, "what shows marks is told")
    }

    @Test func noAnswerChangesNothing() throws {
        let first = MissingMediaIndex(ProjectMissingMedia(files: [Self.file("a1")]), server: Self.server)
        // The request failed, or the server has no such check: unknown is never "nothing is missing".
        let after = MissingMediaIndex(nil, server: Self.server, replacing: first)
        #expect(after == first)
        #expect(after.availability(of: try Self.asset("a1", missing: false)) != nil)
        // An asset the report never knew (another project's file) keeps what its own answer says.
        let other = try Self.asset("elsewhere", missing: true)
        let second = MissingMediaIndex(ProjectMissingMedia(files: []), server: Self.server, replacing: first)
        #expect(second.availability(of: other) == .originalMissing(thumbnail: "/uploads/thumbs/elsewhere.webp"))
        // The same report again is the same index: nothing is redrawn.
        #expect(MissingMediaIndex(ProjectMissingMedia(files: [Self.file("a1")]), server: Self.server, replacing: first) == first)
    }

    @Test func aRenderNamesOnlyTheShotsStillMissing() throws {
        func shot(_ name: String, asset: String, missing: Bool) throws -> Shot {
            try APIClient.decoder.decode(Shot.self, from: Data(#"{"id":"\#(name)","sceneId":"sc","name":"\#(name)","status":"draft","sortOrder":0,"takes":[{"id":"t\#(name)","shotId":"\#(name)","assetId":"\#(asset)","version":1,"isSelected":true,"asset":{"id":"\#(asset)","type":"image","url":"/uploads/user/\#(asset).png"\#(missing ? #","fileMissing":true"# : "")}}]}"#.utf8))
        }
        let shots = [try shot("1A", asset: "a1", missing: true), try shot("2B", asset: "a2", missing: true)]
        let first = MissingMediaIndex(ProjectMissingMedia(files: [Self.file("a1"), Self.file("a2")]), server: Self.server)
        #expect(first.affectedShots(shots).map(\.name) == ["1A", "2B"])
        let second = MissingMediaIndex(ProjectMissingMedia(files: [Self.file("a2")]), server: Self.server, replacing: first)
        #expect(second.affectedShots(shots).map(\.name) == ["2B"])
    }

    // MARK: The project list

    @Test func theProjectListsNumberFollowsTheReport() throws {
        let project = try APIClient.decoder.decode(Project.self, from: Data(#"{"id":"p1","workspaceId":"w","name":"Mythos","createdById":"u","createdAt":"2026-11-01T10:00:00.000Z","updatedAt":"2026-11-01T10:00:00.000Z","missingMediaCount":3}"#.utf8))
        #expect(project.missingMediaCount == 3)
        // No report read: the list keeps the server's number.
        #expect(project.withMissingMedia(from: MissingMediaIndex()).missingMediaCount == 3)
        #expect(MissingMediaIndex().listCount == nil)
        let two = MissingMediaIndex(ProjectMissingMedia(files: [Self.file("a1")], canvasFiles: [MissingCanvasFile(nodeId: "n", kind: "image", url: "/uploads/x.png")]), server: Self.server)
        #expect(project.withMissingMedia(from: two).missingMediaCount == 2, "assets and canvas files: the sheet's own number")
        #expect(MissingMediaText.mark(project.withMissingMedia(from: MissingMediaIndex(ProjectMissingMedia(files: []), server: nil)).missingMediaCount) == nil, "0: no mark")
    }

    /// The app has no unit-test target, so this reads its sources: the moments the report is
    /// read again, that nothing reads it on a timer, and who follows it.
    @Test func theAppReadsTheReportAgainAtTheseMomentsAndNeverOnATimer() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Sources")
        guard FileManager.default.fileExists(atPath: app.path) else { return }
        func source(_ path: String) throws -> String { try String(contentsOf: app.appendingPathComponent(path), encoding: .utf8) }
        let session = try source("Projects/ProjectSession.swift"), screen = try source("Projects/ProjectScreen.swift")
        var found: Set<String> = []
        for text in [session, screen] {
            for trigger in MissingMediaRefresh.Trigger.allCases where text.contains("refreshMissingMedia(.\(trigger.rawValue))") { found.insert(trigger.rawValue) }
        }
        #expect(found == ["projectOpened", "becameActive", "uploadFinished", "generationFinished"])
        // The list hands over its own answer instead of asking twice.
        #expect(try source("Projects/ProjectBrowserView.swift").contains("MissingMediaNews.post(report, projectId: project.id)"))
        #expect(screen.contains("MissingMediaNews.report(in: note, projectId: project.id)") && screen.contains("session.adoptMissingMedia(report)"))
        #expect(screen.contains("withMissingMedia(from: session.missingMedia)"))
        #expect(session.contains("MissingMediaIndex(report, server: api.baseURL, replacing: missingMedia)") && session.contains("canvas.missingMedia = next"))
        // One caller of the request, and no clock around it.
        #expect(session.components(separatedBy: "api.projectMissingMedia(").count == 2)
        let refresh = try #require(session.range(of: "func refreshMissingMedia")).lowerBound
        let body = session[refresh...].prefix(600)
        #expect(!body.contains("sleep") && !body.contains("Timer"))
        // The timeline's and the lists' thumbnails read the session's index.
        #expect(try source("Timeline/TimelineScreen.swift").contains("ShotThumbnail(shot: entry.shot, missing: session.missingMedia"))
    }
}
