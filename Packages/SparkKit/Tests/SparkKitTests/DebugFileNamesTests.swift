#if DEBUG
import Foundation
import Testing
@testable import SparkKit

/// `-debugSaveName <name>` and `-debugOpenName <name>` (Debug builds only): a name, never a path,
/// and the file only ever in `<container>/Data/tmp/debug-save/`. The container here is a made-up
/// one in a temporary folder (`…/Library/Containers/com.brattoo.flimmer.debug/Data`).
@Suite struct DebugFileNamesTests {
    /// A made-up container's home and its `debug-save` folder, removed afterwards.
    struct Container {
        let root: URL
        let home: URL
        var folder: URL { home.appendingPathComponent("tmp/debug-save", isDirectory: true) }
        init() throws {
            root = TestTemp.folder("debugsave")
            home = root.appendingPathComponent("Library/Containers/com.brattoo.flimmer.debug/Data", isDirectory: true)
            try FileManager.default.createDirectory(at: home.appendingPathComponent("tmp"), withIntermediateDirectories: true)
        }
        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func aNameIsOneFileNameAndNothingElse() throws {
        for good in ["Paket.flimmerproject", "Hamnen 2.srt", "rättighetskedja.json", "a", String(repeating: "x", count: 255), "a..b.txt"] {
            #expect(try DebugFileNames.validate(good) == good, "\(good)")
        }
        let refused: [(String, DebugFileNames.Refusal)] = [
            ("", .empty),
            (String(repeating: "x", count: 256), .tooLong),
            (String(repeating: "å", count: 128), .tooLong),
            ("../x", .notAName("../x")), ("..", .notAName("..")), (".", .notAName(".")), (".hidden", .notAName(".hidden")),
            ("a/b", .notAName("a/b")), ("/etc/passwd", .notAName("/etc/passwd")), ("~/x", .notAName("~/x")),
            ("a:b", .notAName("a:b")), ("a\\b", .notAName("a\\b")), ("a\u{0}b", .notAName("a\u{0}b")),
            ("a\nb", .notAName("a\nb")), (" lead", .notAName(" lead")), ("trail ", .notAName("trail ")),
        ]
        for (name, refusal) in refused {
            #expect(throws: refusal) { try DebugFileNames.validate(name) }
        }
    }

    @Test func theFileIsInTheContainersDebugSaveFolder() throws {
        let c = try Container()
        defer { c.remove() }
        let save = try DebugFileNames.saveURL("Paket.flimmerproject", home: c.home.path)
        #expect(save.path == c.folder.appendingPathComponent("Paket.flimmerproject").path)
        #expect(FileManager.default.fileExists(atPath: c.folder.path), "the folder is made")
        try Data("x".utf8).write(to: save)
        #expect(try DebugFileNames.saveURL("Paket.flimmerproject", home: c.home.path) == save, "an existing plain file is replaced, as Replace would")
        #expect(try DebugFileNames.openURL("Paket.flimmerproject", home: c.home.path) == save)
        #expect(throws: DebugFileNames.Refusal.missing(c.folder.appendingPathComponent("Inget.fountain").path)) {
            try DebugFileNames.openURL("Inget.fountain", home: c.home.path)
        }
        let many = try DebugFileNames.saveFolderURL("Exporter", home: c.home.path)
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: many.path, isDirectory: &isDirectory) && isDirectory.boolValue)
        #expect(many.deletingLastPathComponent().standardizedFileURL.path == c.folder.standardizedFileURL.path)
        // A folder is not a file to open, nor to save over.
        #expect(throws: DebugFileNames.Refusal.notAFile(many.path)) { try DebugFileNames.openURL("Exporter", home: c.home.path) }
        #expect(throws: DebugFileNames.Refusal.notAFile(many.path)) { try DebugFileNames.saveURL("Exporter", home: c.home.path) }
        // A path is refused before anything is looked at.
        #expect(throws: DebugFileNames.Refusal.notAName("../Paket.flimmerproject")) { try DebugFileNames.saveURL("../Paket.flimmerproject", home: c.home.path) }
    }

    @Test func symbolicLinksAreRefusedTheFileTheFolderAndTheTmpFolder() throws {
        let c = try Container()
        defer { c.remove() }
        let outside = c.root.appendingPathComponent("outside.txt")
        try Data("utanför".utf8).write(to: outside)
        _ = try DebugFileNames.folder(home: c.home.path)
        // A link in the folder that points out of it.
        let link = c.folder.appendingPathComponent("länk.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        #expect(throws: DebugFileNames.Refusal.symbolicLink(link.path)) { try DebugFileNames.saveURL("länk.txt", home: c.home.path) }
        #expect(throws: DebugFileNames.Refusal.symbolicLink(link.path)) { try DebugFileNames.openURL("länk.txt", home: c.home.path) }
        #expect(try String(contentsOf: outside, encoding: .utf8) == "utanför", "nothing was written through it")
        // The debug-save folder itself a link (to a folder outside the container).
        let elsewhere = c.root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.removeItem(at: c.folder)
        try FileManager.default.createSymbolicLink(at: c.folder, withDestinationURL: elsewhere)
        #expect(throws: DebugFileNames.Refusal.symbolicLink(c.folder.path)) { try DebugFileNames.saveURL("a.txt", home: c.home.path) }
        // tmp a link.
        try FileManager.default.removeItem(at: c.folder)
        let tmp = c.home.appendingPathComponent("tmp", isDirectory: true)
        try FileManager.default.removeItem(at: tmp)
        try FileManager.default.createSymbolicLink(at: tmp, withDestinationURL: elsewhere)
        #expect(throws: DebugFileNames.Refusal.symbolicLink(tmp.path)) { try DebugFileNames.saveURL("a.txt", home: c.home.path) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty, "nothing was made outside")
    }

    @Test func onlyInASandboxContainer() throws {
        let c = try Container()
        defer { c.remove() }
        for home in [c.root.path, "/Users/someone", c.home.deletingLastPathComponent().path] {
            #expect(throws: DebugFileNames.Refusal.notInContainer(home)) { try DebugFileNames.saveURL("a.txt", home: home) }
        }
    }

    @Test func theFlagsAreReadFromTheLaunchArguments() {
        let args = ["/Applications/Flimmer.app/Contents/MacOS/Flimmer", "-ApplePersistenceIgnoreState", "YES", "-debugSaveName", "Paket.flimmerproject"]
        #expect(DebugFileNames.argument(DebugFileNames.saveArgument, arguments: args) == "Paket.flimmerproject")
        #expect(DebugFileNames.argument(DebugFileNames.openArgument, arguments: args) == nil)
        #expect(DebugFileNames.argument(DebugFileNames.saveArgument, arguments: ["x", "-debugSaveName"]) == nil, "a flag without a value is no flag")
        #expect(DebugFileNames.saveArgument == "debugSaveName" && DebugFileNames.openArgument == "debugOpenName" && DebugFileNames.folderName == "debug-save")
    }
}
#endif
