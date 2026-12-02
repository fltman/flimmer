import Foundation
import Testing
@testable import SparkKit

/// What the look pass of 16 November 2026 found about missing media: a film node with no asset
/// showed a grey box; the list's rows could not be told apart; the mark was cut at a small zoom.
@MainActor
@Suite struct MissingMediaRowsTests {
    static let utc = TimeZone(identifier: "UTC")!
    /// The server's shape (routes/missing-media.ts) with `canvasFiles` and the fields that tell files apart.
    nonisolated static let reportJSON = #"""
    {"checkedAt":"2026-11-16T12:00:00.000Z","projectId":"p1","missing":4,"withThumbnail":1,"files":[
      {"assetId":"a1","name":"Image","kind":"image","url":"/uploads/generated/a1.png","thumbnailUrl":"/uploads/thumbs/a1.webp","hasThumbnail":true,"state":"thumbnailOnly",
       "createdAt":"2026-11-03T09:10:00.000Z","prompt":"A lighthouse at dusk, seen from the sea in heavy weather with gulls",
       "usedIn":{"canvasNodes":["n1"],"nodes":[{"nodeId":"n1","label":null,"prompt":null,"sceneId":null,"sceneName":null}],
                 "takes":[{"takeId":"t1","shotId":"s1","shotName":"Shot 4B","selected":true,"sceneId":"sc2","sceneName":"Scen 2"}],
                 "timelineClips":[{"clipId":"c1","shotId":"s1","shotName":"Shot 4B","sceneId":"sc2","sceneName":"Scen 2"}]}},
      {"assetId":"a2","name":"Image","kind":"image","url":"/uploads/generated/a2.png","thumbnailUrl":null,"hasThumbnail":false,"state":"gone",
       "createdAt":"2026-10-28T23:30:00.000Z","prompt":null,
       "usedIn":{"canvasNodes":[],"nodes":[],"takes":[{"takeId":"t2","shotId":"s2","shotName":"Shot 1A","selected":false,"sceneId":"sc10","sceneName":"Scen 10"}],"timelineClips":[]}},
      {"assetId":"a3","name":"Fyren i storm.png","kind":"image","url":"/uploads/user/x.png","thumbnailUrl":null,"hasThumbnail":false,"state":"gone","createdAt":null,"prompt":"ignored",
       "usedIn":{"canvasNodes":["n7","n8"],"nodes":[],"takes":[],"timelineClips":[]}},
      {"assetId":"a4","name":"de268e9c-4da1-4fb8-b7b0-c8a5427d7ff6_render_f5f8136c.mp4","kind":"video","url":"/uploads/renders/r.mp4","thumbnailUrl":null,"hasThumbnail":false,
       "usedIn":{"canvasNodes":[],"takes":[],"timelineClips":[]}}],
     "canvasFiles":[
      {"nodeId":"film","kind":"video","name":"tv show intro","prompt":null,"url":"/uploads/generated/video-4be1fada.mp4","thumbnailUrl":null,"hasThumbnail":false,"state":"gone","sceneId":null,"sceneName":null,"createdAt":"2026-09-01T10:00:00.000Z"},
      {"nodeId":"film-thumb","kind":"video","name":null,"prompt":"Opening titles","url":"/uploads/generated/video-9.mp4","thumbnailUrl":"/uploads/thumbs/video-9.webp","hasThumbnail":true,"state":"thumbnailOnly","sceneId":null,"sceneName":null,"createdAt":null},
      {"nodeId":"sound","kind":"audio","name":"tone.mp3","prompt":null,"url":"/uploads/audio/tone.mp3","thumbnailUrl":null,"hasThumbnail":false,"state":"gone","sceneId":"sc2","sceneName":"Scen 2","createdAt":null},
      {"nodeId":"model","kind":"model","name":null,"prompt":null,"url":"/uploads/models/chair.glb","thumbnailUrl":null,"hasThumbnail":false,"state":"gone","sceneId":null,"sceneName":null,"createdAt":null}]}
    """#
    nonisolated static func report() throws -> ProjectMissingMedia { try APIClient.decoder.decode(ProjectMissingMedia.self, from: Data(reportJSON.utf8)) }

    // MARK: A1. Every node that shows a file

    static func node(_ id: String, _ type: CanvasNode.Kind, _ url: String, thumbnail: String? = nil) -> CanvasNode {
        var data: [String: JSONValue] = ["url": .string(url)]
        if let thumbnail { data["thumbnailUrl"] = .string(thumbnail) }
        return CanvasNode(id: id, type: type, x: 0, y: 0, width: 300, height: 200, data: data)
    }

    @Test func aFilmNodeWithNoAssetIsMarkedInEveryAddressFormWithAndWithoutAThumbnail() throws {
        let canvas = CanvasModel(nodes: [
            // The node the server found (by id), stored as a video and as the web client's `image` node.
            Self.node("film", .video, "/uploads/generated/video-4be1fada.mp4"),
            Self.node("film-thumb", .image, "http://localhost:3001/uploads/generated/video-9.mp4", thumbnail: "/uploads/thumbs/video-9.webp"),
            // Copies of the same files under other ids, relative and old absolute, with a query.
            Self.node("copy-absolute", .image, "http://localhost:3001/uploads/generated/video-4be1fada.mp4?v=2"),
            Self.node("copy-relative", .video, "/uploads/generated/video-9.mp4"),
            Self.node("sound", .audio, "/uploads/audio/tone.mp3"),
            Self.node("model", .image, "/uploads/models/chair.glb"),
            Self.node("here", .video, "/uploads/generated/here.mp4"),
            Self.node("elsewhere", .video, "https://cdn.example/uploads/generated/video-9.mp4"),
        ])
        #expect(canvas.nodesByID.values.allSatisfy { canvas.mediaAvailability(of: $0) == nil }, "nothing before the report")
        canvas.missingMedia = MissingMediaIndex(try Self.report(), server: URL(string: "http://localhost:3001"))
        func state(_ id: String) throws -> MediaAvailability? { canvas.mediaAvailability(of: try #require(canvas.nodesByID[id])) }
        #expect(try state("film") == .missing)
        #expect(try state("copy-absolute") == .missing)
        #expect(try state("film-thumb") == .originalMissing(thumbnail: "/uploads/thumbs/video-9.webp"))
        #expect(try state("copy-relative") == .originalMissing(thumbnail: "/uploads/thumbs/video-9.webp"))
        #expect(try state("sound") == .missing, "a sound says so too")
        #expect(try state("model") == .missing, "and a 3D model")
        #expect(try state("here") == nil)
        #expect(try state("elsewhere") == nil, "another host's file is not the server's")
        // The count is every missing file, and an index of canvas files alone is not empty.
        #expect(canvas.missingMedia.count == 8)
        let only = MissingMediaIndex(ProjectMissingMedia(projectId: "p", files: [], canvasFiles: try Self.report().canvasFiles), server: nil)
        #expect(!only.isEmpty && only.availability(nodeId: "film", url: nil) == .missing)
        // An older server sends no `canvasFiles`: read as before.
        let old: ProjectMissingMedia = try APIClient.decoder.decode(ProjectMissingMedia.self, from: Data(MissingMediaTests.reportJSON.utf8))
        #expect(old.canvasFiles == nil && old.total == 2)
    }

    // MARK: A2. Rows that can be told apart

    @Test func aGenericNameIsNotShownAsTheFilesName() {
        for name in ["Image", "image.png", "Video", "video-4be1fada-1111-4222-8333-444455556666.mp4", "de268e9c-4da1-4fb8-b7b0-c8a5427d7ff6_render_f5f8136c.mp4",
                     "", "  ", "untitled", "IMG_1234".lowercased().replacingOccurrences(of: "_", with: "-"), "1699999999999.png", "Image 3", "generated_12.webp", "0123456789abcdef0123.png"] {
            #expect(MissingMediaRows.isGeneric(name), "\(name)")
        }
        #expect(MissingMediaRows.isGeneric(nil))
        for name in ["Fyren i storm.png", "tv show intro", "tone.mp3", "Scen 4 – köket", "storyboard v2.pdf"] { #expect(!MissingMediaRows.isGeneric(name), "\(name)") }
    }

    @Test(.swedish) func everyRowSaysWhatTellsTheFileApartAndTheRowsAreGroupedByWhereTheyAreUsed() throws {
        let groups = MissingMediaRows.groups(try Self.report(), timeZone: Self.utc)
        // Scenes in name order (2 before 10), then the canvas, then what is not used.
        #expect(groups.map(\.title) == ["Scen 2", "Scen 10", L("missingRows.group.canvas"), L("missingRows.unused")])
        func row(_ id: String) throws -> MissingMediaRow { try #require(groups.flatMap(\.rows).first { $0.id == id }) }

        // "Image" is not a name: the start of the prompt, the kind and the day, the right state.
        let a1 = try row("asset:a1")
        #expect(a1.title == "”A lighthouse at dusk, seen from the sea in…”")
        #expect(a1.kindAndDate == "\(L("missingRows.kind.image")), 3 nov. 2026")
        #expect(a1.state == L("missingRows.state.thumbnailOnly") && a1.thumbnail == "/uploads/thumbs/a1.webp")
        #expect(a1.usedText == L("missingRows.used", ["Shot 4B", L("missingRows.used.timeline"), L("missingRows.used.canvas", count: 1)].joined(separator: ", ")))
        // No prompt either: the kind and the day.
        let a2 = try row("asset:a2")
        #expect(a2.title == L("missingRows.title.dated", L("missingRows.kind.image"), "28 okt. 2026") && a2.state == L("missingRows.state.gone") && a2.thumbnail == nil)
        #expect(a2.usedText == L("missingRows.used", "Shot 1A"))
        // A real name is the title, whatever the prompt.
        let a3 = try row("asset:a3")
        #expect(a3.title == "Fyren i storm.png" && a3.kindAndDate == L("missingRows.kind.image") && a3.usedText == L("missingRows.used", L("missingRows.used.canvas", count: 2)))
        // An identifier as a file name, no prompt, no date.
        #expect(try row("asset:a4").title == L("missingRows.title.unnamed", L("missingRows.kind.film")) && (try row("asset:a4").usedText) == L("missingRows.unused"))
        // Canvas files: the node's label, the prompt, the file's name, the kind.
        #expect(try row("node:film").title == "tv show intro" && (try row("node:film").kindAndDate) == "\(L("missingRows.kind.film")), 1 sep. 2026")
        #expect(try row("node:film-thumb").title == "”Opening titles”" && (try row("node:film-thumb").state) == L("missingRows.state.thumbnailOnly"))
        #expect(try row("node:sound").title == "tone.mp3" && (try row("node:sound").kindAndDate) == L("missingRows.kind.sound"))
        #expect(try row("node:model").title == L("missingRows.title.unnamed", L("missingRows.kind.model")))
        #expect(try row("node:film").isVideo && !(try row("node:sound").isVideo) && !a1.isVideo)
        #expect(groups[0].rows.map(\.id).sorted() == ["asset:a1", "node:sound"])

        // No two rows of this list read the same, and none is the old "Image: …".
        let lines = groups.flatMap(\.rows).map(\.line)
        #expect(Set(lines).count == lines.count && lines.allSatisfy { !$0.hasPrefix("Image") })
        #expect(a1.line == "\(a1.title). \(a1.kindAndDate). \(a1.state). \(a1.usedText).")
        let text = MissingMediaRows.text(groups)
        #expect(text.hasPrefix("Scen 2\n  ") && text.contains("\n\n\(L("missingRows.group.canvas"))\n  "))
    }

    @Test func theRowsStateFollowsTheServersAnswerNotTheName() throws {
        // 181 of 213 in the owner's project had a thumbnail left: a row says so exactly when the server does.
        var files: [MissingMediaFile] = []
        for i in 0..<213 {
            files.append(MissingMediaFile(assetId: "a\(i)", name: "Image", kind: "image", url: "/uploads/generated/\(i).png",
                                          thumbnailUrl: i < 181 ? "/uploads/thumbs/\(i).webp" : nil, hasThumbnail: i < 181))
        }
        let rows = MissingMediaRows.groups(ProjectMissingMedia(projectId: "p", files: files), timeZone: Self.utc).flatMap(\.rows)
        #expect(rows.count == 213)
        #expect(rows.filter { $0.state == L("missingRows.state.thumbnailOnly") }.count == 181)
        #expect(rows.filter { $0.state == L("missingRows.state.gone") && $0.thumbnail == nil }.count == 32)
    }

    @Test(.swedish) func theExplanationDoesNotBreakBetweenTheQuotationMarkAndTheWord() {
        #expect(MissingMediaText.explanation.contains("märkt ”\u{2060}Originalet finns inte kvar\u{2060}”."))
    }

    // MARK: A3. The mark at any zoom

    @Test(.swedish) func atASmallZoomTheMarkIsTheSignAloneNeverACutSentence() {
        let strip = MediaAvailability.originalGone      // one line along a thumbnail's bottom edge
        func choose(_ width: Double, _ height: Double, _ zoom: Double, wraps: Bool = false, mark: String = strip) -> MissingMarkLayout {
            MissingMarkLayout.choose(mark: mark, nodeSize: CGSize(width: width, height: height), zoom: zoom, wraps: wraps)
        }
        // The look pass: a 512-wide thumbnail at 29 % is 148 pt on screen; the words need about 176.
        #expect(choose(512, 288, 0.29).form == .symbol)
        #expect(choose(512, 288, 1).form == .text && choose(512, 288, 1).lines == 1)
        // The threshold is the node's width ON SCREEN, whatever the zoom that gives it.
        let threshold = MissingMarkLayout.widthOnScreenForText(mark: strip)
        for zoom in [0.1, 0.29, 0.5, 1, 2, 4] {
            #expect(choose((threshold + 30) / zoom, 400 / zoom, zoom).form == .text, "wide enough at \(zoom)")
            #expect(choose((threshold - 30) / zoom, 400 / zoom, zoom).form == .symbol, "too narrow at \(zoom)")
        }
        // Words that are shown always fit: their estimated width within the node, their size readable on screen.
        for width in stride(from: 20.0, through: 1200, by: 37) {
            for zoom in [0.05, 0.2, 0.29, 0.6, 1, 3] {
                for (mark, wraps) in [(strip, false), (MediaAvailability.fileGone, true)] {
                    let layout = choose(width, width * 0.6, zoom, wraps: wraps, mark: mark)
                    if layout.form == .text {
                        #expect(Double(mark.count + 2) * layout.fontSize * 0.6 <= (width - 8) * Double(layout.lines))
                        #expect(layout.fontSize * zoom >= MissingMarkLayout.minimumOnScreen - 0.01)
                        #expect(Double(layout.lines) * layout.fontSize * 1.7 <= width * 0.6)
                        #expect(layout.lines <= (wraps ? 3 : 1))
                    } else {
                        #expect(layout.fontSize <= max(width * 0.6 * 0.8 + 0.5, 1) && layout.lines == 1)
                    }
                }
            }
        }
        // The placeholder's text may wrap to three lines; a tiny node gets the sign.
        #expect(choose(200, 200, 1, wraps: true, mark: MediaAvailability.fileGone).form == .text)
        #expect(choose(200, 200, 1, wraps: true, mark: MediaAvailability.fileGone).lines > 1)
        #expect(choose(60, 40, 1, wraps: true, mark: MediaAvailability.fileGone).form == .symbol)
        #expect(choose(0, 0, 1).form == .symbol)
    }

    /// The app's side, read from the source (the app target has no unit tests).
    @Test @concurrent nonisolated func theAppDrawsTheMarkByTheLayoutAndShowsTheRows() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent("App/Sources/\(path)"), encoding: .utf8) }
        guard let layers = source("Canvas/CanvasLayers.swift"), let access = source("Canvas/CanvasAccessibility.swift"), let view = source("Canvas/CanvasNSView.swift"),
              let views = source("Support/MissingMediaViews.swift") else { return }   // the package on its own
        #expect(layers.contains("MissingMarkLayout.choose(mark: state.mark, nodeSize: bounds.size, zoom: zoom, wraps: state == .missing)"))
        #expect(layers.contains("missing = (kind == .image || kind == .video || kind == .audio) ? extras.media : nil"))
        #expect(layers.contains("layout.form == .text ? \"\\(MissingMarkLayout.symbol) \\(state.mark)\" : MissingMarkLayout.symbol"))
        // The words stay in the node's help and tooltip when the mark is the sign alone.
        #expect(access.contains("element.setAccessibilityHelp(goneHelp)"))
        #expect(view.contains("if layer.missingMarkIsSymbolOnly, let gone = extras.media {") && view.contains("showMissingToolTips(missingTips)"))
        // The sheet: rows, grouped, with stable identifiers.
        #expect(views.contains("MissingMediaRows.groups(report)") && views.contains("MissingMediaRowView(row: row"))
        for id in ["missingMedia.headline", "missingMedia.list", "missingMedia.row", "missingMedia.copy", "missingMedia.done"] {
            #expect(views.contains(".accessibilityIdentifier(\"\(id)\")"), "\(id)")
        }
    }
}
