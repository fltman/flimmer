import Foundation
import Testing
import UniformTypeIdentifiers
@testable import SparkKit

/// A save panel suggests the document's name, safe on disk, with the right
/// extension, file type and New Folder, and each kind of export opens in the folder it saved in last.
@Suite(.swedish) struct SavePanelTests {
    static let project = "Film/1: Natt"

    /// Every save panel, with the name it suggests.
    static var panels: [(SavePanelSpec, String)] {
        [(.render(project: project, codec: .h264), "Film-1- Natt.mp4"),
         (.render(project: project, codec: .prores422), "Film-1- Natt.mov"),
         (.timelineFile(project: project, format: .fcpxml), "Film-1- Natt.fcpxml"),
         (.timelineFile(project: project, format: .edl), "Film-1- Natt.edl"),
         (.timelineFile(project: project, format: .davinci), "Film-1- Natt.xml"),
         (.storySubtitles(project: project, format: .srt), "Film-1- Natt.srt"),
         (.transcript(clip: "intervju:1.wav", format: .vtt), "intervju-1.vtt"),
         (.animatic(name: "Teaser/2"), "Teaser-2.mov"),
         (.finalCutPackage(project: project), PackageExport.fileName(project: project)),
         (.projectPackage(project: project), "Film-1- Natt.flimmerproject"),
         (.screenplay(title: project, format: .fountain), "Film-1- Natt.fountain"),
         (.file(.storyboardPDF, base: "Film-1- Natt storyboard", ext: "pdf", types: [.pdf]), "Film-1- Natt storyboard.pdf"),
         (.file(.chainOfTitle, base: "Rättighetskedja Film/1 2026-11-25", ext: "json", types: [.json]), "Rättighetskedja Film-1 2026-11-25.json"),
         // The plan's list had ten kinds (two renders, three timeline files); the lightbox, a
         // sibling's copy and a preset's file are the rest of the twelve.
         (.media(node: CanvasNode(id: "n", type: .image, x: 0, y: 0, width: 1, height: 1, data: ["filename": "Katt/stol"]),
                 url: URL(string: "http://h/uploads/abc.png")!), "Katt-stol.png"),
         (.file(.unreturnedCopy, base: "Affisch: natt (Glimmer)", ext: "png", types: []), "Affisch- natt (Glimmer).png"),
         (.file(.presetFile, base: "Scen 1/2", ext: "mp4", types: []), "Scen 1-2.mp4")]
    }

    // 14
    @Test func aSafeNameHasNoSlashOrColon() {
        #expect(ExportFileName.safe("Akt 1/2: Natt", fallback: "Projekt") == "Akt 1-2- Natt")
        #expect(ExportFileName.safe("  ..utkast ", fallback: "Projekt") == "utkast", "a leading dot hides the file")
        #expect(ExportFileName.safe("rad\nbrytning\u{7}", fallback: "Projekt") == "rad-brytning-")
        #expect(ExportFileName.safe(" / ", fallback: "Projekt") == "Projekt", "nothing left to call it")
        #expect(ExportFileName.safe("e\u{301}", fallback: "x") == "é", "NFC, as the package's name")
        #expect(ExportFileName.safe(String(repeating: "å", count: 300), fallback: "x").count == 120)
        #expect(ExportFileName.file("Film/1", ext: "mp4", fallback: "Projekt") == "Film-1.mp4")
    }

    // 15
    @Test func everyPanelSuggestsTheDocumentsNameAndItsExtension() {
        for (spec, name) in Self.panels {
            #expect(spec.name == name, "\(spec.kind)")
            #expect(!spec.contentTypes.isEmpty, "\(spec.kind): the panel has no file type")
            #expect(spec.canCreateDirectories && !spec.isExtensionHidden, "\(spec.kind): Ny mapp, and the extension shows")
        }
        let kinds = Set(Self.panels.map(\.0.kind))
        #expect(kinds.count >= 12, "the twelve save panels keep their names")
    }

    // 16
    @Test func theRenderPanelHasTheFilmsTypeAndNewFolder() {
        #expect(SavePanelSpec.render(project: "Film", codec: .h264).contentTypes == [.mpeg4Movie])
        #expect(SavePanelSpec.render(project: "Film", codec: .prores4444).contentTypes == [.quickTimeMovie])
        let served = SavePanelSpec.render(project: "Film", codec: .h264, serverExtension: "mov")
        #expect(served.name == "Film.mov" && served.contentTypes == [.quickTimeMovie],
                "the file the server made decides, as today (TimelineRenderSheet.swift:231)")
        #expect(SavePanelSpec.timelineFile(project: "Film", format: .fcpxml).contentTypes.first?.preferredFilenameExtension == "fcpxml")
    }

    // 17
    @Test func eachKindRemembersItsOwnFolder() throws {
        let suite = "k3d.exportFolders.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = TestTemp.folder("k3d-folders")   // removed by the defer below, by its exact path
        let films = root.appendingPathComponent("Filmer", isDirectory: true), pdfs = root.appendingPathComponent("PDF", isDirectory: true)
        try FileManager.default.createDirectory(at: films, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pdfs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }

        let folders = ExportFolders(defaults: defaults)
        folders.remember(films.appendingPathComponent("Film.mp4"), for: .render)
        folders.remember(pdfs.appendingPathComponent("Film storyboard.pdf"), for: .storyboardPDF)
        #expect(folders.last(for: .render)?.standardizedFileURL == films.standardizedFileURL)
        #expect(folders.last(for: .storyboardPDF)?.standardizedFileURL == pdfs.standardizedFileURL,
                "the render does not open where the PDF was saved")
        #expect(folders.last(for: .timelineFile) == nil, "a kind that has saved nothing starts where the system says")
        folders.remember(films, for: .presetFolder)
        #expect(folders.last(for: .presetFolder)?.standardizedFileURL == films.standardizedFileURL, "a folder panel keeps the folder itself")
        try FileManager.default.removeItem(at: pdfs)
        #expect(folders.last(for: .storyboardPDF) == nil, "a folder that is gone (an unplugged disk) is not offered")
    }

    // 18
    @Test func theOldNameHelpersFollowTheSameRule() throws {
        #expect(ProjectPackage.fileName(project: ".utkast") == "utkast.flimmerproject", "today a hidden file (ProjectPackage.swift:21-27)")
        #expect(!PackageExport.fileName(project: ".utkast").hasPrefix("."))
        for file in ["Screenplay/ScreenplayExport.swift", "Projects/ProjectPackage.swift", "Timeline/PackageExport.swift",
                     "Viewer/MediaDownload.swift", "ProductionTools/ExportPresets.swift"] {
            let source = try AppSource.read("Packages/SparkKit/Sources/SparkKit/" + file)
            #expect(source.contains("ExportFileName."), "\(file) has a rule of its own")
        }
    }
}
