import Foundation
import Testing
@testable import SparkKit

/// Media the server no longer has (Models/MissingMedia.swift): the app's model for each state.
/// The JSON here is the server's own shapes (routes/missing-media.ts, `flagMissing`).
@MainActor
@Suite struct MissingMediaTests {
    static func decode<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T {
        try APIClient.decoder.decode(T.self, from: Data(json.utf8))
    }

    static func asset(_ extra: String = "", thumbnail: String? = "/uploads/thumbs/a.webp") throws -> Asset {
        let thumb = thumbnail.map { #""\#($0)""# } ?? "null"
        return try decode(#"{"id":"plain","type":"image","url":"/uploads/user/a.png","thumbnailUrl":\#(thumb),"filename":"a.png"\#(extra)}"#)
    }

    // MARK: What an asset answer says

    @Test func anOlderServerSaysNothingAndNothingIsMarked() throws {
        let asset = try Self.asset()
        #expect(asset.fileMissing == nil && asset.availability == nil)
        #expect(try Self.asset(#","fileMissing":false"#).availability == nil)
        // A project of an older server has no count, and no mark.
        let project: Project = try Self.decode(#"{"id":"p","workspaceId":"w","name":"P","createdById":"u","createdAt":"2026-11-16T10:00:00.000Z","updatedAt":"2026-11-16T10:00:00.000Z"}"#)
        #expect(project.missingMediaCount == nil && MissingMediaText.mark(project.missingMediaCount) == nil)
    }

    @Test(.swedish) func theOriginalMissingWithItsThumbnailLeftShowsTheThumbnailMarked() throws {
        let state = try #require(try Self.asset(#","fileMissing":true"#).availability)
        #expect(state == .originalMissing(thumbnail: "/uploads/thumbs/a.webp"))
        #expect(state.mark == "Originalet finns inte kvar" && state.thumbnail == "/uploads/thumbs/a.webp")
        #expect(state.spoken == "originalet finns inte kvar på servern, miniatyren visas")
        #expect(state.message(isVideo: true) == "Originalet finns inte kvar på servern, så filmen kan inte spelas. Det som visas är miniatyren. Filen går inte att hämta tillbaka. Generera den igen eller byt ut filen.")
        #expect(state.message(isVideo: false).hasPrefix("Originalet finns inte kvar på servern. Det som visas är miniatyren."))
    }

    @Test(.swedish) func aMissingSoundSaysTheSameAsAMissingFilmThatItCannotBePlayed() {
        let gone = MediaAvailability.missing, thumb = MediaAvailability.originalMissing(thumbnail: "/uploads/thumbs/a.webp")
        #expect(gone.message(for: .sound) == "Filen finns inte kvar på servern, så ljudet kan inte spelas. Filen går inte att hämta tillbaka. Generera den igen eller byt ut filen.")
        // Word for word the film's message, but for the one word.
        #expect(gone.message(for: .sound) == gone.message(for: .film).replacingOccurrences(of: "filmen", with: "ljudet"))
        #expect(gone.message(for: .film) == gone.message(isVideo: true) && gone.message(for: .picture) == gone.message(isVideo: false))
        // A sound has no thumbnail on screen: nothing is said about one.
        #expect(thumb.message(for: .sound) == "Originalet finns inte kvar på servern, så ljudet kan inte spelas. Filen går inte att hämta tillbaka. Generera den igen eller byt ut filen.")
        #expect(thumb.message(for: .film).contains("Det som visas är miniatyren."))
        // The canvas knows a sound node whose file is gone (by the node's id in the project's report).
        let canvas = CanvasModel()
        let node = CanvasNode(id: "n-sound", type: .audio, x: 0, y: 0, width: 200, height: 60, data: ["url": "/uploads/audio/tone.mp3", "audioTrackId": "t1"])
        #expect(canvas.mediaAvailability(of: node) == nil)
        canvas.missingMedia = MissingMediaIndex(ProjectMissingMedia(projectId: "p1", canvasFiles: [
            MissingCanvasFile(nodeId: "n-sound", kind: "audio", url: "/uploads/audio/tone.mp3")]), server: nil)
        #expect(canvas.mediaAvailability(of: node) == .missing)
        #expect(canvas.mediaAvailability(of: node)?.message(for: .sound).contains("så ljudet kan inte spelas") == true)
    }

    @Test(.swedish) func aSoundThatDoesNotComeSaysTheFileIsGoneOnlyWhenTheServerSaysSo() {
        let gone = "Filen finns inte kvar på servern, så ljudet kan inte spelas. Filen går inte att hämta tillbaka. Generera den igen eller byt ut filen."
        #expect(SoundPlaybackFailure.message(httpStatus: 404, reason: "The operation could not be completed") == gone)
        #expect(SoundPlaybackFailure.message(httpStatus: nil, fileExists: false, reason: nil) == gone)
        // Anything else is not known to be a missing file: the player's own reason, or none.
        #expect(SoundPlaybackFailure.message(httpStatus: 500, reason: " Servern svarade inte. ") == "Ljudet kunde inte spelas: Servern svarade inte.")
        #expect(SoundPlaybackFailure.message(httpStatus: 200, fileExists: true, reason: nil) == "Ljudet kunde inte spelas.")
        #expect(SoundPlaybackFailure.message(httpStatus: nil, reason: "") == "Ljudet kunde inte spelas.")
    }

    @Test(.swedish) func whenNothingIsLeftThereIsALabelledPlaceholder() throws {
        // The thumbnail is gone too; there never was one; the "thumbnail" is the original itself.
        for asset in [try Self.asset(#","fileMissing":true,"thumbnailMissing":true"#), try Self.asset(#","fileMissing":true"#, thumbnail: nil),
                      try Self.asset(#","fileMissing":true"#, thumbnail: "/uploads/user/a.png")] {
            let state = try #require(asset.availability)
            #expect(state == .missing && state.thumbnail == nil)
            #expect(state.mark == "Filen finns inte kvar på servern")
            #expect(state.spoken == "filen finns inte kvar på servern")
            #expect(state.message(isVideo: true) == "Filen finns inte kvar på servern, så filmen kan inte spelas. Filen går inte att hämta tillbaka. Generera den igen eller byt ut filen.")
        }
        // The library's rows carry the same fields.
        let row: WorkspaceAsset = try Self.decode(#"{"id":"a1","type":"video","url":"/uploads/generated/f.mp4","thumbnailUrl":"/uploads/thumbs/f.webp","createdAt":"2026-11-16T10:00:00.000Z","fileMissing":true}"#)
        #expect(row.availability == .originalMissing(thumbnail: "/uploads/thumbs/f.webp"))
        let plain: WorkspaceAsset = try Self.decode(#"{"id":"a2","type":"image","url":"/uploads/user/b.png","createdAt":"2026-11-16T10:00:00.000Z"}"#)
        #expect(plain.availability == nil)
    }

    // MARK: The project's report

    nonisolated static let reportJSON = #"""
    {"checkedAt":"2026-11-16T12:00:00.000Z","projectId":"p1","missing":2,"withThumbnail":1,"files":[
      {"assetId":"a1","workspaceId":"w","projectId":"p1","name":"film.mp4","kind":"video","url":"/uploads/generated/film.mp4","thumbnailUrl":"/uploads/thumbs/film.webp","hasThumbnail":true,
       "usedIn":{"canvasNodes":["n1","n2"],"takes":[{"takeId":"t1","shotId":"s1","shotName":"1A","selected":true},{"takeId":"t2","shotId":"s2","shotName":"2B","selected":false}],"timelineClips":[{"clipId":"c1","shotId":"s1","shotName":"1A"}]}},
      {"assetId":"a2","workspaceId":"w","projectId":"p1","name":"bild.png","kind":"image","url":"/uploads/user/bild 2.png","thumbnailUrl":null,"hasThumbnail":false,
       "usedIn":{"canvasNodes":[],"takes":[],"timelineClips":[]}}]}
    """#

    @Test(.swedish) func theReportIsReadAndEveryFileHasALineThatSaysWhereItIsUsed() throws {
        let report: ProjectMissingMedia = try Self.decode(Self.reportJSON)
        #expect(report.missing == 2 && report.files.map(\.assetId) == ["a1", "a2"])
        #expect(report.files[0].availability == .originalMissing(thumbnail: "/uploads/thumbs/film.webp"))
        #expect(report.files[1].availability == .missing)
        #expect(report.files[0].line == "film.mp4: originalet saknas, miniatyren finns kvar. Används: 2 noder på canvasen, 2 takes (1A, 2B), 1 klipp på tidslinjen.")
        #expect(report.files[1].line == "bild.png: filen saknas helt. Används inte i projektet.")
        #expect(MissingMediaText.list(report.files).components(separatedBy: "\n").count == 2)
        #expect(MissingMediaText.headline(2) == "2 filer finns inte kvar på servern" && MissingMediaText.headline(1) == "1 fil finns inte kvar på servern")
        #expect(MissingMediaText.mark(3) == "3 filer saknas" && MissingMediaText.mark(1) == "1 fil saknas" && MissingMediaText.mark(0) == nil)
        #expect(MissingMediaText.spoken(984) == "984 filer finns inte kvar på servern")
        // What the user can do is said, and that nothing can be fetched back.
        #expect(MissingMediaText.explanation.contains("Filen går inte att hämta tillbaka. Generera den igen eller byt ut filen."))
        let project: Project = try Self.decode(#"{"id":"p","workspaceId":"w","name":"P","createdById":"u","createdAt":"2026-11-16T10:00:00.000Z","updatedAt":"2026-11-16T10:00:00.000Z","missingMediaCount":984}"#)
        #expect(MissingMediaText.mark(project.missingMediaCount) == "984 filer saknas")
    }

    @Test func aNodeAnAssetAndAnAddressAreFoundInAnyFormOfAnOwnAddress() throws {
        let server = try #require(URL(string: "https://flimmer.example"))
        let index = MissingMediaIndex(try Self.decode(Self.reportJSON), server: server)
        #expect(!index.isEmpty && index.count == 2)
        let gone = MediaAvailability.originalMissing(thumbnail: "/uploads/thumbs/film.webp")
        // By the node's id (the server found the node), by its asset, by its address.
        #expect(index.availability(nodeId: "n1", url: nil) == gone)
        #expect(index.availability(nodeId: "other", assetId: "a1", url: nil) == gone)
        for address in ["/uploads/generated/film.mp4", "/uploads/generated/film.mp4?v=3", "http://localhost:3001/uploads/generated/film.mp4",
                        "http://127.0.0.1:4747/uploads/generated/film.mp4#t=1", "https://flimmer.example/uploads/generated/film.mp4"] {
            #expect(index.availability(nodeId: "other", url: address) == gone, "\(address)")
        }
        #expect(index.availability(nodeId: "x", url: "/uploads/user/bild%202.png") == .missing)
        // Not the server's file, or a file that is there: nothing.
        for address in ["https://v3b.fal.media/uploads/generated/film.mp4", "/uploads/generated/other.mp4", "http://evil.example/uploads/generated/film.mp4", ""] {
            #expect(index.availability(nodeId: "other", url: address) == nil, "\(address)")
        }
        // An asset: what its own answer says first, else the report.
        #expect(index.availability(of: try Self.asset()) == nil)
        #expect(index.availability(of: try Self.asset(#","fileMissing":true,"thumbnailMissing":true"#)) == .missing)
        let reported: Asset = try Self.decode(#"{"id":"a1","type":"video","url":"/uploads/generated/film.mp4"}"#)
        #expect(index.availability(of: reported) == gone)
        #expect(index.availability(of: nil) == nil)
        // No report (an older server): nothing is marked, whatever is asked.
        let none = MissingMediaIndex(nil, server: server)
        #expect(none.isEmpty && none.availability(nodeId: "n1", assetId: "a1", url: "/uploads/generated/film.mp4") == nil)
        #expect(MissingMediaIndex() == MissingMediaIndex(nil, server: nil))
    }

    @Test func theCanvasMarksANodeWhoseFileIsGone() throws {
        let canvas = CanvasModel(nodes: [
            CanvasNode(id: "n1", type: .video, x: 0, y: 0, width: 300, height: 200, data: ["url": .string("/uploads/generated/film.mp4")]),
            CanvasNode(id: "ok", type: .image, x: 0, y: 0, width: 300, height: 200, data: ["url": .string("/uploads/user/here.png")]),
            CanvasNode(id: "note", type: .stickyNote, x: 0, y: 0, width: 300, height: 200, data: ["text": .string("/uploads/generated/film.mp4")]),
        ])
        // Before the report is read (and against an older server): nothing.
        #expect(canvas.nodesByID.values.allSatisfy { canvas.mediaAvailability(of: $0) == nil })
        canvas.missingMedia = MissingMediaIndex(try Self.decode(Self.reportJSON), server: URL(string: "http://localhost:3001"))
        #expect(canvas.mediaAvailability(of: try #require(canvas.nodesByID["n1"])) == .originalMissing(thumbnail: "/uploads/thumbs/film.webp"))
        #expect(canvas.mediaAvailability(of: try #require(canvas.nodesByID["ok"])) == nil)
        #expect(canvas.mediaAvailability(of: try #require(canvas.nodesByID["note"])) == nil, "only nodes that show a file")
    }

    // MARK: A render or an export says which shots before it starts

    @Test(.swedish) func aRenderOrExportNamesTheShotsItCannotShow() throws {
        func shot(_ id: String, _ name: String, takes: String) throws -> Shot {
            try Self.decode(#"{"id":"\#(id)","sceneId":"sc","name":"\#(name)","status":"draft","sortOrder":0,"takes":[\#(takes)]}"#)
        }
        func take(_ id: String, asset: String, selected: Bool, missing: Bool = false) -> String {
            #"{"id":"\#(id)","shotId":"s","assetId":"\#(asset)","version":1,"isSelected":\#(selected),"asset":{"id":"\#(asset)","type":"video","url":"/uploads/generated/\#(asset).mp4"\#(missing ? #","fileMissing":true"# : "")}}"#
        }
        let shots = [
            try shot("s1", "1A", takes: take("t1", asset: "a1", selected: true)),                       // in the report
            try shot("s2", "2B", takes: take("t2", asset: "fine", selected: true) + "," + take("t3", asset: "a1", selected: false)),   // the missing take is not the shown one
            try shot("s3", "3C", takes: take("t4", asset: "x9", selected: true, missing: true)),        // its own answer says so
            try shot("s4", "4D", takes: ""),
        ]
        let index = MissingMediaIndex(try Self.decode(Self.reportJSON), server: nil)
        #expect(index.affectedShots(shots).map(\.name) == ["1A", "3C"])
        // Without a report the takes' own answers still count; with neither, nothing.
        #expect(MissingMediaIndex().affectedShots(shots).map(\.name) == ["3C"])
        #expect(MissingMediaIndex().affectedShots([shots[1], shots[3]]).isEmpty)

        #expect(MissingMediaText.exportWarning([]) == nil)
        #expect(MissingMediaText.exportWarning(["1A"]) == "Shot 1A använder en fil som inte finns kvar på servern. Den blir svart eller saknas i resultatet. Filen går inte att hämta tillbaka. Generera den igen eller byt ut filen.")
        #expect(MissingMediaText.exportWarning(["1A", "3C"])?.hasPrefix("2 shots använder filer som inte finns kvar på servern: 1A, 3C. ") == true)
        let many = try #require(MissingMediaText.exportWarning((1...20).map { "S\($0)" }))
        #expect(many.contains("S12 och 8 till") && !many.contains("S13"))
    }

    // MARK: The request

    @Test func theProjectsReportIsAskedOnceAndAnOlderServerLeavesEverythingAsItWas() async throws {
        nonisolated(unsafe) var asked: [String] = []
        let lock = NSLock()
        StubProtocol.setHandler({ request in
            lock.withLock { asked.append(request.url?.path ?? "") }
            return request.url?.path == "/api/projects/p1/media/missing" ? (200, #"{"data":\#(Self.reportJSON)}"#) : (404, #"{"error":"Not found"}"#)
        }, host: "missing-media.test")
        let api = APIClient(baseURL: URL(string: "http://missing-media.test")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let report = try #require(try await api.projectMissingMedia("p1"))
        #expect(report.files.count == 2)
        // A server from before the check answers 404: no report, no error, nothing marked.
        #expect(try await api.projectMissingMedia("older") == nil)
        #expect(lock.withLock { asked } == ["/api/projects/p1/media/missing", "/api/projects/older/media/missing"])
    }

    /// The app's views use the model's words and never ask for a file that is gone (the source
    /// is read: the app target has no unit tests).
    @Test @concurrent nonisolated func theAppShowsTheMarkWhereverAFileIsShown() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent("App/Sources/\(path)"), encoding: .utf8) }
        guard let layers = source("Canvas/CanvasLayers.swift"), let access = source("Canvas/CanvasAccessibility.swift"), let lightbox = source("Canvas/Lightbox.swift"),
              let shots = source("Shots/ShotViews.swift"), let library = source("Workspace/WorkspaceAssetsView.swift"), let timeline = source("Timeline/TimelineScreen.swift"),
              let render = source("Timeline/TimelineRenderSheet.swift"), let export = source("Projects/ProjectSession.swift"), let browser = source("Projects/ProjectBrowserView.swift"),
              let views = source("Support/MissingMediaViews.swift") else { return }   // the package on its own
        // Canvas node: the mark on the layer, no request for a file that is gone, and VoiceOver says it.
        #expect(layers.contains("showMissing(missing, in: node, zoom: zoom)") && layers.contains("if missing == .missing { loadingURL = nil; return }"))
        #expect(layers.contains("missing?.thumbnail ?? node.thumbnailUrl ?? node.url"))
        #expect(access.contains("if let gone = model.mediaAvailability(of: node) { element.setAccessibilityLabel("))
        // Lightbox and timeline preview: the words instead of a player.
        #expect(lightbox.contains("if let node, let gone = canvas.mediaAvailability(of: node)") && lightbox.contains("MissingMediaPlaceholder("))
        #expect(timeline.contains("session.missingMedia.availability(of: $0)") && timeline.contains("MissingMediaPlaceholder("))
        // Take strip, shot list, board and timeline clip (one thumbnail view), and the library.
        #expect(shots.contains(".missingMediaMark(gone == .missing ? nil : gone, compact:") && shots.contains("MissingMediaTile(form: markForms?.gone)"))
        #expect(library.contains("LibraryThumbnail(availability: asset.availability"))
        // Render and export: before they start.
        #expect(render.contains("MissingMediaText.exportWarning(session.shotsWithMissingMedia(inScenes: sceneIds))"))
        #expect(export.contains("warning: MissingMediaText.exportWarning(shotsWithMissingMedia(inScenes: exported))"))
        // Project browser: the mark with the count opens the list, which is selectable text.
        #expect(browser.contains("MissingMediaText.mark(project.missingMediaCount)") && browser.contains("MissingMediaSheet(api: session.api"))
        #expect(views.contains("MissingMediaRowView(row: row") && views.contains(".textSelection(.enabled)") && views.contains("MissingMediaText.explanation"))
    }
}
