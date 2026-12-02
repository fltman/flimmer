import CoreGraphics
import Foundation
import Testing
@testable import SparkKit

// A missing file in the small panels (Sources/SparkKit/Models/MissingMediaPanels.swift): when
// a surface shows the words and when the sign alone, which address is asked for, and that a
// panel finds a file by its asset, its address or its thumbnail's address.
@Suite struct MissingMediaPanelsTests {
    static let server = URL(string: "http://localhost:3001")!
    static let thumb = MediaAvailability.originalMissing(thumbnail: "/uploads/thumbs/a.webp")

    static func index() -> MissingMediaIndex {
        MissingMediaIndex(ProjectMissingMedia(files: [
            MissingMediaFile(assetId: "a1", name: "Kök", kind: "image", url: "/uploads/user/a1.png", thumbnailUrl: "/uploads/thumbs/a1.webp", hasThumbnail: true),
            MissingMediaFile(assetId: "a2", name: "Film", kind: "video", url: "/uploads/generated/a2.mp4", thumbnailUrl: "/uploads/thumbs/a2.webp", hasThumbnail: false),
        ], canvasFiles: [
            MissingCanvasFile(nodeId: "n1", kind: "video", url: "/uploads/generated/n1.mp4", thumbnailUrl: "/uploads/thumbs/n1.webp", hasThumbnail: true),
        ]), server: server)
    }

    @Test(.swedish) func aSmallSurfaceShowsTheSignAloneAndTheWordsAreItsHelp() {
        // Rows, take cells, the prompt bar's references: no room for the words.
        for size in [CGSize(width: 24, height: 24), CGSize(width: 40, height: 40), CGSize(width: 64, height: 36), CGSize(width: 112, height: 63), CGSize(width: 160, height: 100)] {
            for state in [Self.thumb, .missing] where !(state == .missing && size.width >= 112) {
                let mark = MissingPanelMark.choose(state, size: size)
                #expect(mark.form == .symbol, "\(size) \(state)")
                #expect(mark.help == "\(state.mark). \(MediaAvailability.whatToDo)")
                #expect(mark.spoken == state.spoken)
                #expect(mark.words == state.mark)
            }
        }
        // A strip needs its one line: wide but low is still the sign.
        #expect(MissingPanelMark.choose(Self.thumb, size: CGSize(width: 400, height: 30)).form == .symbol)
    }

    @Test(.swedish) func aSurfaceWithRoomShowsTheWords() {
        let strip = MissingPanelMark.choose(Self.thumb, size: CGSize(width: 260, height: 160))
        #expect(strip.form == .words && strip.lines == 1 && strip.words == "Originalet finns inte kvar")
        // The width from which the strip has words is the canvas's own, plus the sign.
        let edge = MissingMarkLayout.widthOnScreenForText(mark: MediaAvailability.originalGone) + 18
        #expect(MissingPanelMark.choose(Self.thumb, size: CGSize(width: edge + 1, height: 120)).form == .words)
        #expect(MissingPanelMark.choose(Self.thumb, size: CGSize(width: edge - 2, height: 120)).form == .symbol)
        // Nothing left: the words in the surface's place, wrapped, where they fit.
        let tile = MissingPanelMark.choose(.missing, size: CGSize(width: 160, height: 100))
        #expect(tile.form == .words && tile.lines >= 2 && tile.lines <= 3 && tile.words == "Filen finns inte kvar på servern")
        #expect(MissingPanelMark.choose(.missing, size: CGSize(width: 300, height: 200)).form == .words)
        // The help and the spoken words are there in both forms.
        #expect(!strip.help.isEmpty && !strip.spoken.isEmpty && !tile.help.isEmpty)
    }

    @Test func aMissingOriginalIsNeverAskedFor() {
        #expect(MissingPanelMark.path(shown: "/uploads/user/a.png", availability: nil) == "/uploads/user/a.png")
        #expect(MissingPanelMark.path(shown: "/uploads/user/a.png", availability: Self.thumb) == "/uploads/thumbs/a.webp")
        #expect(MissingPanelMark.path(shown: "/uploads/user/a.png", availability: .missing) == nil)
        #expect(MissingPanelMark.path(shown: nil, availability: nil) == nil)
    }

    @Test func aPanelFindsTheFileByAssetByAddressAndByThumbnail() {
        let index = Self.index()
        let a1 = MediaAvailability.originalMissing(thumbnail: "/uploads/thumbs/a1.webp")
        #expect(index.availability(assetId: "a1", url: nil) == a1)
        #expect(index.availability(url: "/uploads/user/a1.png") == a1)
        #expect(index.availability(url: "http://localhost:3001/uploads/user/a1.png?v=2") == a1, "an old absolute address")
        #expect(index.availability(url: "/uploads/thumbs/a1.webp") == a1, "a panel that only has the thumbnail")
        #expect(index.availability(assetId: "a2", url: nil) == .missing)
        #expect(index.availability(url: "/uploads/thumbs/a2.webp") == .missing, "the thumbnail is gone with it")
        // A canvas node's own file, shown somewhere else by its address.
        #expect(index.availability(url: "/uploads/generated/n1.mp4") == .originalMissing(thumbnail: "/uploads/thumbs/n1.webp"))
        #expect(index.availability(url: "/uploads/thumbs/n1.webp") == .originalMissing(thumbnail: "/uploads/thumbs/n1.webp"))
        // What is there, another host's file, nothing at all, and no report: not marked.
        #expect(index.availability(assetId: "fine", url: "/uploads/user/fine.png") == nil)
        #expect(index.availability(url: "https://example.org/uploads/user/a1.png") == nil)
        #expect(index.availability(url: nil) == nil)
        #expect(MissingMediaIndex().availability(assetId: "a1", url: "/uploads/user/a1.png") == nil)
    }

    @Test func aShotsPictureAndATakeInThePicker() throws {
        func decode<T: Decodable>(_ json: String) throws -> T { try APIClient.decoder.decode(T.self, from: Data(json.utf8)) }
        func take(_ id: String, asset: String, selected: Bool, flags: String = "") -> String {
            #"{"id":"\#(id)","shotId":"s","assetId":"\#(asset)","version":1,"isSelected":\#(selected),"asset":{"id":"\#(asset)","type":"image","url":"/uploads/user/\#(asset).png","thumbnailUrl":"/uploads/thumbs/\#(asset).webp"\#(flags)}}"#
        }
        func shot(_ takes: String) throws -> Shot {
            try decode(#"{"id":"s","sceneId":"sc","name":"1A","status":"draft","sortOrder":0,"takes":[\#(takes)]}"#)
        }
        let index = Self.index()
        let a1 = MediaAvailability.originalMissing(thumbnail: "/uploads/thumbs/a1.webp")
        // The shown take is in the report; the other take of the shot is fine.
        let marked = try shot(take("t1", asset: "a1", selected: true) + "," + take("t2", asset: "fine", selected: false))
        #expect(index.availability(ofShownTake: marked) == a1)
        #expect(index.availability(of: try #require(marked.takes?[0])) == a1)
        #expect(index.availability(of: try #require(marked.takes?[1])) == nil)
        // The missing take is not the one shown: the shot's picture is not marked, the take in the picker is.
        let other = try shot(take("t1", asset: "fine", selected: true) + "," + take("t2", asset: "a2", selected: false))
        #expect(index.availability(ofShownTake: other) == nil)
        #expect(index.availability(of: try #require(other.takes?[1])) == .missing)
        // Without a report the take's own answer decides.
        let own = try shot(take("t1", asset: "x", selected: true, flags: #","fileMissing":true,"thumbnailMissing":true"#))
        #expect(MissingMediaIndex().availability(ofShownTake: own) == .missing)
        #expect(try MissingMediaIndex().availability(ofShownTake: shot("")) == nil)
    }

    /// The app has no unit-test target, so this reads its sources: the panels that show a
    /// picture go through the shared views, which hold the two states and the words.
    @Test func theSmallPanelsUseTheSharedViews() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Sources")
        guard FileManager.default.fileExists(atPath: app.path) else { return }
        func source(_ path: String) throws -> String { try String(contentsOf: app.appendingPathComponent(path), encoding: .utf8) }
        let shared = try source("Support/MissingMediaViews.swift")
        #expect(shared.contains("MissingPanelMark.choose(availability, size: geometry.size)"))
        #expect(shared.contains(".help(mark.help)") && shared.contains(".accessibilityLabel(mark.spoken)"))
        #expect(shared.contains("MissingPanelMark.path(shown: shown, availability: availability)"))
        let users: [(String, String)] = [
            ("Shots/ShotViews.swift", "MissingMediaTile(form: markForms?.gone)"), ("Shots/ShotViews.swift", "PanelThumbnail(availability: gone, shown: take.stillPath"),
            ("Shots/ShotBoardView.swift", "missing: session.missingMedia"),
            ("Library/EntityDetailView.swift", "PanelThumbnail("), ("Library/LibraryViews.swift", "PanelThumbnail("),
            ("AudioTools/AnimaticScreen.swift", "PanelThumbnail("), ("AudioTools/AnimaticScreen.swift", "MissingMediaPlaceholder("),
            ("ProductionTools/ProductionToolsSupport.swift", "PanelThumbnail(availability: availability"),
            ("ProductionTools/AssetVersionsSheet.swift", "session.missingMedia.availability(url: v.url)"),
            ("ProductionTools/ScoutsSheet.swift", "session.missingMedia.availability(assetId: id"),
            ("ProductionTools/PromptHistorySheet.swift", "session.missingMedia.availability("), ("Workflow/PromptHistoryPanel.swift", "session.missingMedia.availability("),
            ("Workspace/WorkspaceAssetsView.swift", "MissingMediaPlaceholder(availability: gone"),
            ("Creative/HistorySheet.swift", "PanelThumbnail("), ("Creative/LookDevSheet.swift", "PanelThumbnail("),
            ("Generation/PromptBar.swift", "PanelThumbnail(availability: canvas.mediaAvailability(of: node)"),
        ]
        for (file, text) in users { #expect(try source(file).contains(text), "\(file): \(text)") }
    }
}
