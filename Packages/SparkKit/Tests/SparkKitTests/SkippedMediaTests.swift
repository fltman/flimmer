import Foundation
import Testing
@testable import SparkKit

/// Media the server left out of an export are said in the export's result.
///
/// The server leaves out every stored media file that is not the user's own on it, counts them
/// and never reads them (`X-Flimmer-Skipped-Media` on a timeline file, a Final Cut package and
/// a storyboard PDF; `skippedMedia` in a render's, a batch export's and a project package's
/// answer). The app read none of it, so an export with files missing looked whole. The server
/// says how many and not which, and the app says exactly that.
@Suite struct SkippedMediaTests {
    @Test func theCountIsReadFromTheHeader() {
        #expect(SkippedMedia.header == "X-Flimmer-Skipped-Media")
        #expect(SkippedMedia.count(header: "3") == 3 && SkippedMedia.count(header: " 12 ") == 12)
        for value in [nil, "", "0", "-2", "x", "1.5"] as [String?] { #expect(SkippedMedia.count(header: value) == 0, "\(String(describing: value))") }
        let response = HTTPURLResponse(url: URL(string: "http://x")!, statusCode: 200, httpVersion: nil, headerFields: ["x-flimmer-skipped-media": "4"])
        #expect(SkippedMedia.count(in: response) == 4, "a header's name has no case")
        #expect(SkippedMedia.count(in: nil) == 0)
    }

    /// What the result says: how many, why, and that the server does not say which; nothing for none.
    @Test func theNotesSayHowManyWhyAndThatTheServerDoesNotSayWhich() {
        #expect(SkippedMedia.filesNote(0) == nil && SkippedMedia.picturesNote(0) == nil)
        let sv = Localization.$override.withValue(.swedish) { (SkippedMedia.filesNote(1), SkippedMedia.filesNote(3), SkippedMedia.picturesNote(2)) }
        #expect(sv.0?.hasPrefix("1 mediafil är inte med: den är inte en av dina filer på servern") == true)
        #expect(sv.1?.hasPrefix("3 mediafiler är inte med: de är inte dina filer på servern") == true)
        #expect(sv.1?.hasSuffix("Servern säger hur många, inte vilka.") == true)
        #expect(sv.2?.hasPrefix("2 shots bilder är inte med") == true && sv.2?.contains("PDF:en") == true)
        let en = Localization.$override.withValue(.english) { (SkippedMedia.filesNote(1), SkippedMedia.filesNote(3), SkippedMedia.picturesNote(1)) }
        #expect(en.0?.hasPrefix("1 media file was left out: it is not one of your files on the server") == true)
        #expect(en.1?.hasPrefix("3 media files were left out") == true && en.1?.hasSuffix("The server says how many, not which.") == true)
        #expect(en.2 == "1 shot’s picture was left out: it is not one of your files on the server, and its frame in the PDF says so.")
    }

    private static func api(_ host: String, skipped: String?, body: String = "file") -> APIClient {
        StubProtocol.setHeaders(skipped.map { [SkippedMedia.header: $0] } ?? [:], host: host)
        return PackageExportTests.api(host) { _ in (200, body) }
    }

    /// The three answers that carry it in a header: a timeline file, a storyboard PDF and a Final Cut package.
    @Test func theExportsThatAnswerWithAFileCarryTheCount() async throws {
        let file = try await Self.api("skipped-file", skipped: "2", body: "<fcpxml/>").exportTimeline(.fcpxml, projectId: "p", sceneIds: nil)
        #expect(file == TimelineFileExport(data: Data("<fcpxml/>".utf8), skippedMedia: 2))
        let whole = try await Self.api("skipped-none", skipped: nil).exportTimeline(.edl, projectId: "p", sceneIds: nil)
        #expect(whole.skippedMedia == 0)
        let pdf = try await Self.api("skipped-pdf", skipped: "1", body: "%PDF").storyboardPDF(projectId: "p", title: nil, includeDialogue: true,
                                                                                          includeShotDetails: true, columns: 2, sceneIds: nil)
        #expect(pdf == StoryboardPDFExport(data: Data("%PDF".utf8), skippedPictures: 1))
        let dir = TestTemp.root.appendingPathComponent("flimmer-skipped-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let skipped = try await Self.api("skipped-package", skipped: "5", body: "PK")
            .exportFinalCutPackage(projectId: "p", sceneIds: nil, to: dir.appendingPathComponent("p.zip")) { _, _ in }
        #expect(skipped == 5)
    }

    /// The three that carry it in their answer: a render, a batch export (only the files made) and a project package.
    @Test func theAnswersCarryTheCount() throws {
        let render = try JSONDecoder().decode(RenderStarted.self, from: Data(#"{"status":"rendering","skippedShots":[],"skippedMedia":3}"#.utf8))
        #expect(render.skippedMedia == 3)
        #expect(try JSONDecoder().decode(RenderStarted.self, from: Data(#"{"status":"rendering"}"#.utf8)).skippedMedia == nil)
        let batch = try JSONDecoder().decode(BatchExportResult.self, from: Data(#"""
        {"projectId":"p","presetId":"x","presetName":"X","totalScenes":3,"succeeded":2,"exports":[
          {"sceneId":"a","format":"csv","fileName":"a.csv","url":"/uploads/exports/p/a.csv","status":"success","skippedMedia":2},
          {"sceneId":"b","format":"csv","fileName":"b.csv","url":"/uploads/exports/p/b.csv","status":"success"},
          {"sceneId":"c","format":"csv","fileName":"c.csv","status":"error","error":"x","skippedMedia":9}]}
        """#.utf8))
        #expect(batch.skippedMedia == 2, "only the files that were made")
        let job = try JSONDecoder().decode(ProjectPackageJob.self, from: Data(#"""
        {"id":"j","kind":"export","status":"done","progress":100,"result":{"fileName":"p.flimmerproject","size":10,"skippedMedia":4}}
        """#.utf8))
        #expect(job.result?.skippedMedia == 4)
    }

    /// Every export's result in the app says it (the app has no unit-test target: its sources).
    @Test func everyExportsResultSaysIt() throws {
        let timeline = try LanguageBoundaryTests.appSource("Timeline/TimelineScreen.swift")
        #expect(timeline.contains("let skipped = SkippedMedia.filesNote(exported.skippedMedia)"))
        #expect(timeline.contains("let note = [format.mediaNote(local: app.isLocal), skipped].compactMap { $0 }"))
        #expect(timeline.contains("if let skipped { showNotice(skipped, kind: .warning) }"))
        let pdf = try LanguageBoundaryTests.appSource("Creative/TeamChatPanel.swift")
        #expect(pdf.contains("skipped = SkippedMedia.picturesNote(pdf.skippedPictures)") && pdf.contains("StatusLabel(.warning, skipped)"))
        let package = try LanguageBoundaryTests.appSource("Timeline/PackageExportJob.swift")
        #expect(package.contains("self?.skippedMedia = skipped") && package.contains("SkippedMedia.filesNote(job.skippedMedia)"))
        let render = try LanguageBoundaryTests.appSource("Timeline/TimelineRenderSheet.swift")
        #expect(render.contains("skippedMedia = max(0, started.skippedMedia ?? 0)") && render.contains("SkippedMedia.filesNote(job.skippedMedia)"))
        let batch = try LanguageBoundaryTests.appSource("ProductionTools/ExportPresetsSheet.swift")
        #expect(batch.contains("SkippedMedia.filesNote(result.skippedMedia)"))
        let project = try LanguageBoundaryTests.appSource("Projects/ProjectPackageViews.swift")
        #expect(project.contains("SkippedMedia.filesNote(transfer.skippedMedia)"))
    }
}
