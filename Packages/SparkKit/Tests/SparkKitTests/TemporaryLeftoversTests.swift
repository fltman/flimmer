import Foundation
import Testing
@testable import SparkKit

@Suite(.temporaryFolders) struct TemporaryLeftoversTests {
    @Test func theWorkingFoldersAreRemovedAtStartAndNothingElse() throws {
        let files = FileManager.default
        let directory = TestTemp.folder("leftovers")
        for name in TemporaryLeftovers.folders {
            try files.createDirectory(at: directory.appendingPathComponent("\(name)/\(UUID().uuidString)"), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: directory.appendingPathComponent("\(name)/file"))
        }
        // Not Flimmer's working folders: another program's folder, a file with one of the names' prefix.
        try files.createDirectory(at: directory.appendingPathComponent("com.apple.something"), withIntermediateDirectories: true)
        try files.createDirectory(at: directory.appendingPathComponent("FlimmerGlimmer-other"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: directory.appendingPathComponent("flimmer-download-abc"))

        // Fresh working copies for another app are kept: that app may still have them open.
        let memoryOnly = TemporaryLeftovers.folders.filter { !TemporaryLeftovers.editorFolders.contains($0) }
        #expect(TemporaryLeftovers.remove(in: directory).sorted() == memoryOnly.sorted())
        for name in TemporaryLeftovers.editorFolders {
            #expect(files.fileExists(atPath: directory.appendingPathComponent("\(name)/file").path), "\(name): a fresh working copy is kept")
        }
        // A week and a second later nobody has touched them: now they go.
        let later = Date().addingTimeInterval(TemporaryLeftovers.keepEditsFor + 1)
        #expect(TemporaryLeftovers.remove(in: directory, now: later).sorted() == TemporaryLeftovers.editorFolders.sorted())
        #expect(try files.contentsOfDirectory(atPath: directory.path).sorted() == ["FlimmerGlimmer-other", "com.apple.something", "flimmer-download-abc"])
        #expect(TemporaryLeftovers.remove(in: directory).isEmpty, "nothing to remove the second time")
    }

    /// An old working copy goes, a recent one beside it stays, and so does its folder. A copy
    /// whose folder is old but which holds a file changed today counts as changed today.
    @Test func onlyUntouchedWorkingCopiesAreRemoved() throws {
        let files = FileManager.default
        let folder = TestTemp.folder("leftovers-edits").appendingPathComponent("FlimmerJammer")
        let old = Date().addingTimeInterval(-TemporaryLeftovers.keepEditsFor - 3600)
        for name in ["old", "recent", "old-folder-new-file"] {
            try files.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("\(name)/take.wav"))
        }
        try files.setAttributes([.modificationDate: old], ofItemAtPath: folder.appendingPathComponent("old/take.wav").path)
        try files.setAttributes([.modificationDate: old], ofItemAtPath: folder.appendingPathComponent("old").path)
        try files.setAttributes([.modificationDate: old], ofItemAtPath: folder.appendingPathComponent("old-folder-new-file").path)
        #expect(TemporaryLeftovers.remove(in: folder.deletingLastPathComponent()).isEmpty, "the folder still holds working copies")
        #expect(try files.contentsOfDirectory(atPath: folder.path).sorted() == ["old-folder-new-file", "recent"])
    }

    @Test func aFileWithAFoldersNameIsLeftAlone() throws {
        let directory = TestTemp.folder("leftovers-file")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: directory.appendingPathComponent("SparkPhotoshop"))
        #expect(TemporaryLeftovers.remove(in: directory).isEmpty)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("SparkPhotoshop").path))
    }

    /// The names here are the ones the code uses.
    @Test func theNamesAreTheOnesTheCodeUses() {
        #expect(TemporaryLeftovers.folders.contains(GlimmerEdit.defaultBaseDirectory.lastPathComponent))
        #expect(TemporaryLeftovers.folders.contains(JammerEdit.defaultBaseDirectory.lastPathComponent))
    }
}
