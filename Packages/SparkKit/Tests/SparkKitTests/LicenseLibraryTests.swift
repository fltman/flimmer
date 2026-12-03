import Foundation
import Testing
@testable import SparkKit

@Suite struct LicenseLibraryTests {
    private let resources = URL(fileURLWithPath: "/Applications/Flimmer.app/Contents/Resources")

    @Test func onlyTheDocumentsThatAreInTheBundleAreListedInCatalogueOrder() {
        func ids(_ existing: Set<String>) -> [String] {
            LicenseLibrary.documents(in: resources) { existing.contains($0) }.map(\.id)
        }
        let base = resources.path
        #expect(ids([]) == [])
        // A build without the local helper (a Debug build that was not staged): the notices alone.
        #expect(ids(["\(base)/THIRD_PARTY_NOTICES.md"]) == ["notices"])
        // A release bundle.
        let all = Set(LicenseLibrary.catalogue.map { "\(base)/\($0.path)" })
        #expect(ids(all) == ["notices", "ffmpeg-build", "lgpl-2.1", "lgpl-2.0", "lgpl-3.0", "gpl-3.0", "native", "mpl-1.1", "mpl-2.0", "apache-2.0", "node"])
        #expect(LicenseLibrary.documents(in: nil).isEmpty)
        // Swedish titles, one per document, none empty.
        let titles = LicenseLibrary.catalogue.map(\.title)
        #expect(Set(titles).count == titles.count && titles.allSatisfy { !$0.isEmpty })
        #expect(LicenseLibrary.catalogue.first?.title == L("licenses.doc.notices"))
    }

    @Test func aDocumentIsReadAsTextAndAMissingOneIsNamed() throws {
        let folder = TestTemp.root.appendingPathComponent("licenses-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("THIRD_PARTY_NOTICES.md")
        // A stray byte (Latin-1 in an old licence file) must not hide the text.
        try (Data("Lesiński, Åsa\n".utf8) + Data([0xE9]) + Data(" MIT\n".utf8)).write(to: file)
        let text = LicenseLibrary.text(of: LicenseDocument(id: "notices", title: "Översikt", file: file))
        #expect(text.hasPrefix("Lesiński, Åsa\n") && text.hasSuffix(" MIT\n"))
        let gone = LicenseDocument(id: "node", title: "Node.js", file: folder.appendingPathComponent("LICENSE"))
        #expect(LicenseLibrary.text(of: gone) == L("licenses.unreadable", "LICENSE"))
    }

    /// The repository's notices are what the app bundles (project.yml) and what Hjälp > Licenser
    /// opens first: they must name everything a release ships.
    @Test func theRepositorysNoticesNameWhatShips() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let notices = try String(contentsOf: root.appendingPathComponent("THIRD_PARTY_NOTICES.md"), encoding: .utf8)
        for needle in ["Sparkle", "Node.js", "ffmpeg", "LGPL 2.1 or later", "--disable-gpl", "--disable-nonfree", "--disable-encoder=aac",
                       "h264_videotoolbox", "aac_at", "PGlite", "PostgreSQL", "libvips", "cairo", "pango", "Skia",
                       "BEGIN GENERATED: npm packages", "| express |", "third-party Swift packages"] {
            #expect(notices.contains(needle), "\(needle) is not in THIRD_PARTY_NOTICES.md")
        }
        #expect(!notices.contains("BLOCKER"), "something in the payload may not ship")
        // The GNU texts the notices point to are in the repository (and go into the bundle).
        for name in ["LGPL-2.1.txt", "LGPL-3.0.txt", "GPL-3.0.txt"] {
            let text = try String(contentsOf: root.appendingPathComponent("Licenses/\(name)"), encoding: .utf8)
            #expect(text.contains("GNU") && text.count > 5_000, "Licenses/\(name)")
        }
        // The MPL 2.0 of the Rust crates in librsvg and the Skia add-on (cssparser and others), whole
        // and unchanged as the crates ship it, and named where the notices speak of those crates.
        let mpl = try String(contentsOf: root.appendingPathComponent("Licenses/MPL-2.0.txt"), encoding: .utf8)
        #expect(mpl.hasPrefix("Mozilla Public License Version 2.0\n"), "Licenses/MPL-2.0.txt")
        for part in ["1. Definitions", "10. Versions of the License", "Exhibit A - Source Code Form License Notice",
                     "Exhibit B - \"Incompatible With Secondary Licenses\" Notice"] {
            #expect(mpl.contains(part), "Licenses/MPL-2.0.txt has \(part)")
        }
        #expect(mpl.count > 16_000 && mpl.components(separatedBy: "\n").count == 374, "the whole text (373 lines)")
        #expect(notices.contains("[Licenses/MPL-2.0.txt](Licenses/MPL-2.0.txt)"), "the notices point to the MPL 2.0 text")
        let project = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        #expect(project.contains("- path: THIRD_PARTY_NOTICES.md"), "the notices are a bundle resource")
    }
}
